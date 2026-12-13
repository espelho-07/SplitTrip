const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');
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

describe('7-Member Trip Stress & Chaos E2E Suite (Goa Mega Squad)', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('Full 7-member lifecycle: Governance, 5 Split Modes, Custody Transfer, Settlements, Leave/Reclaim & Creator Delete', async () => {
    // ── SETUP: 4 Real Users + 3 Virtual Members ──
    const { user: darpan, token: darpanToken } = authService.createGuest({ displayName: 'Darpan' });
    const { user: nilUser, token: nilToken } = authService.createGuest({ displayName: 'Nil' });
    const { user: meet, token: meetToken } = authService.createGuest({ displayName: 'Meet' });
    const { user: rushi, token: rushiToken } = authService.createGuest({ displayName: 'Rushi' });

    const trip = tripService.createTrip(darpan, {
      name: 'Goa Mega Squad',
      inviteCode: 'GOA777',
    });
    const mDarpan = trip.members.find((m) => m.userId === darpan.id);

    const joinedNil = tripService.joinTripByCode(nilUser, 'GOA777');
    const mNil = joinedNil.members.find((m) => m.userId === nilUser.id);

    const joinedMeet = tripService.joinTripByCode(meet, 'GOA777');
    const mMeet = joinedMeet.members.find((m) => m.userId === meet.id);

    const joinedRushi = tripService.joinTripByCode(rushi, 'GOA777');
    const mRushi = joinedRushi.members.find((m) => m.userId === rushi.id);

    const afterYash = tripService.addMember(trip.id, darpan.id, { displayName: 'Yash', isVirtual: true });
    const mYash = afterYash.members.find((m) => m.displayName === 'Yash');

    const afterKaran = tripService.addMember(trip.id, darpan.id, { displayName: 'Karan', isVirtual: true });
    const mKaran = afterKaran.members.find((m) => m.displayName === 'Karan');

    const afterBharat = tripService.addMember(trip.id, darpan.id, { displayName: 'Bharat', isVirtual: true });
    const mBharat = afterBharat.members.find((m) => m.displayName === 'Bharat');

    assert.equal(afterBharat.members.length, 7);

    // Governance: non-creators blocked from adding virtual members (403) & active-trip rename locked (409)
    await withServer(async (baseUrl) => {
      for (const tok of [nilToken, meetToken, rushiToken]) {
        const res = await fetch(`${baseUrl}/api/trips/${trip.id}/members`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tok}` },
          body: JSON.stringify({ displayName: 'Intruder', isVirtual: true }),
        });
        assert.equal(res.status, 403);
      }

      const renameRes = await fetch(`${baseUrl}/api/users/me`, {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${nilToken}` },
        body: JSON.stringify({ displayName: 'NilRenamed' }),
      });
      assert.equal(renameRes.status, 409);
    });

    // ── PHASE 1: All 5 Split Modes + Multi-Payer + Advance Custody Transfer ──
    // 1. Equal Split: Darpan pays ₹7,000 (700,000 paise) across all 7
    const all7 = [mDarpan, mNil, mMeet, mRushi, mYash, mKaran, mBharat];
    expenseService.createExpense(darpan, trip.id, {
      clientMutationId: 'mut_chaos_1',
      title: 'AirBnB',
      amountInPaise: 700000,
      paidById: mDarpan.id,
      splitType: 'equal',
      splits: all7.map((m) => ({ memberId: m.id, amountInPaise: 100000 })),
    });

    // 2. Exact Split: Nil pays ₹2,450 (245,000 paise)
    expenseService.createExpense(nilUser, trip.id, {
      clientMutationId: 'mut_chaos_2',
      title: 'Scooty Rental',
      amountInPaise: 245000,
      paidById: mNil.id,
      splitType: 'exact',
      splits: [
        { memberId: mDarpan.id, amountInPaise: 65000 },
        { memberId: mNil.id, amountInPaise: 60000 },
        { memberId: mYash.id, amountInPaise: 60000 },
        { memberId: mKaran.id, amountInPaise: 60000 },
      ],
    });

    // 3. Percent Split (33%, 33%, 34%): Meet pays ₹3,333 (333,300 paise)
    expenseService.createExpense(meet, trip.id, {
      clientMutationId: 'mut_chaos_3',
      title: 'Beach Shack',
      amountInPaise: 333300,
      paidById: mMeet.id,
      splitType: 'percentage',
      splits: [
        { memberId: mDarpan.id, amountInPaise: 109989 },
        { memberId: mNil.id, amountInPaise: 109989 },
        { memberId: mMeet.id, amountInPaise: 113322 },
      ],
    });

    // 4. Shares + Multi-Payer: Rushi (₹1,500) + Darpan (₹1,500) co-pay ₹3,000 (300,000 paise)
    expenseService.createExpense(rushi, trip.id, {
      clientMutationId: 'mut_chaos_4',
      title: 'Boat Charter',
      amountInPaise: 300000,
      paidById: mRushi.id,
      paidByMap: { [mRushi.id]: 150000, [mDarpan.id]: 150000 },
      splitType: 'shares',
      splits: [
        { memberId: mDarpan.id, amountInPaise: 100000 },
        { memberId: mNil.id, amountInPaise: 50000 },
        { memberId: mBharat.id, amountInPaise: 150000 },
      ],
    });

    // 5. Advance Payment (₹10,000 total, ₹3,500 paid) + Custody Transfer Darpan -> Nil + Final ₹6,500
    const { expense: stayExp } = expenseService.createExpense(darpan, trip.id, {
      clientMutationId: 'mut_chaos_5',
      title: 'Villa Security & Stay',
      amountInPaise: 1000000,
      paidById: mDarpan.id,
      splitType: 'equal',
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000,
      splits: [
        { memberId: mDarpan.id, amountInPaise: 142860 },
        { memberId: mNil.id, amountInPaise: 142857 },
        { memberId: mMeet.id, amountInPaise: 142857 },
        { memberId: mRushi.id, amountInPaise: 142857 },
        { memberId: mYash.id, amountInPaise: 142857 },
        { memberId: mKaran.id, amountInPaise: 142856 },
        { memberId: mBharat.id, amountInPaise: 142856 },
      ],
    });

    // Non-custodian Nil cannot pay remaining before transfer
    assert.throws(
      () =>
        expenseService.recordPartialPayment(nilUser, trip.id, stayExp.id, {
          amountInPaise: 650000,
          paidById: mNil.id,
        }),
      (err) => err.statusCode === 403
    );

    // Darpan transfers custody -> Nil
    expenseService.transferRemainingCustody(darpan, trip.id, stayExp.id, {
      newCustodianMemberId: mNil.id,
    });

    // Nil pays remaining ₹6,500 -> Paid in full
    const paidRes = expenseService.recordPartialPayment(nilUser, trip.id, stayExp.id, {
      amountInPaise: 650000,
      paidById: mNil.id,
    });
    assert.equal(paidRes.expense.paidAmountInPaise, 1000000);

    // Verify 0-paisa drift across all 7 member net balances
    const summary = expenseService.getBalanceSummary(trip.id, darpan.id);
    const totalNet = Object.values(summary.netBalancesInPaise).reduce((acc, v) => acc + v, 0);
    assert.equal(totalNet, 0);

    // ── PHASE 2: Settlement Proof Verification & Lock ──
    const { settlement } = settlementService.recordSettlement(meet, trip.id, {
      fromMemberId: mMeet.id,
      toMemberId: mDarpan.id,
      amountInPaise: 20000,
      status: 'marked_paid',
      proofImageUrl: 'https://example.com/upi_proof.png',
      proofNote: 'GPay ref 987654',
    });
    const confirmed = settlementService.confirmSettlement(darpan, trip.id, settlement.id);
    assert.equal(confirmed.settlement.status, 'confirmed');
    assert.equal(confirmed.settlement.isSettled, true);

    assert.throws(
      () => settlementService.disputeSettlement(darpan, trip.id, settlement.id, { reason: 'Oops' }),
      (err) => err.statusCode === 409 && err.code === 'SETTLEMENT_ALREADY_VERIFIED'
    );

    // ── PHASE 3: Offline Idempotency, Leave/Reclaim & Creator Delete ──
    const dup1 = expenseService.createExpense(nilUser, trip.id, {
      clientMutationId: 'mut_offline_dup_99',
      title: 'Snacks',
      amountInPaise: 14000,
      paidById: mNil.id,
      splitType: 'equal',
      splits: all7.map((m) => ({ memberId: m.id, amountInPaise: 2000 })),
    });
    const dup2 = expenseService.createExpense(nilUser, trip.id, {
      clientMutationId: 'mut_offline_dup_99',
      title: 'Snacks',
      amountInPaise: 14000,
      paidById: mNil.id,
      splitType: 'equal',
      splits: all7.map((m) => ({ memberId: m.id, amountInPaise: 2000 })),
    });
    assert.equal(dup1.expense.id, dup2.expense.id);

    // Rushi leaves -> converts in-place to virtual with "Rushi", receives 0 notifications after
    tripService.leaveTrip(trip.id, rushi.id);
    assert.equal(tripService.getUserTrips(rushi.id).length, 0);
    const notifBefore = notificationService.getNotificationsForUser(rushi.id).length;

    expenseService.createExpense(darpan, trip.id, {
      clientMutationId: 'mut_after_rushi_left',
      title: 'Ice Cream',
      amountInPaise: 10000,
      paidById: mDarpan.id,
      splitType: 'equal',
      splits: [{ memberId: mDarpan.id, amountInPaise: 10000 }],
    });
    assert.equal(notificationService.getNotificationsForUser(rushi.id).length, notifBefore);

    // Rushi re-scans invite code -> "Rushi" appears in unclaimedMembers & re-claims
    const preview = tripService.getTripPreviewByCode('GOA777');
    const rushiSpot = preview.unclaimedMembers.find((m) => m.displayName === 'Rushi');
    assert.ok(rushiSpot);
    assert.equal(rushiSpot.isVirtual, true);
    tripService.joinTripByCode(rushi, 'GOA777', { claimMemberId: rushiSpot.id });
    assert.equal(tripService.getUserTrips(rushi.id).length, 1);

    // Creator cannot leave (403)
    assert.throws(
      () => tripService.leaveTrip(trip.id, darpan.id),
      (err) => err.statusCode === 403 && err.code === 'CREATOR_CANNOT_LEAVE'
    );

    // Non-creator Nil cannot delete active trip (403); Creator Darpan deletes -> auto-completed for Nil/Meet/Rushi
    assert.throws(
      () => tripService.deleteTrip(trip.id, nilUser.id),
      (err) => err.statusCode === 403
    );

    const delRes = tripService.deleteTrip(trip.id, darpan.id);
    assert.equal(delRes.mode, 'auto_completed_for_members');
    assert.equal(tripService.getUserTrips(darpan.id).length, 0);
    for (const u of [nilUser, meet, rushi]) {
      const uTrips = tripService.getUserTrips(u.id);
      assert.equal(uTrips.length, 1);
      assert.equal(uTrips[0].lifecycleState, 'completed');
      assert.equal(uTrips[0].isDeletedByCreator, true);
    }

    // Backdate completedAt by 8 days -> notifications purge cleanly
    db.update('trips', trip.id, {
      completedAt: new Date(Date.now() - 8 * 24 * 60 * 60 * 1000).toISOString(),
    });
    const afterPurge = notificationService.getNotificationsForUser(nilUser.id);
    assert.equal(afterPurge.some((n) => n.tripId === trip.id), false);
  });
});
