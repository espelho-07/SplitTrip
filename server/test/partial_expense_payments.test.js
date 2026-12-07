const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert');
const http = require('http');
const fs = require('fs');
const path = require('path');
const WebSocket = require('ws');
const app = require('../src/app');
const { db } = require('../src/db/database');
const { realtimeHub } = require('../src/realtime/websocket_hub');

describe('Partial & Advance Expense Payment API & Settlement Conservation Suite', () => {
  let server;
  const PORT = 10049;
  const BASE_URL = `http://127.0.0.1:${PORT}`;
  const WS_URL = `ws://127.0.0.1:${PORT}/ws`;

  before(async () => {
    server = http.createServer(app);
    realtimeHub.attach(server);
    await new Promise((resolve) => server.listen(PORT, '0.0.0.0', resolve));
  });

  after(async () => {
    realtimeHub.close();
    if (server) {
      server.closeAllConnections?.();
      await new Promise((resolve) => server.close(resolve));
    }
  });

  beforeEach(() => {
    db.clearAll();
  });

  async function createGuest(displayName) {
    const res = await fetch(`${BASE_URL}/api/auth/guest`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ displayName }),
    });
    assert.strictEqual(res.status, 201);
    const body = await res.json();
    return body.data;
  }

  it('SQL & Migration schema defines integer paise partial columns and expense_partial_payments table', () => {
    const migration007 = fs.readFileSync(
      path.join(__dirname, '..', 'migrations', '007_expense_partial_payments.sql'),
      'utf8'
    );
    const migration001 = fs.readFileSync(
      path.join(__dirname, '..', 'migrations', '001_initial_schema.sql'),
      'utf8'
    );
    const supaMigration = fs.readFileSync(
      path.join(__dirname, '..', '..', 'supabase', 'migrations', '20261127000002_expense_partial_payments.sql'),
      'utf8'
    );

    for (const sql of [migration007, migration001, supaMigration]) {
      assert.ok(sql.includes('is_partial_payment_enabled BOOLEAN'));
      assert.ok(sql.includes('paid_amount_in_paise BIGINT'));
      assert.ok(sql.includes('remaining_amount_in_paise BIGINT'));
      assert.ok(sql.includes('payment_status VARCHAR(24)'));
      assert.ok(sql.includes('CREATE TABLE IF NOT EXISTS expense_partial_payments'));
    }
    assert.ok(supaMigration.includes('ENABLE ROW LEVEL SECURITY'));
  });

  it('Goa Hotel ₹10,000 advance + installments lifecycle updates ledger, balances, and rejects overpayment', async () => {
    const alice = await createGuest('Alice');
    const bob = await createGuest('Bob');

    const createTripRes = await fetch(`${BASE_URL}/api/trips`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${alice.token}`,
      },
      body: JSON.stringify({ name: 'Goa Trip', currencyCode: 'INR' }),
    });
    assert.strictEqual(createTripRes.status, 201);
    const trip = (await createTripRes.json()).data;

    const joinRes = await fetch(`${BASE_URL}/api/trips/join`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${bob.token}`,
      },
      body: JSON.stringify({ inviteCode: trip.inviteCode }),
    });
    assert.strictEqual(joinRes.status, 200);
    const joinedTrip = (await joinRes.json()).data;

    const aliceMember = joinedTrip.members.find((m) => m.userId === alice.user.id);
    const bobMember = joinedTrip.members.find((m) => m.userId === bob.user.id);
    assert.ok(aliceMember && bobMember);

    // 1. Create Goa hotel ₹10,000 (1,000,000p) with ₹3,500 (350,000p) advance by Alice
    const createExpRes = await fetch(`${BASE_URL}/api/trips/${trip.id}/expenses`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${alice.token}`,
      },
      body: JSON.stringify({
        title: 'Goa Beach Hotel',
        amountInPaise: 1000000,
        category: 'stay',
        paidById: aliceMember.id,
        splitType: 'equal',
        splits: [
          { memberId: aliceMember.id, amountInPaise: 500000 },
          { memberId: bobMember.id, amountInPaise: 500000 },
        ],
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 350000,
      }),
    });
    assert.strictEqual(createExpRes.status, 201);
    const expPayload = (await createExpRes.json()).data;
    assert.strictEqual(expPayload.expense.amountInPaise, 1000000);
    assert.strictEqual(expPayload.expense.paidAmountInPaise, 350000);
    assert.strictEqual(expPayload.expense.remainingAmountInPaise, 650000);
    assert.strictEqual(expPayload.expense.paymentStatus, 'partially_paid');
    assert.strictEqual(expPayload.expense.partialPayments.length, 1);

    // Balance summary only credits Alice ₹3,500 (NOT ₹10,000), Bob owes ₹1,750
    let summary = expPayload.balanceSummary;
    assert.strictEqual(summary.totalTripSpendingInPaise, 1000000);
    assert.strictEqual(summary.totalPaidInPaise, 350000);
    assert.strictEqual(summary.totalRemainingLiabilityInPaise, 650000);
    assert.strictEqual(summary.totalPaidByMemberInPaise[aliceMember.id], 350000);
    assert.strictEqual(summary.netBalancesInPaise[aliceMember.id], 175000);
    assert.strictEqual(summary.netBalancesInPaise[bobMember.id], -175000);

    // 2. Alice transfers remaining custody to Bob, then reject overpayment (> 650,000p remaining)
    await fetch(
      `${BASE_URL}/api/trips/${trip.id}/expenses/${expPayload.expense.id}/transfer-custody`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${alice.token}`,
        },
        body: JSON.stringify({ newCustodianMemberId: bobMember.id }),
      }
    );

    const overpayRes = await fetch(
      `${BASE_URL}/api/trips/${trip.id}/expenses/${expPayload.expense.id}/partial-payments`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${bob.token}`,
        },
        body: JSON.stringify({
          paidByMemberId: bobMember.id,
          amountInPaise: 650001,
        }),
      }
    );
    assert.strictEqual(overpayRes.status, 400);

    // 3. Bob records installment 2 of ₹4,000 (400,000p) -> remaining ₹2,500
    const inst2Res = await fetch(
      `${BASE_URL}/api/trips/${trip.id}/expenses/${expPayload.expense.id}/partial-payments`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${bob.token}`,
        },
        body: JSON.stringify({
          id: 'epp_test_inst2',
          paidByMemberId: bobMember.id,
          amountInPaise: 400000,
          paymentMethod: 'upi',
          note: 'Check-in installment',
        }),
      }
    );
    assert.strictEqual(inst2Res.status, 201);
    const inst2Data = (await inst2Res.json()).data;
    assert.strictEqual(inst2Data.expense.paidAmountInPaise, 750000);
    assert.strictEqual(inst2Data.expense.remainingAmountInPaise, 250000);
    assert.strictEqual(inst2Data.expense.paymentStatus, 'partially_paid');
    assert.strictEqual(inst2Data.balanceSummary.netBalancesInPaise[aliceMember.id], -25000);
    assert.strictEqual(inst2Data.balanceSummary.netBalancesInPaise[bobMember.id], 25000);

    // Idempotent retry returns existing without double counting
    const retryRes = await fetch(
      `${BASE_URL}/api/trips/${trip.id}/expenses/${expPayload.expense.id}/partial-payments`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${bob.token}`,
        },
        body: JSON.stringify({
          id: 'epp_test_inst2',
          paidByMemberId: bobMember.id,
          amountInPaise: 400000,
        }),
      }
    );
    assert.strictEqual(retryRes.status, 200);
    assert.strictEqual((await retryRes.json()).data.expense.paidAmountInPaise, 750000);

    // 4. Bob transfers custody back to Alice; Alice records final ₹2,500 (250,000p) -> paid_full
    await fetch(
      `${BASE_URL}/api/trips/${trip.id}/expenses/${expPayload.expense.id}/transfer-custody`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${bob.token}`,
        },
        body: JSON.stringify({ newCustodianMemberId: aliceMember.id }),
      }
    );

    const inst3Res = await fetch(
      `${BASE_URL}/api/trips/${trip.id}/expenses/${expPayload.expense.id}/partial-payments`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${alice.token}`,
        },
        body: JSON.stringify({
          paidByMemberId: aliceMember.id,
          amountInPaise: 250000,
          paymentMethod: 'card',
          note: 'Final settlement',
        }),
      }
    );
    assert.strictEqual(inst3Res.status, 201);
    const inst3Data = (await inst3Res.json()).data;
    assert.strictEqual(inst3Data.expense.paidAmountInPaise, 1000000);
    assert.strictEqual(inst3Data.expense.remainingAmountInPaise, 0);
    assert.strictEqual(inst3Data.expense.paymentStatus, 'paid_full');
    assert.strictEqual(inst3Data.expense.partialPayments.length, 3);
    assert.strictEqual(inst3Data.balanceSummary.netBalancesInPaise[aliceMember.id], 100000);
    assert.strictEqual(inst3Data.balanceSummary.netBalancesInPaise[bobMember.id], -100000);

    // GET partial payments returns full 3-entry audit ledger
    const ledgerRes = await fetch(
      `${BASE_URL}/api/trips/${trip.id}/expenses/${expPayload.expense.id}/partial-payments`,
      {
        headers: { Authorization: `Bearer ${alice.token}` },
      }
    );
    assert.strictEqual(ledgerRes.status, 200);
    const ledgerData = (await ledgerRes.json()).data;
    assert.strictEqual(ledgerData.length, 3);
  });

  it('Online partial payment mutations persist to PostgreSQL mirror and broadcast over WebSocket', async () => {
    const supaPromoteSql = fs.readFileSync(
      path.join(__dirname, '..', '..', 'supabase', 'migrations', '20261127000003_promote_partial_payments_to_main.sql'),
      'utf8'
    );
    assert.ok(supaPromoteSql.includes("'main'"));
    assert.ok(supaPromoteSql.includes("'enablePartialPayments'"));
    assert.ok(supaPromoteSql.includes('true'));

    const alice = await createGuest('Alice');
    const bob = await createGuest('Bob');

    const createTripRes = await fetch(`${BASE_URL}/api/trips`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${alice.token}`,
      },
      body: JSON.stringify({ name: 'Main Online Partial Trip', currencyCode: 'INR' }),
    });
    assert.strictEqual(createTripRes.status, 201);
    const trip = (await createTripRes.json()).data;

    const joinRes = await fetch(`${BASE_URL}/api/trips/join`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${bob.token}`,
      },
      body: JSON.stringify({ inviteCode: trip.inviteCode }),
    });
    assert.strictEqual(joinRes.status, 200);
    const joinedTrip = (await joinRes.json()).data;

    const aliceMember = joinedTrip.members.find((m) => m.userId === alice.user.id);
    const bobMember = joinedTrip.members.find((m) => m.userId === bob.user.id);

    const ws = new WebSocket(`${WS_URL}?token=${bob.token}`);
    const wsEvents = [];

    await new Promise((resolve, reject) => {
      const t = setTimeout(() => reject(new Error('WS subscribe timeout')), 4000);
      ws.on('message', (raw) => {
        const msg = JSON.parse(raw.toString());
        if (msg.type === 'subscribed' && msg.tripId === trip.id) {
          clearTimeout(t);
          resolve();
        } else if (msg.type === 'expense_added' || msg.type === 'expense_updated') {
          wsEvents.push(msg);
        }
      });
      ws.on('open', () => {
        ws.send(JSON.stringify({ action: 'subscribe', tripId: trip.id }));
      });
      ws.on('error', reject);
    });

    const pgQueries = [];
    db.setPostgresAdapter({
      isConnected: true,
      query: async (sql, params) => {
        pgQueries.push({ sql, params });
        return { rows: [], rowCount: 1 };
      },
    });

    try {
      const createExpRes = await fetch(`${BASE_URL}/api/trips/${trip.id}/expenses`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${alice.token}`,
        },
        body: JSON.stringify({
          title: 'Main Hotel Booking',
          amountInPaise: 1000000,
          category: 'stay',
          paidById: aliceMember.id,
          splitType: 'equal',
          splits: [
            { memberId: aliceMember.id, amountInPaise: 500000 },
            { memberId: bobMember.id, amountInPaise: 500000 },
          ],
          isPartialPaymentEnabled: true,
          paidAmountInPaise: 350000,
        }),
      });
      assert.strictEqual(createExpRes.status, 201);
      const createdExp = (await createExpRes.json()).data.expense;

      await fetch(
        `${BASE_URL}/api/trips/${trip.id}/expenses/${createdExp.id}/transfer-custody`,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${alice.token}`,
          },
          body: JSON.stringify({ newCustodianMemberId: bobMember.id }),
        }
      );

      const installmentRes = await fetch(
        `${BASE_URL}/api/trips/${trip.id}/expenses/${createdExp.id}/partial-payments`,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${bob.token}`,
          },
          body: JSON.stringify({
            paidByMemberId: bobMember.id,
            amountInPaise: 400000,
            paymentMethod: 'upi',
            note: 'Second installment',
          }),
        }
      );
      assert.strictEqual(installmentRes.status, 201);

      // Wait briefly for both WebSocket broadcasts to arrive
      await new Promise((resolve, reject) => {
        const start = Date.now();
        const check = () => {
          const added = wsEvents.some((e) => e.type === 'expense_added');
          const updated = wsEvents.some((e) => e.type === 'expense_updated' && e.data.partialPayment);
          if (added && updated) return resolve();
          if (Date.now() - start > 3000) {
            return reject(new Error(`Expected WS expense_added + expense_updated, got ${wsEvents.map((e) => e.type).join(',')}`));
          }
          setTimeout(check, 25);
        };
        check();
      });

      const addedEvt = wsEvents.find((e) => e.type === 'expense_added');
      assert.strictEqual(addedEvt.data.expense.paidAmountInPaise, 350000);
      assert.strictEqual(addedEvt.data.expense.remainingAmountInPaise, 650000);

      const updatedEvt = wsEvents.find((e) => e.type === 'expense_updated' && e.data.partialPayment);
      assert.strictEqual(updatedEvt.data.expense.paidAmountInPaise, 750000);
      assert.strictEqual(updatedEvt.data.expense.remainingAmountInPaise, 250000);
      assert.strictEqual(updatedEvt.data.expense.paymentStatus, 'partially_paid');
      assert.strictEqual(updatedEvt.data.partialPayment.amountInPaise, 400000);
      assert.strictEqual(updatedEvt.data.balanceSummary.totalPaidInPaise, 750000);

      // Verify PostgreSQL mirror received INSERT INTO expenses AND INSERT INTO expense_partial_payments
      const expenseMirrorWrites = pgQueries.filter((q) => q.sql.includes('INSERT INTO expenses'));
      const partialMirrorWrites = pgQueries.filter((q) => q.sql.includes('INSERT INTO expense_partial_payments'));
      assert.ok(expenseMirrorWrites.length >= 2, 'Expected expenses PostgreSQL mirror inserts/updates');
      assert.ok(partialMirrorWrites.length >= 2, 'Expected expense_partial_payments PostgreSQL mirror inserts');
    } finally {
      db.setPostgresAdapter(null);
      if (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING) {
        ws.close();
      }
    }
  });
});
