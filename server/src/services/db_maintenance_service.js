'use strict';

const { db } = require('../db/database');

const DAY_MS = 24 * 60 * 60 * 1000;
const COMPLETED_NOTIF_TTL_MS = 7 * DAY_MS;
const DEFAULT_THIRTY_DAY_TTL_MS = 30 * DAY_MS;
const MAINTENANCE_INTERVAL_MS = 6 * 60 * 60 * 1000; // 6 hours

class DbMaintenanceService {
  constructor() {
    this._interval = null;
  }

  /**
   * Runs all idempotent storage hygiene & TTL purgers against both in-memory/file DB
   * and PostgreSQL (when connected). Safe to invoke repeatedly.
   */
  async runMaintenance(now = new Date()) {
    const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
    if (!Number.isFinite(nowMs)) {
      throw new Error('Invalid timestamp supplied to runMaintenance');
    }

    const notifCutoffMs = nowMs - COMPLETED_NOTIF_TTL_MS;
    const thirtyDayCutoffMs = nowMs - DEFAULT_THIRTY_DAY_TTL_MS;
    const notifCutoffIso = new Date(notifCutoffMs).toISOString();
    const thirtyDayCutoffIso = new Date(thirtyDayCutoffMs).toISOString();
    const nowIso = new Date(nowMs).toISOString();

    const summary = {
      purgedCompletedNotifs: 0,
      purgedIdempotencyKeys: 0,
      purgedDeletedTrips: 0,
      purgedExpiredSessions: 0,
      purgedReadNotifs: 0,
    };

    // 1. Completed / deleted trip notifications older than 7 days
    const expiredTripsForNotifs = db.find('trips', (t) => {
      if (!t) return false;
      const state = String(t.lifecycleState || t.status || '').toLowerCase();
      const isCompletedOrDeleted =
        t.isDeletedByCreator === true ||
        state === 'completed' ||
        state === 'completed_with_pending_changes' ||
        state === 'deleted' ||
        state === 'settled';
      if (!isCompletedOrDeleted) return false;
      const refIso = t.deletedAt || t.completedAt;
      if (!refIso) return false;
      const refMs = Date.parse(refIso);
      return Number.isFinite(refMs) && refMs <= notifCutoffMs;
    });
    const expiredTripIds = new Set(expiredTripsForNotifs.map((t) => t.id));
    if (expiredTripIds.size > 0) {
      const staleNotifs = db.find(
        'notifications',
        (n) => n && n.tripId && expiredTripIds.has(n.tripId)
      );
      for (const n of staleNotifs) {
        if (db.delete('notifications', n.id)) {
          summary.purgedCompletedNotifs += 1;
        }
      }
    }

    // 2. Old idempotency keys (> 30 days)
    const oldMutations = db.find('processed_mutations', (m) => {
      if (!m || !m.createdAt) return false;
      const ts = Date.parse(m.createdAt);
      return Number.isFinite(ts) && ts <= thirtyDayCutoffMs;
    });
    for (const m of oldMutations) {
      if (db.delete('processed_mutations', m.id)) {
        summary.purgedIdempotencyKeys += 1;
      }
    }

    // 3. Deleted Trips bin older than 30 days (permanent cascade)
    const childTables = [
      'notifications',
      'settlements',
      'expense_partial_payments',
      'expenses',
      'trip_journey_moments',
      'activity_logs',
      'trip_completion_requests',
      'trip_reopening_requests',
      'trip_lifecycle_history',
      'processed_operations',
      'trip_members',
    ];
    const expiredDeletedTrips = db.find('trips', (t) => {
      if (!t) return false;
      const state = String(t.lifecycleState || t.status || '').toLowerCase();
      const isDeleted = t.isDeletedByCreator === true || state === 'deleted';
      if (!isDeleted || !t.deletedAt) return false;
      const delMs = Date.parse(t.deletedAt);
      return Number.isFinite(delMs) && delMs <= thirtyDayCutoffMs;
    });
    for (const trip of expiredDeletedTrips) {
      db.runInTransaction(() => {
        for (const table of childTables) {
          const rows = db.find(table, (r) => r && r.tripId === trip.id);
          for (const row of rows) {
            db.delete(table, row.id);
          }
        }
        if (db.delete('trips', trip.id)) {
          summary.purgedDeletedTrips += 1;
        }
      });
    }

    // 4. Expired sessions
    const expiredSessions = db.find('sessions', (s) => {
      if (!s || !s.expiresAt) return false;
      const expMs = Date.parse(s.expiresAt);
      return Number.isFinite(expMs) && expMs < nowMs;
    });
    for (const s of expiredSessions) {
      if (db.delete('sessions', s.id)) {
        summary.purgedExpiredSessions += 1;
      }
    }

    // 5. Read informational notifications older than 30 days
    const oldReadNotifs = db.find('notifications', (n) => {
      if (!n || !n.isRead || !n.createdAt) return false;
      const ts = Date.parse(n.createdAt);
      return Number.isFinite(ts) && ts <= thirtyDayCutoffMs;
    });
    for (const n of oldReadNotifs) {
      if (db.delete('notifications', n.id)) {
        summary.purgedReadNotifs += 1;
      }
    }

    // Mirror TTL cleanup to PostgreSQL when active
    if (db.pgAdapter && db.pgAdapter.isConnected) {
      const queries = [
        [
          `DELETE FROM notifications n
           USING trips t
           WHERE n.trip_id = t.id
             AND (
               t.lifecycle_state IN ('completed', 'completed_with_pending_changes', 'deleted', 'settled')
               OR t.deleted_at IS NOT NULL
             )
             AND COALESCE(t.deleted_at, t.completed_at) IS NOT NULL
             AND COALESCE(t.deleted_at, t.completed_at) <= $1`,
          [notifCutoffIso],
        ],
        [
          'DELETE FROM processed_mutations WHERE created_at <= $1',
          [thirtyDayCutoffIso],
        ],
        [
          `DELETE FROM trips
           WHERE deleted_at IS NOT NULL
             AND deleted_at <= $1`,
          [thirtyDayCutoffIso],
        ],
        [
          'DELETE FROM sessions WHERE expires_at IS NOT NULL AND expires_at < $1',
          [nowIso],
        ],
        [
          'DELETE FROM notifications WHERE is_read = TRUE AND created_at <= $1',
          [thirtyDayCutoffIso],
        ],
      ];
      for (const [sql, params] of queries) {
        try {
          await db.pgAdapter.query(sql, params);
        } catch (err) {
          console.warn('[DbMaintenance] PostgreSQL cleanup step skipped:', err.message);
        }
      }
    }

    return summary;
  }

  start({ intervalMs = MAINTENANCE_INTERVAL_MS } = {}) {
    if (this._interval) return;
    // Initial run on boot (non-blocking)
    this.runMaintenance().catch((err) => {
      console.warn('[DbMaintenance] Initial maintenance run failed:', err.message);
    });
    this._interval = setInterval(() => {
      this.runMaintenance().catch((err) => {
        console.warn('[DbMaintenance] Scheduled maintenance run failed:', err.message);
      });
    }, intervalMs);
    if (this._interval.unref) {
      this._interval.unref();
    }
  }

  stop() {
    if (this._interval) {
      clearInterval(this._interval);
      this._interval = null;
    }
  }
}

module.exports = {
  DbMaintenanceService,
  dbMaintenanceService: new DbMaintenanceService(),
};
