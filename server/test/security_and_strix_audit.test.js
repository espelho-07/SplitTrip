const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { spawnSync } = require('node:child_process');
const path = require('node:path');
const app = require('../src/app');
const { db } = require('../src/db/database');
const authService = require('../src/services/auth_service');
const tripService = require('../src/services/trip_service');
const expenseService = require('../src/services/expense_service');
const settlementService = require('../src/services/settlement_service');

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

describe('Strix Adversarial Penetration & Security Audit Suite', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. IDOR: Non-creator blocked from adding virtual member (403)', async () => {
    const { user: creator } = authService.createGuest({ displayName: 'Creator' });
    const { user: memberUser, token: memberToken } = authService.createGuest({ displayName: 'Member' });

    const trip = tripService.createTrip(creator, { name: 'Security Trip' });
    tripService.joinTripByCode(memberUser, trip.inviteCode);

    await withServer(async (baseUrl) => {
      const res = await fetch(`${baseUrl}/api/trips/${trip.id}/members`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${memberToken}`,
        },
        body: JSON.stringify({ displayName: 'Phantom', isVirtual: true }),
      });
      assert.equal(res.status, 403);
    });
  });

  test('2. IDOR: Non-custodian blocked from hijacking remaining custody, and former custodian loses custody after transfer (403)', async () => {
    const { user: userA, token: tokenA } = authService.createGuest({ displayName: 'Darpan' });
    const { user: userB } = authService.createGuest({ displayName: 'Nil' });
    const { user: userC, token: tokenC } = authService.createGuest({ displayName: 'Attacker' });

    const trip = tripService.createTrip(userA, { name: 'Custody Audit' });
    const memberA = trip.members.find((m) => m.userId === userA.id);
    const joinedB = tripService.joinTripByCode(userB, trip.inviteCode);
    const memberB = joinedB.members.find((m) => m.userId === userB.id);
    const joinedC = tripService.joinTripByCode(userC, trip.inviteCode);
    const memberC = joinedC.members.find((m) => m.userId === userC.id);

    const { expense } = expenseService.createExpense(userA, trip.id, {
      title: 'Hotel Advance',
      amountInPaise: 1000000,
      paidById: memberA.id,
      splitType: 'equal',
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000,
      splits: [
        { memberId: memberA.id, amountInPaise: 333334 },
        { memberId: memberB.id, amountInPaise: 333333 },
        { memberId: memberC.id, amountInPaise: 333333 },
      ],
    });

    await withServer(async (baseUrl) => {
      // Attacker (non-custodian) tries to hijack custody
      const hijackRes = await fetch(`${baseUrl}/api/trips/${trip.id}/expenses/${expense.id}/custody`, {
        method: 'PATCH',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${tokenC}`,
        },
        body: JSON.stringify({ newCustodianMemberId: memberC.id }),
      });
      assert.equal(hijackRes.status, 403);

      // Legitimate transfer A -> B succeeds
      const transferRes = await fetch(`${baseUrl}/api/trips/${trip.id}/expenses/${expense.id}/custody`, {
        method: 'PATCH',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${tokenA}`,
        },
        body: JSON.stringify({ newCustodianMemberId: memberB.id }),
      });
      assert.equal(transferRes.status, 200);

      // Former custodian A can no longer transfer away from B
      const staleRes = await fetch(`${baseUrl}/api/trips/${trip.id}/expenses/${expense.id}/custody`, {
        method: 'PATCH',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${tokenA}`,
        },
        body: JSON.stringify({ newCustodianMemberId: memberA.id }),
      });
      assert.equal(staleRes.status, 403);
    });
  });

  test('3. Settlement Re-Vote Lock: Confirmed and Disputed settlements reject re-voting with 409 SETTLEMENT_ALREADY_VERIFIED', () => {
    const { user: receiver } = authService.createGuest({ displayName: 'Receiver' });
    const { user: payer } = authService.createGuest({ displayName: 'Payer' });

    const trip = tripService.createTrip(receiver, { name: 'Lock Audit' });
    const mRec = trip.members.find((m) => m.userId === receiver.id);
    const joined = tripService.joinTripByCode(payer, trip.inviteCode);
    const mPay = joined.members.find((m) => m.userId === payer.id);

    expenseService.createExpense(receiver, trip.id, {
      title: 'Cab',
      amountInPaise: 40000,
      paidById: mRec.id,
      splitType: 'equal',
      splits: [
        { memberId: mRec.id, amountInPaise: 20000 },
        { memberId: mPay.id, amountInPaise: 20000 },
      ],
    });

    const { settlement: s1 } = settlementService.recordSettlement(payer, trip.id, {
      fromMemberId: mPay.id,
      toMemberId: mRec.id,
      amountInPaise: 10000,
      status: 'marked_paid',
    });

    settlementService.confirmSettlement(receiver, trip.id, s1.id);

    // Re-confirming or disputing an already confirmed settlement must fail with 409
    assert.throws(
      () => settlementService.confirmSettlement(receiver, trip.id, s1.id),
      (err) => err.statusCode === 409 && err.code === 'SETTLEMENT_ALREADY_VERIFIED'
    );
    assert.throws(
      () => settlementService.disputeSettlement(receiver, trip.id, s1.id, { reason: 'Changed mind' }),
      (err) => err.statusCode === 409 && err.code === 'SETTLEMENT_ALREADY_VERIFIED'
    );

    const { settlement: s2 } = settlementService.recordSettlement(payer, trip.id, {
      fromMemberId: mPay.id,
      toMemberId: mRec.id,
      amountInPaise: 10000,
      status: 'marked_paid',
    });
    settlementService.disputeSettlement(receiver, trip.id, s2.id, { reason: 'Not received' });

    // Disputing or confirming an already disputed settlement must fail with 409
    assert.throws(
      () => settlementService.disputeSettlement(receiver, trip.id, s2.id, { reason: 'Double dispute' }),
      (err) => err.statusCode === 409 && err.code === 'SETTLEMENT_ALREADY_VERIFIED'
    );
    assert.throws(
      () => settlementService.confirmSettlement(receiver, trip.id, s2.id),
      (err) => err.statusCode === 409 && err.code === 'SETTLEMENT_ALREADY_VERIFIED'
    );
  });

  test('4. Auth & Profile Lock: Unauthenticated DELETE /api/account (401), non-member leave (403), active-trip rename lock (409)', async () => {
    const { user: userA, token: tokenA } = authService.createGuest({ displayName: 'Rishi' });
    const { token: outsiderToken } = authService.createGuest({ displayName: 'Outsider' });
    const trip = tripService.createTrip(userA, { name: 'Active Lock Trip' });

    await withServer(async (baseUrl) => {
      const delRes = await fetch(`${baseUrl}/api/account`, { method: 'DELETE' });
      assert.equal(delRes.status, 401);

      const leaveRes = await fetch(`${baseUrl}/api/trips/${trip.id}/leave`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${outsiderToken}` },
      });
      assert.equal(leaveRes.status, 403);

      const renameRes = await fetch(`${baseUrl}/api/users/me`, {
        method: 'PATCH',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${tokenA}`,
        },
        body: JSON.stringify({ displayName: 'Neil' }),
      });
      assert.equal(renameRes.status, 409);
    });
  });

  test('5. Input Validation: Negative, float, NaN, and unsafe integer paise payloads rejected (400)', () => {
    const { user: userA } = authService.createGuest({ displayName: 'Alice' });
    const { user: userB } = authService.createGuest({ displayName: 'Bob' });
    const trip = tripService.createTrip(userA, { name: 'Paise Bounds' });
    const mA = trip.members.find((m) => m.userId === userA.id);
    const joined = tripService.joinTripByCode(userB, trip.inviteCode);
    const mB = joined.members.find((m) => m.userId === userB.id);

    for (const badAmount of [-100, 0, 12.5, NaN, Number.MAX_SAFE_INTEGER + 100]) {
      assert.throws(
        () =>
          expenseService.createExpense(userA, trip.id, {
            title: 'Bad Expense',
            amountInPaise: badAmount,
            paidById: mA.id,
            splitType: 'equal',
            splits: [{ memberId: mA.id, amountInPaise: badAmount }],
          }),
        (err) => err.statusCode === 400
      );

      assert.throws(
        () =>
          settlementService.recordSettlement(userB, trip.id, {
            fromMemberId: mB.id,
            toMemberId: mA.id,
            amountInPaise: badAmount,
          }),
        (err) => err.statusCode === 400
      );
    }
  });

  test('6. Replay Storm: Duplicate clientMutationId returns idempotent single record', () => {
    const { user: userA } = authService.createGuest({ displayName: 'Alice' });
    const { user: userB } = authService.createGuest({ displayName: 'Bob' });
    const trip = tripService.createTrip(userA, { name: 'Idempotency' });
    const mA = trip.members.find((m) => m.userId === userA.id);
    const joined = tripService.joinTripByCode(userB, trip.inviteCode);
    const mB = joined.members.find((m) => m.userId === userB.id);

    const exp1 = expenseService.createExpense(userA, trip.id, {
      clientMutationId: 'mut_exp_replay_001',
      title: 'Ferry',
      amountInPaise: 20000,
      paidById: mA.id,
      splitType: 'equal',
      splits: [
        { memberId: mA.id, amountInPaise: 10000 },
        { memberId: mB.id, amountInPaise: 10000 },
      ],
    });
    const exp2 = expenseService.createExpense(userA, trip.id, {
      clientMutationId: 'mut_exp_replay_001',
      title: 'Ferry',
      amountInPaise: 20000,
      paidById: mA.id,
      splitType: 'equal',
      splits: [
        { memberId: mA.id, amountInPaise: 10000 },
        { memberId: mB.id, amountInPaise: 10000 },
      ],
    });

    assert.equal(exp1.expense.id, exp2.expense.id);
    assert.equal(expenseService.getExpenses(trip.id, userA.id).length, 1);

    const set1 = settlementService.recordSettlement(userB, trip.id, {
      clientMutationId: 'mut_set_replay_001',
      fromMemberId: mB.id,
      toMemberId: mA.id,
      amountInPaise: 10000,
      status: 'marked_paid',
    });
    const set2 = settlementService.recordSettlement(userB, trip.id, {
      clientMutationId: 'mut_set_replay_001',
      fromMemberId: mB.id,
      toMemberId: mA.id,
      amountInPaise: 10000,
      status: 'marked_paid',
    });

    assert.equal(set1.settlement.id, set2.settlement.id);
    assert.equal(settlementService.getSettlementsForTrip(trip.id).length, 1);
  });

  test('7. SQLi Payloads: Stored verbatim as literal strings without injection', () => {
    const sqliTripName = "Goa'; DROP TABLE trips; --";
    const sqliMemberName = "Nil' OR '1'='1";
    const { user: creator } = authService.createGuest({ displayName: sqliMemberName });
    const trip = tripService.createTrip(creator, { name: sqliTripName });
    const fetched = tripService.getTripById(trip.id, creator.id);

    assert.equal(fetched.name, sqliTripName);
    assert.equal(fetched.members[0].displayName, sqliMemberName);
  });

  test('8. Production Env Hardening: Missing TOKEN_SECRET fails fast when NODE_ENV=production', () => {
    const serverDir = path.join(__dirname, '..');
    const result = spawnSync(process.execPath, ['-e', "require('./src/config/env')"], {
      cwd: serverDir,
      env: { ...process.env, NODE_ENV: 'production', TOKEN_SECRET: '' },
      encoding: 'utf8',
    });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /TOKEN_SECRET/);
  });
});
