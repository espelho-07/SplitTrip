const { describe, test, beforeEach, afterEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');

const app = require('../src/app');
const { db } = require('../src/db/database');
const { DatabaseManager } = require('../src/db/db_manager');
const PostgresAdapter = require('../src/db/postgres_adapter');
const rateLimiter = require('../src/middleware/rate_limiter');
const authService = require('../src/services/auth_service');
const tripService = require('../src/services/trip_service');
const expenseService = require('../src/services/expense_service');
const settlementService = require('../src/services/settlement_service');
const notificationService = require('../src/services/notification_service');

async function withServer(fn) {
  const server = http.createServer(app);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address();
  const baseUrl = `http://127.0.0.1:${addr.port}`;
  try {
    await fn(baseUrl);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
}

async function apiJson(baseUrl, method, urlPath, token = null, body = undefined, extraHeaders = {}) {
  const headers = {
    'Content-Type': 'application/json',
    ...extraHeaders,
  };
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }
  const res = await fetch(`${baseUrl}${urlPath}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  let payload = null;
  try {
    payload = await res.json();
  } catch (_) {
    payload = null;
  }
  return { status: res.status, headers: res.headers, body: payload };
}

describe('Launch-Day Readiness Gate (Backend Chaos, Persistence, Identity & Security)', () => {
  beforeEach(() => {
    db.setPostgresAdapter(null);
    db.clearAll();
    Object.values(rateLimiter.instances).forEach((inst) => inst.reset());
  });

  afterEach(() => {
    db.setPostgresAdapter(null);
    Object.values(rateLimiter.instances).forEach((inst) => inst.reset());
  });

  test('Scenario 1: Mass Install Spike (50 concurrent NAT guest signups have 0 429s, unique KITH IDs) + PG 23505 Kith ID retry', async () => {
    await withServer(async (baseUrl) => {
      const requests = Array.from({ length: 50 }, (_, idx) =>
        apiJson(
          baseUrl,
          'POST',
          '/api/auth/guest',
          null,
          { displayName: `LaunchUser${idx}` },
          { 'X-Test-Rate-Limit': '1' }
        )
      );

      const responses = await Promise.all(requests);
      const kithIds = new Set();

      for (const res of responses) {
        assert.notEqual(res.status, 429, 'Shared Wi-Fi spike must never trigger false 429 lockout');
        assert.ok(res.status === 200 || res.status === 201, `Expected 200/201, got ${res.status}`);
        const user = res.body?.data?.user || res.body?.user;
        assert.ok(user?.id, 'User ID must be issued');
        assert.match(user.kithId, /^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$/);
        kithIds.add(user.kithId);
      }

      assert.equal(kithIds.size, 50, 'All 50 concurrent Kith IDs must be globally unique');
    });

    // Verify PG 23505 unique-conflict retry generates a fresh Kith ID cleanly without unhandled rejection
    const recordedQueries = [];
    let userInsertCount = 0;
    const mockPgAdapter = {
      isConnected: true,
      query(sql, params) {
        recordedQueries.push({ sql, params });
        if (String(sql).includes('INSERT INTO users')) {
          userInsertCount += 1;
          if (userInsertCount === 1) {
            const err = new Error('duplicate key value violates unique constraint "users_kith_id_key"');
            err.code = '23505';
            err.detail = 'Key (kith_id)=(KITH-COLL-IDE1) already exists.';
            return Promise.reject(err);
          }
        }
        return Promise.resolve({ rows: [] });
      },
    };
    db.setPostgresAdapter(mockPgAdapter);

    const created = authService.createGuest({ displayName: 'RetryUser' });
    await new Promise((resolve) => setTimeout(resolve, 25));

    assert.ok(created.user?.kithId);
    assert.equal(userInsertCount, 2, 'Expected 1 automatic retry after 23505 kith_id collision');
    const firstKith = recordedQueries.filter((q) => q.sql.includes('INSERT INTO users'))[0].params[1];
    const secondKith = recordedQueries.filter((q) => q.sql.includes('INSERT INTO users'))[1].params[1];
    assert.notEqual(firstKith, secondKith, 'Fallback retry must swap in a fresh unique Kith ID');
  });

  test('Scenario 2: Production Persistence Fail-Fast, PG_POOL_MAX=25 & Idempotent 011 Schema Parity Migration', async () => {
    const prevNodeEnv = process.env.NODE_ENV;
    const prevDbUrl = process.env.DATABASE_URL;
    const prevDbEngine = process.env.DB_ENGINE;

    try {
      process.env.NODE_ENV = 'production';
      delete process.env.DATABASE_URL;
      delete process.env.DB_ENGINE;

      const prodDbManager = new DatabaseManager();
      await assert.rejects(
        () => prodDbManager.init(),
        /DATABASE_URL is required/,
        'Production startup without DATABASE_URL must fail fast instead of falling back to JSON files'
      );
    } finally {
      process.env.NODE_ENV = prevNodeEnv;
      if (prevDbUrl !== undefined) process.env.DATABASE_URL = prevDbUrl;
      else delete process.env.DATABASE_URL;
      if (prevDbEngine !== undefined) process.env.DB_ENGINE = prevDbEngine;
      else delete process.env.DB_ENGINE;
    }

    const adapter = new PostgresAdapter('postgres://kith:kith@127.0.0.1:5432/kith_test');
    try {
      assert.equal(adapter.pool.options.max, 25, 'Default PostgreSQL pool max should support 25 concurrent workers');
    } finally {
      await adapter.pool.end();
    }

    const migrationPath = path.join(__dirname, '..', 'migrations', '011_launch_schema_parity.sql');
    assert.ok(fs.existsSync(migrationPath), '011_launch_schema_parity.sql must exist');
    const sql = fs.readFileSync(migrationPath, 'utf8');
    for (const token of [
      'ADD COLUMN IF NOT EXISTS p2p_trip_secret',
      'ADD COLUMN IF NOT EXISTS is_virtual',
      'DROP CONSTRAINT IF EXISTS trip_members_user_id_fkey',
      'ADD COLUMN IF NOT EXISTS remaining_custodian_member_id',
      'ADD COLUMN IF NOT EXISTS splits',
      'ADD COLUMN IF NOT EXISTS expense_composite_key',
      'ADD COLUMN IF NOT EXISTS status',
    ]) {
      assert.ok(sql.includes(token), `011 migration missing idempotent clause: ${token}`);
    }
  });

  test('Scenario 3: Offline Sync Reconnect Idempotency, Custody Forwarding & Account Deletion Virtual Preservation', async () => {
    const darpan = authService.createGuest({ displayName: 'Darpan' });
    const nil = authService.createGuest({ displayName: 'Nil' });
    const trip = tripService.createTrip(darpan.user, { name: 'Cold Start Squad', inviteCode: 'COLD26' });
    tripService.joinTripByCode(nil.user, 'COLD26');

    const mDarpan = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === darpan.user.id);
    const mNil = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === nil.user.id);

    await withServer(async (baseUrl) => {
      const opBody = {
        operations: [
          {
            operationId: 'op_launch_advance_1',
            clientMutationId: 'mut_launch_advance_1',
            type: 'EXPENSE_CREATED',
            payload: {
              id: 'exp_launch_advance_1',
              title: 'Houseboat Advance',
              amountInPaise: 1000000,
              paidById: mDarpan.id,
              splitType: 'equal',
              isPartialPaymentEnabled: true,
              paidAmountInPaise: 350000,
              remainingCustodianMemberId: mDarpan.id,
              splits: [
                { memberId: mDarpan.id, amountInPaise: 500000 },
                { memberId: mNil.id, amountInPaise: 500000 },
              ],
            },
          },
        ],
      };

      const firstSync = await apiJson(
        baseUrl,
        'POST',
        `/api/trips/${trip.id}/sync-operations`,
        darpan.token,
        opBody
      );
      assert.equal(firstSync.status, 200);
      assert.equal(firstSync.body.data.processedCount, 1);
      assert.equal(firstSync.body.data.results[0].status, 'APPLIED');

      // Reconnect storm replays same clientMutationId -> must deduplicate cleanly
      const replaySync = await apiJson(
        baseUrl,
        'POST',
        `/api/trips/${trip.id}/sync-operations`,
        darpan.token,
        opBody
      );
      assert.equal(replaySync.status, 200);
      assert.equal(replaySync.body.data.results[0].status, 'ALREADY_PROCESSED');
      assert.equal(replaySync.body.data.results[0].idempotentReplay, true);

      const expenses = db.find('expenses', (e) => e.tripId === trip.id && !e.isDeleted);
      assert.equal(expenses.length, 1);
      assert.equal(expenses[0].remainingCustodianMemberId, mDarpan.id);

      // Nil deletes his account via DELETE /api/auth/account -> shared trip spot preserved as VIRTUAL "Nil"
      const delRes = await apiJson(baseUrl, 'DELETE', '/api/auth/account', nil.token);
      assert.equal(delRes.status, 200);

      const nilAfterDelete = db.findOne('trip_members', (m) => m.id === mNil.id);
      assert.ok(nilAfterDelete, 'Nil member row must remain in shared trip ledger');
      assert.equal(nilAfterDelete.isVirtual, true);
      assert.equal(nilAfterDelete.userId, null);
      assert.equal(nilAfterDelete.displayName, 'Nil');
      assert.ok(!/^Member\s+[0-9a-f]+$/i.test(nilAfterDelete.displayName));
    });
  });

  test('Scenario 4: 7-Member Squad Governance, Name Lock 409, Custody Transfer, IDOR 403, Leave/Reclaim, Creator Delete & 7-Day Purge', async () => {
    const darpan = authService.createGuest({ displayName: 'Darpan' });
    const nil = authService.createGuest({ displayName: 'Nil' });
    const meet = authService.createGuest({ displayName: 'Meet' });
    const rushi = authService.createGuest({ displayName: 'Rushi' });
    const outsider = authService.createGuest({ displayName: 'Outsider' });

    const trip = tripService.createTrip(darpan.user, { name: 'Goa Launch Squad', inviteCode: 'XK6PNG' });
    tripService.joinTripByCode(nil.user, '  xk6png  ');
    tripService.joinTripByCode(meet.user, 'XK6PNG');
    tripService.joinTripByCode(rushi.user, 'XK6PNG');

    const tripAfterYash = tripService.addMember(trip.id, darpan.user.id, { displayName: 'Yash', isVirtual: true });
    const yash = tripAfterYash.members.find((m) => m.displayName === 'Yash');
    tripService.addMember(trip.id, darpan.user.id, { displayName: 'Karan', isVirtual: true });
    tripService.addMember(trip.id, darpan.user.id, { displayName: 'Bharat', isVirtual: true });

    const mDarpan = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === darpan.user.id);
    const mNil = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === nil.user.id);
    const mRushi = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === rushi.user.id);

    const { expense } = expenseService.createExpense(darpan.user, trip.id, {
      title: 'Villa Advance',
      amountInPaise: 1000000,
      paidById: mDarpan.id,
      splitType: 'equal',
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000,
      remainingCustodianMemberId: mDarpan.id,
      splits: [
        { memberId: mDarpan.id, amountInPaise: 500000 },
        { memberId: mNil.id, amountInPaise: 500000 },
      ],
    });

    await withServer(async (baseUrl) => {
      // 1. Active-trip Display Name lock (409)
      const lockRes = await apiJson(baseUrl, 'PATCH', '/api/users/me', nil.token, {
        displayName: 'NilRenamed',
      });
      assert.equal(lockRes.status, 409);

      // 2. Non-creator blocked from adding virtual members (403)
      const nonCreatorVirtual = await apiJson(
        baseUrl,
        'POST',
        `/api/trips/${trip.id}/members`,
        nil.token,
        { displayName: 'RogueVirtual', isVirtual: true }
      );
      assert.equal(nonCreatorVirtual.status, 403);

      // 3. Darpan transfers advance custody -> Nil via PATCH /custody
      const custodyRes = await apiJson(
        baseUrl,
        'PATCH',
        `/api/trips/${trip.id}/expenses/${expense.id}/custody`,
        darpan.token,
        { targetMemberId: mNil.id, clientMutationId: 'mut_custody_nil' }
      );
      assert.equal(custodyRes.status, 200);
      assert.equal(custodyRes.body.data.remainingCustodianMemberId, mNil.id);

      // 4. Nil pays remaining ₹6,500 installment
      const payRemRes = await apiJson(
        baseUrl,
        'POST',
        `/api/trips/${trip.id}/expenses/${expense.id}/partial-payments`,
        nil.token,
        {
          paidByMemberId: mNil.id,
          amountInPaise: 650000,
          clientMutationId: 'mut_pay_rem_nil',
        }
      );
      assert.equal(payRemRes.status, 201);
      assert.equal(payRemRes.body.data.expense.remainingAmountInPaise, 0);

      // 5. Settlement: non-party spoofing virtual member is blocked (403); actual debtor Darpan settles -> Nil (201);
      //    and cross-trip outsider replaying the known settlement id is blocked with 403
      const spoofVirtualRes = await apiJson(
        baseUrl,
        'POST',
        `/api/trips/${trip.id}/settle`,
        meet.token,
        {
          clientMutationId: 'mut_stl_spoof_1',
          fromMemberId: yash.id,
          toMemberId: mDarpan.id,
          amountInPaise: 100000,
        }
      );
      assert.equal(spoofVirtualRes.status, 403, 'Non-participant must not record settlements on behalf of virtual member');

      const validSettleRes = await apiJson(
        baseUrl,
        'POST',
        `/api/trips/${trip.id}/settle`,
        darpan.token,
        {
          id: 'stl_goa_known_1',
          clientMutationId: 'mut_stl_goa_1',
          fromMemberId: mDarpan.id,
          toMemberId: mNil.id,
          amountInPaise: 150000,
        }
      );
      assert.equal(validSettleRes.status, 201);

      const idorSettleRes = await apiJson(
        baseUrl,
        'POST',
        `/api/trips/${trip.id}/settle`,
        outsider.token,
        {
          id: 'stl_goa_known_1',
          fromMemberId: mDarpan.id,
          toMemberId: mNil.id,
          amountInPaise: 150000,
        }
      );
      assert.equal(idorSettleRes.status, 403, 'Outsider replaying known settlement id must still get 403 IDOR block');

      // 6. Rushi leaves -> preserved as VIRTUAL "Rushi", receives 0 notifications, then reclaims via lowercase/spaced code
      const leaveRes = await apiJson(baseUrl, 'POST', `/api/trips/${trip.id}/leave`, rushi.token);
      assert.equal(leaveRes.status, 200);

      const leftMember = db.findOne('trip_members', (m) => m.id === mRushi.id);
      assert.equal(leftMember.isVirtual, true);
      assert.equal(leftMember.userId, null);
      assert.equal(leftMember.displayName, 'Rushi');

      const blockedNotif = notificationService.createNotification({
        recipientUserId: rushi.user.id,
        actorUserId: darpan.user.id,
        actorName: 'Darpan',
        tripId: trip.id,
        tripName: trip.name,
        type: 'EXPENSE_ADDED',
        title: 'Should be suppressed',
      });
      assert.equal(blockedNotif, null, 'Departed/virtual member must receive zero subsequent notifications');

      const previewRes = await apiJson(
        baseUrl,
        'GET',
        '/api/trips/code/%20xk6png%20',
        rushi.token
      );
      assert.equal(previewRes.status, 200);
      const claimCandidates = previewRes.body.data.unclaimedMembers || [];
      assert.ok(
        claimCandidates.some((m) => m.id === mRushi.id && m.displayName === 'Rushi'),
        'Re-scanning code must expose "Join as Rushi" under CLAIM YOUR SPOT'
      );

      const reclaimRes = await apiJson(baseUrl, 'POST', '/api/trips/join', rushi.token, {
        inviteCode: '  xk6png ',
        claimMemberId: mRushi.id,
      });
      assert.equal(reclaimRes.status, 200);
      const reclaimed = db.findOne('trip_members', (m) => m.id === mRushi.id);
      assert.equal(reclaimed.userId, rushi.user.id);
      assert.equal(reclaimed.isVirtual, false);

      // 7. Creator Darpan deletes active trip -> auto-completes with isDeletedByCreator for joined members
      const creatorDelRes = await apiJson(baseUrl, 'DELETE', `/api/trips/${trip.id}`, darpan.token);
      assert.equal(creatorDelRes.status, 200);

      const nilTripView = await apiJson(baseUrl, 'GET', `/api/trips/${trip.id}`, nil.token);
      assert.equal(nilTripView.status, 200);
      assert.equal(nilTripView.body.data.lifecycleState, 'completed');
      assert.equal(nilTripView.body.data.isDeletedByCreator, true);

      // 8. 7-Day completed trip notification purge
      const eightDaysAgo = new Date(Date.now() - 8 * 24 * 60 * 60 * 1000).toISOString();
      db.update('trips', trip.id, {
        lifecycleState: 'completed',
        status: 'completed',
        completedAt: eightDaysAgo,
      });
      db.insert('notifications', {
        id: 'notif_old_goa_1',
        recipientUserId: nil.user.id,
        tripId: trip.id,
        type: 'EXPENSE_ADDED',
        title: 'Old Goa alert',
        body: 'Should purge after 7 days',
        isRead: false,
        createdAt: eightDaysAgo,
      });
      const purged = notificationService.purgeExpiredCompletedTripNotifications(new Date());
      assert.ok(purged >= 1, 'Expected notifications for trips completed > 7 days ago to purge');
      assert.equal(db.get('notifications', 'notif_old_goa_1'), null);
    });
  });
});
