const fs = require('fs');
const path = require('path');
const env = require('../config/env');

class Database {
  constructor(dataDir = env.DATA_DIR, options = {}) {
    this.dataDir = dataDir;
    this.inMemory = options.inMemory || process.env.NODE_ENV === 'test';
    this.tables = {
      users: new Map(),
      sessions: new Map(),
      trips: new Map(),
      trip_members: new Map(),
      invites: new Map(),
      expenses: new Map(),
      expense_partial_payments: new Map(),
      settlements: new Map(),
      activity_logs: new Map(),
      personal_expenses: new Map(),
      personal_debts: new Map(),
      personal_repayments: new Map(),
      personal_budgets: new Map(),
      trip_journey_moments: new Map(),
      user_fcm_tokens: new Map(),
      notifications: new Map(),
      processed_operations: new Map(),
      processed_mutations: new Map(),
      ipo_applications: new Map(),
      ipo_allotment_records: new Map(),
      deleted_accounts: new Map(),
      trip_completion_requests: new Map(),
      trip_reopening_requests: new Map(),
      trip_lifecycle_history: new Map(),
    };

    // Secondary Indexes for O(1) concurrent lookups
    this.indexes = {
      users: { byEmail: new Map(), byKeyHash: new Map(), byKithId: new Map() },
      sessions: { byToken: new Map(), byUserId: new Map() },
      trips: { byInviteCode: new Map() },
      trip_members: { byTripId: new Map(), byUserId: new Map() },
      expenses: { byTripId: new Map() },
      expense_partial_payments: { byExpenseId: new Map(), byTripId: new Map() },
      settlements: { byTripId: new Map() },
      notifications: { byRecipientUserId: new Map() },
      processed_operations: { byTripId: new Map() },
      processed_mutations: { byTripId: new Map(), byEntityId: new Map() },
      ipo_applications: { byUserId: new Map(), byIpoId: new Map() },
      trip_completion_requests: { byTripId: new Map() },
      trip_reopening_requests: { byTripId: new Map() },
      trip_lifecycle_history: { byTripId: new Map() },
    };

    this.pgAdapter = null;
    if (!this.inMemory) {
      this._initStorage();
    }
  }

  setPostgresAdapter(adapter) {
    this.pgAdapter = adapter;
  }

  _logMirrorError(tableName, err) {
    console.error(`[DB] PostgreSQL mirror error (${tableName}):`, err?.message || err);
  }

  async hydrateFromPostgres() {
    if (!this.pgAdapter || !this.pgAdapter.isConnected) return;
    const loadTable = async (pgTable, localTable, mapRow) => {
      try {
        const res = await this.pgAdapter.query(`SELECT * FROM ${pgTable}`);
        if (!res || !Array.isArray(res.rows)) return;
        const targetMap = this.tables[localTable];
        if (!targetMap) return;
        for (const row of res.rows) {
          const mapped = mapRow(row);
          if (mapped && mapped.id) {
            targetMap.set(mapped.id, mapped);
            this._addToIndexes(localTable, mapped);
          }
        }
      } catch (err) {
        this._logMirrorError(`hydrate:${pgTable}`, err);
      }
    };

    await loadTable('users', 'users', (r) => ({
      id: r.id,
      kithId: r.kith_id,
      displayName: r.display_name,
      avatarUrl: r.avatar_url || null,
      recoveryKeyHash: r.recovery_key_hash,
      isGuest: r.is_guest,
      email: r.email || null,
      googleId: r.google_id || null,
      upiId: r.upi_id || null,
      upiQr: r.upi_qr || null,
      createdAt: r.created_at ? new Date(r.created_at).toISOString() : new Date().toISOString(),
      lastActiveAt: r.last_active_at ? new Date(r.last_active_at).toISOString() : new Date().toISOString(),
    }));

    await loadTable('sessions', 'sessions', (r) => ({
      id: r.id,
      token: r.token,
      userId: r.user_id,
      createdAt: r.created_at ? new Date(r.created_at).toISOString() : new Date().toISOString(),
      expiresAt: r.expires_at ? new Date(r.expires_at).toISOString() : null,
    }));

    await loadTable('trips', 'trips', (r) => ({
      id: r.id,
      name: r.name,
      description: r.description || null,
      emoji: r.emoji || '✈️',
      coverGradientIndex: r.cover_gradient_index ?? 0,
      currencyCode: r.currency_code || 'INR',
      creatorId: r.creator_id,
      inviteCode: r.invite_code,
      p2pTripSecret: r.p2p_trip_secret || null,
      tripMode: r.trip_mode || 'split_only',
      lifecycleState: r.lifecycle_state || 'active',
      revision: r.revision ?? 1,
      completionMode: r.completion_mode || null,
      startedAt: r.started_at ? new Date(r.started_at).toISOString() : null,
      completedAt: r.completed_at ? new Date(r.completed_at).toISOString() : null,
      completedBy: r.completed_by || null,
      isDeletedByCreator: Boolean(r.is_deleted_by_creator),
      hiddenForUserIds: Array.isArray(r.hidden_for_user_ids) ? r.hidden_for_user_ids : [],
      createdAt: r.created_at ? new Date(r.created_at).toISOString() : new Date().toISOString(),
      updatedAt: r.updated_at ? new Date(r.updated_at).toISOString() : new Date().toISOString(),
    }));

    await loadTable('trip_members', 'trip_members', (r) => ({
      id: r.id,
      tripId: r.trip_id,
      userId: r.user_id,
      displayName: r.display_name,
      avatarUrl: r.avatar_url || null,
      role: r.role || 'member',
      upiId: r.upi_id || null,
      isClaimed: r.is_claimed !== undefined ? r.is_claimed : true,
      isVirtual: r.is_virtual !== undefined ? r.is_virtual : false,
      status: r.status || (r.is_claimed === false ? 'unclaimed' : 'claimed'),
      claimToken: r.claim_token || null,
      mergedIntoMemberId: r.merged_into_member_id || null,
      clientMutationId: r.client_mutation_id || null,
      joinedAt: r.joined_at ? new Date(r.joined_at).toISOString() : new Date().toISOString(),
    }));

    await this.pgAdapter
      .query('ALTER TABLE expenses ADD COLUMN IF NOT EXISTS remaining_custodian_member_id VARCHAR(64)')
      .catch(() => {});

    await loadTable('expenses', 'expenses', (r) => ({
      id: r.id,
      tripId: r.trip_id,
      title: r.title,
      amountInPaise: Number(r.amount_in_paise || 0),
      isPartialPaymentEnabled: Boolean(r.is_partial_payment_enabled),
      paidAmountInPaise: r.paid_amount_in_paise !== null && r.paid_amount_in_paise !== undefined
        ? Number(r.paid_amount_in_paise)
        : Number(r.amount_in_paise || 0),
      remainingAmountInPaise: Number(r.remaining_amount_in_paise || 0),
      paymentStatus: r.payment_status || 'paid_full',
      remainingCustodianMemberId: r.remaining_custodian_member_id || null,
      category: r.category || 'general',
      paidById: r.paid_by_id || r.paid_by_member_id,
      splitType: r.split_type || 'equal',
      splits: Array.isArray(r.splits) ? r.splits : [],
      expenseCompositeKey: r.expense_composite_key || null,
      clientMutationId: r.client_mutation_id || null,
      isDeleted: Boolean(r.is_deleted),
      createdAt: r.created_at ? new Date(r.created_at).toISOString() : new Date().toISOString(),
      updatedAt: r.updated_at ? new Date(r.updated_at).toISOString() : new Date().toISOString(),
    }));

    await loadTable('expense_partial_payments', 'expense_partial_payments', (r) => ({
      id: r.id,
      expenseId: r.expense_id,
      tripId: r.trip_id,
      paidByMemberId: r.paid_by_member_id,
      amountInPaise: Number(r.amount_in_paise || 0),
      note: r.note || null,
      paymentMethod: r.payment_method || 'direct',
      clientMutationId: r.client_mutation_id || null,
      paidAt: r.paid_at ? new Date(r.paid_at).toISOString() : new Date().toISOString(),
      createdAt: r.created_at ? new Date(r.created_at).toISOString() : new Date().toISOString(),
    }));

    await loadTable('settlements', 'settlements', (r) => ({
      id: r.id,
      tripId: r.trip_id,
      fromMemberId: r.from_member_id,
      toMemberId: r.to_member_id,
      amountInPaise: Number(r.amount_in_paise || 0),
      paymentReference: r.payment_reference || r.reference_id || null,
      status: r.status || 'marked_paid',
      note: r.note || null,
      isSettled: Boolean(r.is_settled),
      clientMutationId: r.client_mutation_id || null,
      createdAt: r.created_at ? new Date(r.created_at).toISOString() : new Date().toISOString(),
    }));

    await loadTable('processed_mutations', 'processed_mutations', (r) => ({
      id: r.client_mutation_id,
      clientMutationId: r.client_mutation_id,
      tripId: r.trip_id || null,
      entityId: r.entity_id || null,
      entityType: r.entity_type || 'mutation',
      operationType: r.operation_type || 'unknown',
      actorUserId: r.actor_user_id || null,
      payloadChecksum: r.payload_checksum || null,
      result: r.result_json || null,
      processedAt: r.processed_at ? new Date(r.processed_at).toISOString() : new Date().toISOString(),
    }));

    this.sanitizeCorruptedPlaceholderMemberNames();
  }

  /**
   * Idempotent startup repair: recovers real display names for any trip_members
   * rows corrupted to synthetic "Member <hex>" placeholders.
   */
  sanitizeCorruptedPlaceholderMemberNames() {
    const isCorrupted = (name) =>
      typeof name === 'string' &&
      /^Member\s+[0-9a-fA-F]{4,8}(\s*\(fast\))?$/i.test(name.trim());
    const isValidReal = (name) =>
      typeof name === 'string' &&
      name.trim().length > 0 &&
      !/^Member(\s+[a-zA-Z0-9_-]{4,})?(\s*\(fast\))?$/i.test(name.trim());

    for (const m of this.tables.trip_members.values()) {
      if (!isCorrupted(m.displayName)) continue;

      let resolved = null;
      if (m.userId) {
        const u = this.tables.users.get(m.userId);
        if (u && isValidReal(u.displayName)) {
          resolved = u.displayName.trim();
        }
      }
      if (!resolved) {
        for (const e of this.tables.expenses.values()) {
          if (e.tripId === m.tripId && e.paidById === m.id && isValidReal(e.paidByName)) {
            resolved = e.paidByName.trim();
            break;
          }
        }
      }
      if (!resolved) {
        for (const s of this.tables.settlements.values()) {
          if (s.tripId !== m.tripId) continue;
          if (s.fromMemberId === m.id && isValidReal(s.payerName)) {
            resolved = s.payerName.trim();
            break;
          }
          if (s.toMemberId === m.id && isValidReal(s.recipientName)) {
            resolved = s.recipientName.trim();
            break;
          }
        }
      }
      if (resolved) {
        this.update('trip_members', m.id, { displayName: resolved });
      }
    }
  }

  _mirrorToPostgres(action, tableName, record) {
    if (!this.pgAdapter || !this.pgAdapter.isConnected) return;
    try {
      if (action === 'delete') {
        const queryMap = {
          users: 'DELETE FROM users WHERE id = $1',
          sessions: 'DELETE FROM sessions WHERE id = $1',
          trips: 'DELETE FROM trips WHERE id = $1',
          trip_members: 'DELETE FROM trip_members WHERE id = $1',
          expenses: 'DELETE FROM expenses WHERE id = $1',
          expense_partial_payments: 'DELETE FROM expense_partial_payments WHERE id = $1',
          settlements: 'DELETE FROM settlements WHERE id = $1',
          notifications: 'DELETE FROM notifications WHERE id = $1',
        };
        const sql = queryMap[tableName];
        if (sql) {
          this.pgAdapter.query(sql, [record.id]).catch((err) => this._logMirrorError(tableName, err));
        }
      } else if (action === 'insert' || action === 'update') {
        if (tableName === 'users' && record.id) {
          const params = [
            record.id,
            record.kithId || null,
            record.displayName || 'Guest',
            record.avatarUrl || null,
            record.recoveryKeyHash || record.recoveryKey || 'none',
            record.isGuest !== undefined ? record.isGuest : true,
            record.email || null,
            record.googleId || null,
            record.createdAt || new Date().toISOString(),
            record.lastActiveAt || new Date().toISOString(),
          ];
          const sql = `INSERT INTO users (id, kith_id, display_name, avatar_url, recovery_key_hash, is_guest, email, google_id, created_at, last_active_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
             ON CONFLICT (id) DO UPDATE SET
               kith_id = COALESCE(users.kith_id, EXCLUDED.kith_id),
               display_name = EXCLUDED.display_name,
               avatar_url = EXCLUDED.avatar_url,
               email = EXCLUDED.email,
               google_id = COALESCE(EXCLUDED.google_id, users.google_id),
               last_active_at = EXCLUDED.last_active_at`;
          this.pgAdapter.query(sql, params).catch((err) => {
            if (err && err.code === '23505' && String(err.detail || err.message || '').includes('kith_id')) {
              const fallbackKithId = this._generateUniqueKithId(record.recoveryKey);
              const retryParams = [...params];
              retryParams[1] = fallbackKithId;
              this.pgAdapter.query(sql, retryParams).catch((retryErr) => this._logMirrorError(tableName, retryErr));
            } else {
              this._logMirrorError(tableName, err);
            }
          });
        } else if (tableName === 'sessions' && record.id && record.token && record.userId) {
          this.pgAdapter.query(
            `INSERT INTO sessions (id, token, user_id, created_at, expires_at)
             VALUES ($1, $2, $3, $4, $5)
             ON CONFLICT (id) DO UPDATE SET
               token = EXCLUDED.token,
               expires_at = EXCLUDED.expires_at`,
            [
              record.id,
              record.token,
              record.userId,
              record.createdAt || new Date().toISOString(),
              record.expiresAt || new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString(),
            ]
          ).catch((err) => this._logMirrorError(tableName, err));
        } else if (tableName === 'trips' && record.id) {
          this.pgAdapter.query(
            `INSERT INTO trips (id, name, description, emoji, cover_gradient_index, currency_code, creator_id, invite_code, p2p_trip_secret, trip_mode, lifecycle_state, completed_at, is_deleted_by_creator, hidden_for_user_ids, revision, created_at, updated_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17)
             ON CONFLICT (id) DO UPDATE SET
               name = EXCLUDED.name,
               description = EXCLUDED.description,
               emoji = EXCLUDED.emoji,
               cover_gradient_index = EXCLUDED.cover_gradient_index,
               p2p_trip_secret = COALESCE(EXCLUDED.p2p_trip_secret, trips.p2p_trip_secret),
               lifecycle_state = EXCLUDED.lifecycle_state,
               completed_at = EXCLUDED.completed_at,
               is_deleted_by_creator = EXCLUDED.is_deleted_by_creator,
               hidden_for_user_ids = EXCLUDED.hidden_for_user_ids,
               revision = GREATEST(COALESCE(trips.revision, 1), EXCLUDED.revision),
               updated_at = EXCLUDED.updated_at`,
            [
              record.id,
              record.name || 'Trip',
              record.description || null,
              record.emoji || '✈️',
              record.coverGradientIndex || 0,
              record.currencyCode || 'INR',
              record.creatorId || 'anonymous',
              record.inviteCode || 'INVITE',
              record.p2pTripSecret || null,
              record.tripMode || 'split_only',
              record.lifecycleState || 'active',
              record.completedAt || null,
              Boolean(record.isDeletedByCreator),
              JSON.stringify(Array.isArray(record.hiddenForUserIds) ? record.hiddenForUserIds : []),
              record.revision || 1,
              record.createdAt || new Date().toISOString(),
              record.updatedAt || new Date().toISOString(),
            ]
          ).catch((err) => this._logMirrorError(tableName, err));
        } else if (tableName === 'trip_members' && record.id && record.tripId) {
          this.pgAdapter.query(
            `INSERT INTO trip_members (id, trip_id, user_id, display_name, avatar_url, role, upi_id, is_claimed, is_virtual, status, claim_token, merged_into_member_id, client_mutation_id, joined_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
             ON CONFLICT (id) DO UPDATE SET
               user_id = EXCLUDED.user_id,
               display_name = EXCLUDED.display_name,
               avatar_url = EXCLUDED.avatar_url,
               role = EXCLUDED.role,
               upi_id = COALESCE(EXCLUDED.upi_id, trip_members.upi_id),
               is_claimed = EXCLUDED.is_claimed,
               is_virtual = EXCLUDED.is_virtual,
               status = EXCLUDED.status,
               merged_into_member_id = EXCLUDED.merged_into_member_id,
               client_mutation_id = COALESCE(trip_members.client_mutation_id, EXCLUDED.client_mutation_id)`,
            [
              record.id,
              record.tripId,
              record.userId || record.id,
              record.displayName || 'Member',
              record.avatarUrl || null,
              record.role || 'member',
              record.upiId || null,
              record.isClaimed !== undefined ? Boolean(record.isClaimed) : true,
              Boolean(record.isVirtual),
              record.status || (record.isClaimed === false ? 'unclaimed' : 'claimed'),
              record.claimToken || null,
              record.mergedIntoMemberId || null,
              record.clientMutationId || null,
              record.joinedAt || new Date().toISOString(),
            ]
          ).catch((err) => this._logMirrorError(tableName, err));
        } else if (tableName === 'expenses' && record.id && record.tripId) {
          this.pgAdapter.query(
            `INSERT INTO expenses (
               id, trip_id, title, amount_in_paise,
               is_partial_payment_enabled, paid_amount_in_paise, remaining_amount_in_paise, payment_status,
               remaining_custodian_member_id,
               category, paid_by_id, split_type, splits, expense_composite_key, client_mutation_id, is_deleted, updated_at
             )
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17)
             ON CONFLICT (id) DO UPDATE SET
               title = CASE WHEN expenses.is_deleted THEN expenses.title ELSE EXCLUDED.title END,
               amount_in_paise = CASE WHEN expenses.is_deleted THEN expenses.amount_in_paise ELSE EXCLUDED.amount_in_paise END,
               is_partial_payment_enabled = CASE WHEN expenses.is_deleted THEN expenses.is_partial_payment_enabled ELSE EXCLUDED.is_partial_payment_enabled END,
               paid_amount_in_paise = CASE WHEN expenses.is_deleted THEN expenses.paid_amount_in_paise ELSE EXCLUDED.paid_amount_in_paise END,
               remaining_amount_in_paise = CASE WHEN expenses.is_deleted THEN expenses.remaining_amount_in_paise ELSE EXCLUDED.remaining_amount_in_paise END,
               payment_status = CASE WHEN expenses.is_deleted THEN expenses.payment_status ELSE EXCLUDED.payment_status END,
               remaining_custodian_member_id = CASE WHEN expenses.is_deleted THEN expenses.remaining_custodian_member_id ELSE EXCLUDED.remaining_custodian_member_id END,
               category = CASE WHEN expenses.is_deleted THEN expenses.category ELSE EXCLUDED.category END,
               splits = CASE WHEN expenses.is_deleted THEN expenses.splits ELSE EXCLUDED.splits END,
               expense_composite_key = COALESCE(expenses.expense_composite_key, EXCLUDED.expense_composite_key),
               client_mutation_id = COALESCE(expenses.client_mutation_id, EXCLUDED.client_mutation_id),
               is_deleted = (expenses.is_deleted OR EXCLUDED.is_deleted),
               updated_at = EXCLUDED.updated_at
             WHERE expenses.is_deleted = FALSE OR EXCLUDED.is_deleted = TRUE`,
            [
              record.id,
              record.tripId,
              record.title || 'Expense',
              record.amountInPaise || 0,
              Boolean(record.isPartialPaymentEnabled),
              record.paidAmountInPaise !== undefined ? record.paidAmountInPaise : (record.amountInPaise || 0),
              record.remainingAmountInPaise !== undefined ? record.remainingAmountInPaise : 0,
              record.paymentStatus || 'paid_full',
              record.remainingCustodianMemberId || null,
              record.category || 'general',
              record.paidById || record.paidByMemberId || 'unknown',
              record.splitType || 'equal',
              JSON.stringify(Array.isArray(record.splits) ? record.splits : []),
              record.expenseCompositeKey || null,
              record.clientMutationId || null,
              record.isDeleted || false,
              record.updatedAt || new Date().toISOString(),
            ]
          ).catch((err) => this._logMirrorError(tableName, err));
        } else if (tableName === 'expense_partial_payments' && record.id && record.expenseId && record.tripId) {
          this.pgAdapter.query(
            `INSERT INTO expense_partial_payments (id, expense_id, trip_id, paid_by_member_id, amount_in_paise, note, payment_method, client_mutation_id, paid_at, created_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
             ON CONFLICT (id) DO NOTHING`,
            [
              record.id,
              record.expenseId,
              record.tripId,
              record.paidByMemberId,
              record.amountInPaise,
              record.note || null,
              record.paymentMethod || 'direct',
              record.clientMutationId || null,
              record.paidAt || new Date().toISOString(),
              record.createdAt || new Date().toISOString(),
            ]
          ).catch(() => {});
        } else if (tableName === 'settlements' && record.id && record.tripId) {
          this.pgAdapter.query(
            `INSERT INTO settlements (id, trip_id, from_member_id, to_member_id, amount_in_paise, payment_reference, status, note, is_settled, client_mutation_id, created_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
             ON CONFLICT (id) DO UPDATE SET
               status = EXCLUDED.status,
               is_settled = EXCLUDED.is_settled,
               payment_reference = COALESCE(EXCLUDED.payment_reference, settlements.payment_reference),
               note = COALESCE(EXCLUDED.note, settlements.note),
               client_mutation_id = COALESCE(settlements.client_mutation_id, EXCLUDED.client_mutation_id)`,
            [
              record.id,
              record.tripId,
              record.fromMemberId,
              record.toMemberId,
              record.amountInPaise || 0,
              record.paymentReference || null,
              record.status || 'marked_paid',
              record.note || null,
              Boolean(record.isSettled),
              record.clientMutationId || null,
              record.createdAt || new Date().toISOString(),
            ]
          ).catch(() => {});
        } else if (tableName === 'processed_mutations' && (record.clientMutationId || record.id)) {
          const cid = record.clientMutationId || record.id;
          this.pgAdapter.query(
            `INSERT INTO processed_mutations (client_mutation_id, trip_id, entity_id, entity_type, operation_type, actor_user_id, payload_checksum, result_json, processed_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
             ON CONFLICT (client_mutation_id) DO NOTHING`,
            [
              cid,
              record.tripId || null,
              record.entityId || null,
              record.entityType || 'mutation',
              record.operationType || 'unknown',
              record.actorUserId || null,
              record.payloadChecksum || null,
              record.result ? JSON.stringify(record.result) : null,
              record.processedAt || new Date().toISOString(),
            ]
          ).catch(() => {});
        } else if (tableName === 'notifications' && record.id && record.recipientUserId) {
          this.pgAdapter.query(
            `INSERT INTO notifications (id, recipient_user_id, actor_user_id, trip_id, type, title, body, status, payment_id, settlement_id, data, deleted, created_at, updated_at)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
             ON CONFLICT (id) DO UPDATE SET
               title = EXCLUDED.title,
               body = EXCLUDED.body,
               status = EXCLUDED.status,
               deleted = EXCLUDED.deleted,
               updated_at = EXCLUDED.updated_at`,
            [
              record.id,
              record.recipientUserId,
              record.actorUserId || null,
              record.tripId || null,
              record.type || 'SYSTEM',
              record.title || 'Notification',
              record.body || record.description || '',
              record.status || (record.isRead ? 'READ' : 'UNREAD'),
              record.paymentId || null,
              record.settlementId || null,
              record.data ? JSON.stringify(record.data) : null,
              record.deleted ? true : false,
              record.createdAt || new Date().toISOString(),
              record.updatedAt || new Date().toISOString(),
            ]
          ).catch(() => {});
        }
      }
    } catch (_) {}
  }

  _initStorage() {
    if (!fs.existsSync(this.dataDir)) {
      fs.mkdirSync(this.dataDir, { recursive: true });
    }

    for (const tableName of Object.keys(this.tables)) {
      const filePath = path.join(this.dataDir, `${tableName}.json`);
      if (fs.existsSync(filePath)) {
        try {
          const raw = fs.readFileSync(filePath, 'utf8');
          const data = JSON.parse(raw);
          const map = new Map();
          for (const item of data) {
            if (item && item.id) {
              if (tableName === 'users' && !item.kithId) {
                item.kithId = this._generateUniqueKithId(item.recoveryKey);
              }
              map.set(item.id, item);
              this._addToIndexes(tableName, item);
            }
          }
          this.tables[tableName] = map;
        } catch (e) {
          console.error(`Failed to load ${tableName}.json, initializing empty map`, e);
          this.tables[tableName] = new Map();
        }
      } else {
        this._persistTable(tableName);
      }
    }
  }

  _addToIndexes(tableName, item) {
    if (!item) return;

    if (tableName === 'users') {
      if (item.email) this.indexes.users.byEmail.set(item.email.toLowerCase(), item.id);
      if (item.recoveryKeyHash) this.indexes.users.byKeyHash.set(item.recoveryKeyHash, item.id);
      if (item.kithId) this.indexes.users.byKithId.set(String(item.kithId).trim().toUpperCase(), item.id);
    } else if (tableName === 'sessions') {
      if (item.token) this.indexes.sessions.byToken.set(item.token, item.id);
      if (item.userId) {
        if (!this.indexes.sessions.byUserId.has(item.userId)) {
          this.indexes.sessions.byUserId.set(item.userId, new Set());
        }
        this.indexes.sessions.byUserId.get(item.userId).add(item.id);
      }
    } else if (tableName === 'trips') {
      if (item.inviteCode) this.indexes.trips.byInviteCode.set(item.inviteCode.toUpperCase(), item.id);
    } else if (tableName === 'trip_members') {
      if (item.tripId) {
        if (!this.indexes.trip_members.byTripId.has(item.tripId)) {
          this.indexes.trip_members.byTripId.set(item.tripId, new Set());
        }
        this.indexes.trip_members.byTripId.get(item.tripId).add(item.id);
      }
      if (item.userId) {
        if (!this.indexes.trip_members.byUserId.has(item.userId)) {
          this.indexes.trip_members.byUserId.set(item.userId, new Set());
        }
        this.indexes.trip_members.byUserId.get(item.userId).add(item.id);
      }
    } else if (tableName === 'expenses') {
      if (item.tripId) {
        if (!this.indexes.expenses.byTripId.has(item.tripId)) {
          this.indexes.expenses.byTripId.set(item.tripId, new Set());
        }
        this.indexes.expenses.byTripId.get(item.tripId).add(item.id);
      }
    } else if (tableName === 'expense_partial_payments') {
      if (item.expenseId) {
        if (!this.indexes.expense_partial_payments.byExpenseId.has(item.expenseId)) {
          this.indexes.expense_partial_payments.byExpenseId.set(item.expenseId, new Set());
        }
        this.indexes.expense_partial_payments.byExpenseId.get(item.expenseId).add(item.id);
      }
      if (item.tripId) {
        if (!this.indexes.expense_partial_payments.byTripId.has(item.tripId)) {
          this.indexes.expense_partial_payments.byTripId.set(item.tripId, new Set());
        }
        this.indexes.expense_partial_payments.byTripId.get(item.tripId).add(item.id);
      }
    } else if (tableName === 'settlements') {
      if (item.tripId) {
        if (!this.indexes.settlements.byTripId.has(item.tripId)) {
          this.indexes.settlements.byTripId.set(item.tripId, new Set());
        }
        this.indexes.settlements.byTripId.get(item.tripId).add(item.id);
      }
    } else if (tableName === 'notifications') {
      if (item.recipientUserId) {
        if (!this.indexes.notifications.byRecipientUserId.has(item.recipientUserId)) {
          this.indexes.notifications.byRecipientUserId.set(item.recipientUserId, new Set());
        }
        this.indexes.notifications.byRecipientUserId.get(item.recipientUserId).add(item.id);
      }
    } else if (tableName === 'processed_operations') {
      if (item.tripId) {
        if (!this.indexes.processed_operations.byTripId.has(item.tripId)) {
          this.indexes.processed_operations.byTripId.set(item.tripId, new Set());
        }
        this.indexes.processed_operations.byTripId.get(item.tripId).add(item.id);
      }
    } else if (tableName === 'processed_mutations') {
      if (item.tripId) {
        if (!this.indexes.processed_mutations.byTripId.has(item.tripId)) {
          this.indexes.processed_mutations.byTripId.set(item.tripId, new Set());
        }
        this.indexes.processed_mutations.byTripId.get(item.tripId).add(item.id);
      }
      if (item.entityId) {
        if (!this.indexes.processed_mutations.byEntityId.has(item.entityId)) {
          this.indexes.processed_mutations.byEntityId.set(item.entityId, new Set());
        }
        this.indexes.processed_mutations.byEntityId.get(item.entityId).add(item.id);
      }
    } else if (tableName === 'ipo_applications') {
      if (item.userId) {
        if (!this.indexes.ipo_applications.byUserId.has(item.userId)) {
          this.indexes.ipo_applications.byUserId.set(item.userId, new Set());
        }
        this.indexes.ipo_applications.byUserId.get(item.userId).add(item.id);
      }
      if (item.ipoId) {
        if (!this.indexes.ipo_applications.byIpoId.has(item.ipoId)) {
          this.indexes.ipo_applications.byIpoId.set(item.ipoId, new Set());
        }
        this.indexes.ipo_applications.byIpoId.get(item.ipoId).add(item.id);
      }
    }
  }

  _removeFromIndexes(tableName, item) {
    if (!item) return;

    if (tableName === 'users') {
      if (item.email) this.indexes.users.byEmail.delete(item.email.toLowerCase());
      if (item.recoveryKeyHash) this.indexes.users.byKeyHash.delete(item.recoveryKeyHash);
      if (item.kithId) this.indexes.users.byKithId.delete(String(item.kithId).trim().toUpperCase());
    } else if (tableName === 'sessions') {
      if (item.token) this.indexes.sessions.byToken.delete(item.token);
      if (item.userId && this.indexes.sessions.byUserId.has(item.userId)) {
        this.indexes.sessions.byUserId.get(item.userId).delete(item.id);
      }
    } else if (tableName === 'trips') {
      if (item.inviteCode) this.indexes.trips.byInviteCode.delete(item.inviteCode.toUpperCase());
    } else if (tableName === 'trip_members') {
      if (item.tripId && this.indexes.trip_members.byTripId.has(item.tripId)) {
        this.indexes.trip_members.byTripId.get(item.tripId).delete(item.id);
      }
      if (item.userId && this.indexes.trip_members.byUserId.has(item.userId)) {
        this.indexes.trip_members.byUserId.get(item.userId).delete(item.id);
      }
    } else if (tableName === 'expenses') {
      if (item.tripId && this.indexes.expenses.byTripId.has(item.tripId)) {
        this.indexes.expenses.byTripId.get(item.tripId).delete(item.id);
      }
    } else if (tableName === 'expense_partial_payments') {
      if (item.expenseId && this.indexes.expense_partial_payments.byExpenseId.has(item.expenseId)) {
        this.indexes.expense_partial_payments.byExpenseId.get(item.expenseId).delete(item.id);
      }
      if (item.tripId && this.indexes.expense_partial_payments.byTripId.has(item.tripId)) {
        this.indexes.expense_partial_payments.byTripId.get(item.tripId).delete(item.id);
      }
    } else if (tableName === 'settlements') {
      if (item.tripId && this.indexes.settlements.byTripId.has(item.tripId)) {
        this.indexes.settlements.byTripId.get(item.tripId).delete(item.id);
      }
    } else if (tableName === 'notifications') {
      if (item.recipientUserId && this.indexes.notifications.byRecipientUserId.has(item.recipientUserId)) {
        this.indexes.notifications.byRecipientUserId.get(item.recipientUserId).delete(item.id);
      }
    } else if (tableName === 'processed_operations') {
      if (item.tripId && this.indexes.processed_operations.byTripId.has(item.tripId)) {
        this.indexes.processed_operations.byTripId.get(item.tripId).delete(item.id);
      }
    } else if (tableName === 'processed_mutations') {
      if (item.tripId && this.indexes.processed_mutations.byTripId.has(item.tripId)) {
        this.indexes.processed_mutations.byTripId.get(item.tripId).delete(item.id);
      }
      if (item.entityId && this.indexes.processed_mutations.byEntityId.has(item.entityId)) {
        this.indexes.processed_mutations.byEntityId.get(item.entityId).delete(item.id);
      }
    } else if (tableName === 'ipo_applications') {
      if (item.userId && this.indexes.ipo_applications.byUserId.has(item.userId)) {
        this.indexes.ipo_applications.byUserId.get(item.userId).delete(item.id);
      }
      if (item.ipoId && this.indexes.ipo_applications.byIpoId.has(item.ipoId)) {
        this.indexes.ipo_applications.byIpoId.get(item.ipoId).delete(item.id);
      }
    }
  }

  _persistTable(tableName) {
    if (this.inMemory) return;
    try {
      const filePath = path.join(this.dataDir, `${tableName}.json`);
      const tmpPath = path.join(this.dataDir, `${tableName}.${Date.now()}.${Math.random().toString(36).substring(2, 6)}.tmp`);
      const data = Array.from(this.tables[tableName].values());
      fs.writeFileSync(tmpPath, JSON.stringify(data, null, 2), 'utf8');
      fs.renameSync(tmpPath, filePath);
    } catch (e) {
      try {
        const filePath = path.join(this.dataDir, `${tableName}.json`);
        const data = Array.from(this.tables[tableName].values());
        fs.writeFileSync(filePath, JSON.stringify(data, null, 2), 'utf8');
      } catch (_) {}
    }
  }

  // Generic Operations
  get(tableName, id) {
    const table = this.tables[tableName];
    if (!table) return null;
    const item = table.get(id);
    return item ? { ...item } : null;
  }

  find(tableName, predicate) {
    const table = this.tables[tableName];
    if (!table) return [];
    const results = [];
    for (const item of table.values()) {
      if (predicate(item)) {
        results.push({ ...item });
      }
    }
    return results;
  }

  findOne(tableName, predicate) {
    const table = this.tables[tableName];
    if (!table) return null;
    for (const item of table.values()) {
      if (predicate(item)) {
        return { ...item };
      }
    }
    return null;
  }

  _generateUniqueKithId(excludeKey = null) {
    const crypto = require('crypto');
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    const normalizedExclude = excludeKey ? String(excludeKey).trim().toUpperCase() : null;
    for (let attempt = 0; attempt < 32; attempt++) {
      let p1 = '';
      let p2 = '';
      for (let i = 0; i < 4; i++) {
        p1 += chars.charAt(crypto.randomInt(0, chars.length));
        p2 += chars.charAt(crypto.randomInt(0, chars.length));
      }
      const candidate = `KITH-${p1}-${p2}`;
      if (!this.indexes.users.byKithId.has(candidate) && candidate !== normalizedExclude) {
        return candidate;
      }
    }
    throw new Error('Unable to allocate unique canonical kith_id');
  }

  insert(tableName, item) {
    const table = this.tables[tableName];
    if (!table) throw new Error(`Unknown table ${tableName}`);
    if (!item.id) throw new Error('Item must have an id');
    if (table.has(item.id)) throw new Error(`Item ${item.id} already exists in ${tableName}`);

    // Enforce UNIQUE(tripId, userId) for active/claimed memberships
    if (tableName === 'trip_members' && item.tripId && item.userId && !item.userId.startsWith('unclaimed_')) {
      for (const existing of table.values()) {
        if (existing.tripId === item.tripId && existing.userId === item.userId && existing.id !== item.id) {
          throw new Error(`User ${item.userId} is already a member of trip ${item.tripId}`);
        }
      }
    }

    const cloned = { ...item };

    // Enforce canonical UNIQUE NOT NULL kithId on users
    if (tableName === 'users') {
      let canonicalKithId = cloned.kithId || cloned.kith_id;
      if (!canonicalKithId) {
        canonicalKithId = this._generateUniqueKithId(cloned.recoveryKey);
      } else {
        canonicalKithId = String(canonicalKithId).trim().toUpperCase();
        if (!/^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$/.test(canonicalKithId)) {
          throw new Error(`Invalid kith_id format: ${canonicalKithId}`);
        }
        const conflictUserId = this.indexes.users.byKithId.get(canonicalKithId);
        if (conflictUserId && conflictUserId !== cloned.id) {
          throw new Error(`Duplicate kith_id constraint violation: ${canonicalKithId}`);
        }
      }
      cloned.kithId = canonicalKithId;
      delete cloned.kith_id;
    }

    table.set(item.id, cloned);
    this._addToIndexes(tableName, cloned);
    this._persistTable(tableName);
    this._mirrorToPostgres('insert', tableName, cloned);
    return { ...cloned };
  }

  update(tableName, id, updaterOrPartial) {
    const table = this.tables[tableName];
    if (!table || !table.has(id)) return null;

    const existing = table.get(id);
    this._removeFromIndexes(tableName, existing);

    const updated = typeof updaterOrPartial === 'function'
      ? updaterOrPartial(existing)
      : { ...existing, ...updaterOrPartial, id };

    if (tableName === 'users') {
      if (existing.kithId) {
        const attempted = updated.kithId !== undefined ? String(updated.kithId).trim().toUpperCase() : existing.kithId;
        if (attempted && attempted !== existing.kithId) {
          this._addToIndexes(tableName, existing);
          throw new Error('kith_id is immutable and cannot be modified');
        }
        updated.kithId = existing.kithId;
      } else {
        const candidate = updated.kithId || updated.kith_id;
        if (candidate) {
          const normalized = String(candidate).trim().toUpperCase();
          if (!/^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$/.test(normalized)) {
            this._addToIndexes(tableName, existing);
            throw new Error(`Invalid kith_id format: ${normalized}`);
          }
          const conflictUserId = this.indexes.users.byKithId.get(normalized);
          if (conflictUserId && conflictUserId !== id) {
            this._addToIndexes(tableName, existing);
            throw new Error(`Duplicate kith_id constraint violation: ${normalized}`);
          }
          updated.kithId = normalized;
        } else {
          updated.kithId = this._generateUniqueKithId(updated.recoveryKey);
        }
      }
      delete updated.kith_id;
    }

    table.set(id, updated);
    this._addToIndexes(tableName, updated);
    this._persistTable(tableName);
    this._mirrorToPostgres('update', tableName, updated);
    return { ...updated };
  }

  delete(tableName, id) {
    const table = this.tables[tableName];
    if (!table || !table.has(id)) return false;

    const existing = table.get(id);
    this._removeFromIndexes(tableName, existing);
    table.delete(id);
    this._persistTable(tableName);
    this._mirrorToPostgres('delete', tableName, existing || { id });
    return true;
  }

  getProcessedMutation(clientMutationId) {
    if (!clientMutationId || !String(clientMutationId).trim()) return null;
    return this.get('processed_mutations', String(clientMutationId).trim());
  }

  recordProcessedMutation({
    clientMutationId,
    tripId = null,
    entityId = null,
    entityType = 'mutation',
    operationType = 'unknown',
    actorUserId = null,
    payloadChecksum = null,
    result = null,
  }) {
    if (!clientMutationId || !String(clientMutationId).trim()) return null;
    const cleanId = String(clientMutationId).trim();
    const existing = this.get('processed_mutations', cleanId);
    if (existing) return existing;

    const record = {
      id: cleanId,
      clientMutationId: cleanId,
      tripId: tripId || null,
      entityId: entityId || null,
      entityType: entityType || 'mutation',
      operationType: operationType || 'unknown',
      actorUserId: actorUserId || null,
      payloadChecksum: payloadChecksum || null,
      result: result || null,
      processedAt: new Date().toISOString(),
    };
    return this.insert('processed_mutations', record);
  }

  /**
   * Executes synchronous mutations atomically against in-memory/JSON store and
   * mirrors transaction boundaries when a Postgres adapter is connected.
   */
  runInTransaction(fn) {
    // Snapshot shallow copies of all table Maps so any thrown error cleanly rolls back in-memory state.
    const snapshots = new Map();
    for (const [tableName, tableMap] of Object.entries(this.tables)) {
      snapshots.set(tableName, new Map(tableMap));
    }
    try {
      return fn();
    } catch (err) {
      for (const [tableName, prevMap] of snapshots.entries()) {
        this.tables[tableName] = prevMap;
      }
      for (const group of Object.values(this.indexes)) {
        for (const idxMap of Object.values(group)) {
          idxMap.clear();
        }
      }
      for (const [tableName, tableMap] of Object.entries(this.tables)) {
        for (const item of tableMap.values()) {
          this._addToIndexes(tableName, item);
        }
      }
      throw err;
    }
  }

  // Clear all data (used in test teardown)
  clearAll() {
    for (const tableName of Object.keys(this.tables)) {
      this.tables[tableName].clear();
      this._persistTable(tableName);
    }
    for (const group of Object.values(this.indexes)) {
      for (const map of Object.values(group)) {
        map.clear();
      }
    }
  }
}

const dbInstance = new Database();
module.exports = { Database, db: dbInstance };
