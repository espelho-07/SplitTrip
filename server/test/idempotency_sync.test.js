'use strict';

const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const crypto = require('node:crypto');

const { db } = require('../src/db/database');
const app = require('../src/app');

describe('Zero-Duplication Sync & Processed Mutations Idempotency Tests', () => {
  let server;
  let baseUrl;
  let tokenA;
  let userAId;
  let tripId;
  let memberAId;
  let memberBId;

  function computeClientMutationId(tId, entityId, opType, tsMs) {
    return crypto
      .createHash('sha256')
      .update(`${tId}|${entityId}|${opType}|${tsMs}`)
      .digest('hex');
  }

  before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address();
    baseUrl = `http://127.0.0.1:${addr.port}`;
  });

  after(async () => {
    if (server) {
      await new Promise((resolve) => server.close(resolve));
    }
  });

  beforeEach(async () => {
    db.clearAll();

    const guestRes = await fetch(`${baseUrl}/api/auth/guest`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ displayName: 'Alice' }),
    });
    const guestJson = (await guestRes.json()).data;
    tokenA = guestJson.token;
    userAId = guestJson.user.id;

    const tripRes = await fetch(`${baseUrl}/api/trips`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${tokenA}`,
      },
      body: JSON.stringify({
        name: 'Spiti Offline Trek',
        currencyCode: 'INR',
        initialFriendNames: ['Bob'],
      }),
    });
    const trip = (await tripRes.json()).data;
    tripId = trip.id;
    memberAId = trip.members.find((m) => m.userId === userAId).id;
    memberBId = trip.members.find((m) => m.displayName === 'Bob').id;
  });

  it('1. 3x concurrent replay with same clientMutationId creates strictly 1 expense, returns 200 OK on replays, and preserves exact integer paise balances', async () => {
    const expenseId = `exp_${crypto.randomUUID()}`;
    const mutId = computeClientMutationId(tripId, expenseId, 'addExpense', 1764288000000);

    const payload = {
      id: expenseId,
      clientMutationId: mutId,
      title: 'Hotel Deposit',
      amountInPaise: 500000,
      paidById: memberAId,
      category: 'stay',
      splitType: 'equal',
      splits: [
        { memberId: memberAId, amountInPaise: 250000 },
        { memberId: memberBId, amountInPaise: 250000 },
      ],
    };

    const reqInit = {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${tokenA}`,
      },
      body: JSON.stringify(payload),
    };

    // Fire 3 identical requests concurrently (race stress test)
    const responses = await Promise.all([
      fetch(`${baseUrl}/api/trips/${tripId}/expenses`, reqInit),
      fetch(`${baseUrl}/api/trips/${tripId}/expenses`, reqInit),
      fetch(`${baseUrl}/api/trips/${tripId}/expenses`, reqInit),
    ]);

    const statuses = responses.map((r) => r.status).sort();
    assert.deepStrictEqual(statuses, [200, 200, 201], 'First creates 201, replays return 200 OK');

    const bodies = await Promise.all(responses.map((r) => r.json()));
    for (const body of bodies) {
      assert.strictEqual(body.data.expense.id, expenseId);
      assert.strictEqual(body.data.expense.amountInPaise, 500000);
    }

    // Verify strictly 1 expense and 1 processed_mutations entry exist in DB
    const dbExpenses = db.find('expenses', (e) => e.tripId === tripId);
    assert.strictEqual(dbExpenses.length, 1);

    const processed = db.getProcessedMutation(mutId);
    assert.ok(processed, 'processed_mutations must record client_mutation_id');
    assert.strictEqual(processed.entityId, expenseId);

    // Exact MoneyEngine integer paise balance check
    const summaryRes = await fetch(`${baseUrl}/api/trips/${tripId}/expenses/balance/summary`, {
      headers: { Authorization: `Bearer ${tokenA}` },
    });
    const summary = (await summaryRes.json()).data;
    assert.strictEqual(summary.totalTripSpendingInPaise, 500000);
    assert.strictEqual(summary.netBalancesInPaise[memberAId], 250000);
    assert.strictEqual(summary.netBalancesInPaise[memberBId], -250000);
  });

  it('2. /sync-operations & /settle deduplicate clientMutationId replays and return canonical records cleanly', async () => {
    const expId = `exp_${crypto.randomUUID()}`;
    const addMutId = computeClientMutationId(tripId, expId, 'addExpense', 1764288010000);

    const op = {
      id: addMutId,
      clientMutationId: addMutId,
      type: 'addExpense',
      payload: {
        id: expId,
        tripId,
        title: 'Dinner',
        amountInPaise: 200000,
        paidById: memberAId,
        splits: [
          { memberId: memberAId, amountInPaise: 100000 },
          { memberId: memberBId, amountInPaise: 100000 },
        ],
      },
    };

    const [sync1, sync2] = await Promise.all([
      fetch(`${baseUrl}/api/trips/${tripId}/sync-operations`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${tokenA}`,
        },
        body: JSON.stringify({ operations: [op] }),
      }).then((r) => r.json()),
      fetch(`${baseUrl}/api/trips/${tripId}/sync-operations`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${tokenA}`,
        },
        body: JSON.stringify({ operations: [op, op] }),
      }).then((r) => r.json()),
    ]);

    assert.strictEqual(sync1.data.results[0].entityId, expId);
    assert.strictEqual(sync2.data.results[1].status, 'ALREADY_PROCESSED');
    assert.strictEqual(db.find('expenses', (e) => e.tripId === tripId).length, 1);

    // Record settlement idempotently via /expenses/settle
    const stlId = `stl_${crypto.randomUUID()}`;
    const stlMutId = computeClientMutationId(tripId, stlId, 'recordSettlement', 1764288020000);
    const stlBody = {
      id: stlId,
      clientMutationId: stlMutId,
      fromMemberId: memberBId,
      toMemberId: memberAId,
      amountInPaise: 100000,
    };

    const s1 = await fetch(`${baseUrl}/api/trips/${tripId}/expenses/settle`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify(stlBody),
    });
    const s2 = await fetch(`${baseUrl}/api/trips/${tripId}/expenses/settle`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify(stlBody),
    });
    assert.strictEqual(s1.status, 201);
    assert.strictEqual(s2.status, 200);
    assert.strictEqual(db.find('settlements', (s) => s.tripId === tripId).length, 1);
  });

  it('3. Tombstone Protection: deleting an expense prevents stale offline updates from resurrecting it', async () => {
    const expId = `exp_${crypto.randomUUID()}`;
    const createRes = await fetch(`${baseUrl}/api/trips/${tripId}/expenses`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({
        id: expId,
        clientMutationId: computeClientMutationId(tripId, expId, 'addExpense', 1764288030000),
        title: 'Scooter Rental',
        amountInPaise: 120000,
        paidById: memberAId,
        splits: [
          { memberId: memberAId, amountInPaise: 60000 },
          { memberId: memberBId, amountInPaise: 60000 },
        ],
      }),
    });
    assert.strictEqual(createRes.status, 201);

    // Delete the expense
    const delRes = await fetch(`${baseUrl}/api/trips/${tripId}/expenses/${expId}`, {
      method: 'DELETE',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({
        clientMutationId: computeClientMutationId(tripId, expId, 'deleteExpense', 1764288040000),
      }),
    });
    assert.strictEqual(delRes.status, 200);

    // Attempt stale offline update for the tombstoned expense -> must NOT resurrect!
    const staleUpdate = await fetch(`${baseUrl}/api/trips/${tripId}/expenses/${expId}`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({
        clientMutationId: computeClientMutationId(tripId, expId, 'updateExpense', 1764288035000),
        title: 'Scooter Rental Edited Offline',
        amountInPaise: 140000,
        paidById: memberAId,
        splits: [
          { memberId: memberAId, amountInPaise: 70000 },
          { memberId: memberBId, amountInPaise: 70000 },
        ],
      }),
    });
    assert.strictEqual(staleUpdate.status, 200);
    const updateBody = await staleUpdate.json();
    assert.strictEqual(updateBody.data.expense.isDeleted, true);

    const activeExpenses = (
      await (
        await fetch(`${baseUrl}/api/trips/${tripId}/expenses`, {
          headers: { Authorization: `Bearer ${tokenA}` },
        })
      ).json()
    ).data;
    assert.strictEqual(activeExpenses.length, 0, 'Tombstoned expense must stay deleted');
  });

  it('4. POST /api/trips/:tripId/settle, /partial-payments, and /members deduplicate replays transactionally with 200 OK', async () => {
    const expId = `exp_${crypto.randomUUID()}`;
    const expRes = await fetch(`${baseUrl}/api/trips/${tripId}/expenses`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({
        id: expId,
        clientMutationId: computeClientMutationId(tripId, expId, 'addExpense', 1764289000000),
        title: 'Spiti Homestay',
        amountInPaise: 1000000,
        paidById: memberAId,
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 400000,
        splits: [
          { memberId: memberAId, amountInPaise: 500000 },
          { memberId: memberBId, amountInPaise: 500000 },
        ],
      }),
    });
    assert.strictEqual(expRes.status, 201);

    // Partial payment 2x replay
    const ppId = `epp_${crypto.randomUUID()}`;
    const ppMutId = computeClientMutationId(tripId, ppId, 'recordExpensePartialPayment', 1764289005000);
    const ppPayload = {
      id: ppId,
      clientMutationId: ppMutId,
      paidByMemberId: memberBId,
      amountInPaise: 600000,
      note: 'Final balance',
    };
    const [pp1, pp2] = await Promise.all([
      fetch(`${baseUrl}/api/trips/${tripId}/expenses/${expId}/partial-payments`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
        body: JSON.stringify(ppPayload),
      }),
      fetch(`${baseUrl}/api/trips/${tripId}/expenses/${expId}/partial-payments`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
        body: JSON.stringify(ppPayload),
      }),
    ]);
    assert.deepStrictEqual([pp1.status, pp2.status].sort(), [200, 201]);
    assert.strictEqual(db.find('expense_partial_payments', (p) => p.expenseId === expId).length, 2);

    // Member creation 2x replay
    const mbrId = crypto.randomUUID();
    const mbrMutId = computeClientMutationId(tripId, mbrId, 'addMember', 1764289008000);
    const m1 = await fetch(`${baseUrl}/api/trips/${tripId}/members`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({ id: mbrId, displayName: 'Charlie', clientMutationId: mbrMutId }),
    });
    const m2 = await fetch(`${baseUrl}/api/trips/${tripId}/members`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({ id: mbrId, displayName: 'Charlie', clientMutationId: mbrMutId }),
    });
    assert.strictEqual(m1.status, 201);
    assert.strictEqual(m2.status, 200);
    assert.strictEqual(db.find('trip_members', (m) => m.tripId === tripId).length, 3);

    // Top-level /api/trips/:tripId/settle 3x concurrent replay
    const stlId = crypto.randomUUID();
    const stlMutId = computeClientMutationId(tripId, stlId, 'recordTripSettlement', 1764289010000);
    const settleReq = {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({
        id: stlId,
        clientMutationId: stlMutId,
        fromMemberId: memberAId,
        toMemberId: memberBId,
        amountInPaise: 100000,
      }),
    };
    const [s1, s2, s3] = await Promise.all([
      fetch(`${baseUrl}/api/trips/${tripId}/settle`, settleReq),
      fetch(`${baseUrl}/api/trips/${tripId}/settle`, settleReq),
      fetch(`${baseUrl}/api/trips/${tripId}/settle`, settleReq),
    ]);
    assert.deepStrictEqual([s1.status, s2.status, s3.status].sort(), [200, 200, 201]);
    assert.strictEqual(db.find('settlements', (s) => s.tripId === tripId).length, 1);
  });

  it('5. Field-level 3-way ExpenseMerge & Postgres ON CONFLICT tombstone/clock_timestamp invariants', async () => {
    const fs = require('fs');
    const path = require('path');
    const expId = `exp_${crypto.randomUUID()}`;
    const baseMs = Date.now() - 180000;
    const t0 = new Date(baseMs).toISOString();
    const t1 = new Date(baseMs + 60000).toISOString();
    const t2 = new Date(Date.now() + 60000).toISOString();

    await fetch(`${baseUrl}/api/trips/${tripId}/expenses`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({
        id: expId,
        clientMutationId: computeClientMutationId(tripId, expId, 'addExpense', 1764289100000),
        title: 'Base Hotel',
        amountInPaise: 1000000,
        category: 'stay',
        paidById: memberAId,
        splits: [
          { memberId: memberAId, amountInPaise: 500000 },
          { memberId: memberBId, amountInPaise: 500000 },
        ],
      }),
    });

    // Server receives newer edit changing category from 'stay' -> 'activities'
    const putServer = await fetch(`${baseUrl}/api/trips/${tripId}/expenses/${expId}`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({
        clientMutationId: computeClientMutationId(tripId, expId, 'updateExpense', 1764289102000),
        title: 'Base Hotel',
        amountInPaise: 1000000,
        category: 'activities',
        paidById: memberAId,
        splits: [
          { memberId: memberAId, amountInPaise: 500000 },
          { memberId: memberBId, amountInPaise: 500000 },
        ],
        updatedAt: t2,
      }),
    });
    assert.strictEqual(putServer.status, 200);

    // Older offline device changed title from 'Base Hotel' -> 'Himalayan Villa' while category stayed 'stay'
    const baseSnapshot = {
      id: expId,
      tripId,
      title: 'Base Hotel',
      amountInPaise: 1000000,
      category: 'stay',
      paidById: memberAId,
      splitType: 'equal',
      splits: [
        { memberId: memberAId, amountInPaise: 500000 },
        { memberId: memberBId, amountInPaise: 500000 },
      ],
      updatedAt: t0,
    };
    const putOfflineMerge = await fetch(`${baseUrl}/api/trips/${tripId}/expenses/${expId}`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokenA}` },
      body: JSON.stringify({
        clientMutationId: computeClientMutationId(tripId, expId, 'updateExpense', 1764289101000),
        title: 'Himalayan Villa',
        amountInPaise: 1000000,
        category: 'stay',
        paidById: memberAId,
        splits: [
          { memberId: memberAId, amountInPaise: 500000 },
          { memberId: memberBId, amountInPaise: 500000 },
        ],
        updatedAt: t1,
        baseExpense: baseSnapshot,
      }),
    });
    assert.strictEqual(putOfflineMerge.status, 200);
    const merged = (await putOfflineMerge.json()).data.expense;
    assert.strictEqual(merged.title, 'Himalayan Villa');
    assert.strictEqual(merged.category, 'activities');

    // Verify Postgres mirror ON CONFLICT SQL preserves tombstones and migrations specify clock_timestamp()
    const capturedQueries = [];
    const fakePg = {
      isConnected: true,
      query: async (sql, params) => {
        capturedQueries.push({ sql, params });
        return { rows: [], rowCount: 1 };
      },
    };
    db.setPostgresAdapter(fakePg);
    try {
      db.insert('expenses', {
        id: `exp_pg_${crypto.randomUUID()}`,
        tripId,
        title: 'PG Conflict Test',
        amountInPaise: 50000,
        paidById: memberAId,
        clientMutationId: 'mut_pg_1',
        isDeleted: false,
      });
      const expUpsert = capturedQueries.find((q) => q.sql.includes('INSERT INTO expenses'));
      assert.ok(expUpsert, 'Expected Postgres INSERT INTO expenses');
      assert.ok(expUpsert.sql.includes('ON CONFLICT (id) DO UPDATE SET'));
      assert.ok(expUpsert.sql.includes('is_deleted = (expenses.is_deleted OR EXCLUDED.is_deleted)'));
      assert.ok(expUpsert.sql.includes('WHERE expenses.is_deleted = FALSE OR EXCLUDED.is_deleted = TRUE'));
    } finally {
      db.setPostgresAdapter(null);
    }

    const migration008 = fs.readFileSync(
      path.join(__dirname, '..', 'migrations', '008_processed_mutations.sql'),
      'utf8'
    );
    const supaMigration = fs.readFileSync(
      path.join(__dirname, '..', '..', 'supabase', 'migrations', '20261128000001_processed_mutations_and_offline_flags.sql'),
      'utf8'
    );
    assert.ok(migration008.includes('clock_timestamp()'));
    assert.ok(supaMigration.includes('clock_timestamp()'));
  });
});
