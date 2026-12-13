const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const { db } = require('../src/db/database');
const authService = require('../src/services/auth_service');
const tripService = require('../src/services/trip_service');
const expenseService = require('../src/services/expense_service');
const { dbMaintenanceService } = require('../src/services/db_maintenance_service');
const { PostgresAdapter } = { PostgresAdapter: require('../src/db/postgres_adapter') };

describe('High-Scale Concurrency & TTL Storage Hygiene', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. Burst of 50 simultaneous user registrations & expense writes succeeds with zero errors and unique Kith IDs', async () => {
    const users = await Promise.all(
      Array.from({ length: 50 }, (_, i) =>
        Promise.resolve().then(() => authService.createGuest({ displayName: `User ${i}` }))
      )
    );
    assert.equal(users.length, 50);
    const uniqueKithIds = new Set(users.map((u) => u.user.kithId));
    assert.equal(uniqueKithIds.size, 50, 'All 50 Kith IDs must be strictly unique');

    const host = users[0].user;
    const trip = tripService.createTrip(host, { name: 'Load Burst Trip' });
    const hostMember = trip.members.find((m) => m.userId === host.id);

    const expenses = await Promise.all(
      Array.from({ length: 50 }, (_, i) =>
        Promise.resolve().then(() =>
          expenseService.createExpense(host, trip.id, {
            title: `Expense ${i}`,
            amountInPaise: 1000 + i,
            paidById: hostMember.id,
            splitType: 'equal',
            splits: [{ memberId: hostMember.id, amountInPaise: 1000 + i }],
          })
        )
      )
    );
    assert.equal(expenses.length, 50);
    assert.equal(db.find('expenses', (e) => e.tripId === trip.id).length, 50);
  });

  test('2. TTL purger removes >7d completed/deleted notifs, >30d idempotency keys, >30d deleted trips, expired sessions, >30d read notifs while keeping active data untouched', async () => {
    const now = new Date('2026-12-13T12:00:00.000Z');
    const daysAgo = (d) => new Date(now.getTime() - d * 24 * 60 * 60 * 1000).toISOString();

    const { user: host } = authService.createGuest({ displayName: 'Host' });

    // Active trip (MUST stay untouched)
    const activeTrip = tripService.createTrip(host, { name: 'Active Trip' });
    db.insert('notifications', {
      id: 'n_active',
      recipientUserId: host.id,
      tripId: activeTrip.id,
      title: 'Active',
      body: 'Keep me',
      isRead: false,
      createdAt: daysAgo(1),
    });

    // Completed trip 10 days ago (notif MUST be purged)
    const oldCompletedTrip = tripService.createTrip(host, { name: 'Old Completed' });
    db.update('trips', oldCompletedTrip.id, {
      lifecycleState: 'completed',
      completedAt: daysAgo(10),
    });
    db.insert('notifications', {
      id: 'n_old_completed',
      recipientUserId: host.id,
      tripId: oldCompletedTrip.id,
      title: 'Old Completed',
      body: 'Purge me',
      isRead: false,
      createdAt: daysAgo(10),
    });

    // Deleted trip 35 days ago (trip + child rows MUST be cascade purged)
    const oldDeletedTrip = tripService.createTrip(host, { name: 'Old Deleted' });
    db.update('trips', oldDeletedTrip.id, {
      lifecycleState: 'completed',
      isDeletedByCreator: true,
      deletedAt: daysAgo(35),
    });
    db.insert('expenses', {
      id: 'exp_old_del',
      tripId: oldDeletedTrip.id,
      title: 'Old Bill',
      amountInPaise: 5000,
      createdAt: daysAgo(40),
    });

    // Recent deleted trip 5 days ago (MUST stay in Deleted Trips bin)
    const recentDeletedTrip = tripService.createTrip(host, { name: 'Recent Deleted' });
    db.update('trips', recentDeletedTrip.id, {
      lifecycleState: 'completed',
      isDeletedByCreator: true,
      deletedAt: daysAgo(5),
    });

    // Idempotency keys
    db.insert('processed_mutations', { id: 'mut_old', createdAt: daysAgo(35) });
    db.insert('processed_mutations', { id: 'mut_recent', createdAt: daysAgo(5) });

    // Expired vs valid session
    db.insert('sessions', { id: 'sess_expired', token: 'tok_exp', userId: host.id, expiresAt: daysAgo(1) });
    db.insert('sessions', {
      id: 'sess_valid',
      token: 'tok_val',
      userId: host.id,
      expiresAt: new Date(now.getTime() + 24 * 60 * 60 * 1000).toISOString(),
    });

    // Read informational notification >30d
    db.insert('notifications', {
      id: 'n_read_old',
      recipientUserId: host.id,
      tripId: null,
      title: 'Old Info',
      body: 'Already read',
      isRead: true,
      createdAt: daysAgo(35),
    });

    const summary = await dbMaintenanceService.runMaintenance(now);
    assert.equal(summary.purgedCompletedNotifs, 1);
    assert.equal(summary.purgedIdempotencyKeys, 1);
    assert.equal(summary.purgedDeletedTrips, 1);
    assert.equal(summary.purgedExpiredSessions, 1);
    assert.equal(summary.purgedReadNotifs, 1);

    // Active & recent data untouched
    assert.ok(db.get('trips', activeTrip.id));
    assert.ok(db.get('notifications', 'n_active'));
    assert.ok(db.get('trips', recentDeletedTrip.id));
    assert.ok(db.get('processed_mutations', 'mut_recent'));
    assert.ok(db.get('sessions', 'sess_valid'));

    // Expired data gone
    assert.equal(db.get('notifications', 'n_old_completed'), null);
    assert.equal(db.get('trips', oldDeletedTrip.id), null);
    assert.equal(db.get('expenses', 'exp_old_del'), null);
    assert.equal(db.get('processed_mutations', 'mut_old'), null);
    assert.equal(db.get('sessions', 'sess_expired'), null);
    assert.equal(db.get('notifications', 'n_read_old'), null);
  });

  test('3. PostgresAdapter exposes pool config cleanly without leaking credentials', () => {
    const adapter = new PostgresAdapter(null);
    assert.equal(adapter.isConnected, false);
    assert.deepEqual(adapter.toJSON(), { isConnected: false, sanitizedHost: null });
  });
});
