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

describe('Trip Deletion Lifecycle (Case A Auto-Complete, Case B Per-User/Purge) & 7-Day Notification Cleanup', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. Case A: Creator deleting active trip removes it for creator & auto-completes (isDeletedByCreator=true) for joined members', async () => {
    const { user: creator, token: creatorToken } = authService.createGuest({ displayName: 'Darpan' });
    const { user: member, token: memberToken } = authService.createGuest({ displayName: 'Nil' });

    const trip = tripService.createTrip(creator, { name: 'Goa Active' });
    const mCreator = trip.members.find((m) => m.userId === creator.id);
    const joined = tripService.joinTripByCode(member, trip.inviteCode);
    const mMember = joined.members.find((m) => m.userId === member.id);

    expenseService.createExpense(creator, trip.id, {
      title: 'Hotel',
      amountInPaise: 50000,
      paidById: mCreator.id,
      splitType: 'equal',
      splits: [
        { memberId: mCreator.id, amountInPaise: 25000 },
        { memberId: mMember.id, amountInPaise: 25000 },
      ],
    });

    await withServer(async (baseUrl) => {
      // Non-creator cannot delete active trip -> 403
      const nonCreatorRes = await fetch(`${baseUrl}/api/trips/${trip.id}`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${memberToken}` },
      });
      assert.equal(nonCreatorRes.status, 403);

      // Creator deletes active trip -> 200 auto_completed_for_members
      const creatorRes = await fetch(`${baseUrl}/api/trips/${trip.id}`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${creatorToken}` },
      });
      assert.equal(creatorRes.status, 200);
      const body = await creatorRes.json();
      assert.equal(body.data.mode, 'auto_completed_for_members');
      assert.equal(body.data.isDeletedByCreator, true);
    });

    // Creator no longer sees trip; joined member sees completed + isDeletedByCreator = true
    assert.equal(tripService.getUserTrips(creator.id).length, 0);
    const memberTrips = tripService.getUserTrips(member.id);
    assert.equal(memberTrips.length, 1);
    assert.equal(memberTrips[0].lifecycleState, 'completed');
    assert.equal(memberTrips[0].isDeletedByCreator, true);
    assert.ok(memberTrips[0].completedAt);

    // Joined member cannot add new expenses to creator-deleted archive -> 403
    assert.throws(
      () =>
        expenseService.createExpense(member, trip.id, {
          title: 'Late Expense',
          amountInPaise: 10000,
          paidById: mMember.id,
          splitType: 'equal',
          splits: [{ memberId: mMember.id, amountInPaise: 10000 }],
        }),
      (err) => err.statusCode === 403
    );
  });

  test('2. Case B: Deleting completed trip hides ONLY for that user when real members remain, and permanently purges when only virtuals remain', async () => {
    const { user: creator, token: creatorToken } = authService.createGuest({ displayName: 'Creator' });
    const { user: member, token: memberToken } = authService.createGuest({ displayName: 'Member' });

    const trip = tripService.createTrip(creator, { name: 'Completed Trip' });
    const mCreator = trip.members.find((m) => m.userId === creator.id);
    const joined = tripService.joinTripByCode(member, trip.inviteCode);
    const mMember = joined.members.find((m) => m.userId === member.id);

    // Add a virtual member too
    tripService.addMember(trip.id, creator.id, { displayName: 'Virtual Guest', isVirtual: true });

    expenseService.createExpense(creator, trip.id, {
      title: 'Ferry',
      amountInPaise: 20000,
      paidById: mCreator.id,
      splitType: 'equal',
      splits: [
        { memberId: mCreator.id, amountInPaise: 10000 },
        { memberId: mMember.id, amountInPaise: 10000 },
      ],
    });
    settlementService.recordSettlement(member, trip.id, {
      fromMemberId: mMember.id,
      toMemberId: mCreator.id,
      amountInPaise: 10000,
      status: 'marked_paid',
    });

    tripService.completeTrip(trip.id, creator.id, { forceComplete: true });

    await withServer(async (baseUrl) => {
      // First real user (member) deletes -> hidden_for_user, intact for creator
      const res1 = await fetch(`${baseUrl}/api/trips/${trip.id}`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${memberToken}` },
      });
      assert.equal(res1.status, 200);
      const b1 = await res1.json();
      assert.equal(b1.data.mode, 'hidden_for_user');
      assert.equal(tripService.getUserTrips(member.id).length, 0);
      assert.equal(tripService.getUserTrips(creator.id).length, 1);
      assert.ok(db.get('trips', trip.id));

      // Last real user (creator) deletes (only virtual member remains) -> purged completely
      const res2 = await fetch(`${baseUrl}/api/trips/${trip.id}`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${creatorToken}` },
      });
      assert.equal(res2.status, 200);
      const b2 = await res2.json();
      assert.equal(b2.data.mode, 'purged');
    });

    assert.equal(db.get('trips', trip.id), null);
    assert.equal(db.find('expenses', (e) => e.tripId === trip.id).length, 0);
    assert.equal(db.find('settlements', (s) => s.tripId === trip.id).length, 0);
    assert.equal(db.find('notifications', (n) => n.tripId === trip.id).length, 0);
  });

  test('3. Auto-purges notifications for trips completed > 7 days ago while keeping recent & active trip notifications', () => {
    const { user: creator } = authService.createGuest({ displayName: 'Creator' });
    const { user: friend } = authService.createGuest({ displayName: 'Friend' });

    const trip8Days = tripService.createTrip(creator, { name: '8 Days Old' });
    tripService.joinTripByCode(friend, trip8Days.inviteCode);
    const trip2Days = tripService.createTrip(creator, { name: '2 Days Old' });
    tripService.joinTripByCode(friend, trip2Days.inviteCode);

    const eightDaysAgo = new Date(Date.now() - 8 * 24 * 60 * 60 * 1000).toISOString();
    const twoDaysAgo = new Date(Date.now() - 2 * 24 * 60 * 60 * 1000).toISOString();

    db.update('trips', trip8Days.id, { lifecycleState: 'completed', completedAt: eightDaysAgo });
    db.update('trips', trip2Days.id, { lifecycleState: 'completed', completedAt: twoDaysAgo });

    notificationService.createNotification({
      recipientUserId: friend.id,
      tripId: trip8Days.id,
      type: 'EXPENSE_CREATED',
      title: 'Old',
      body: 'Purge',
    });
    notificationService.createNotification({
      recipientUserId: friend.id,
      tripId: trip2Days.id,
      type: 'EXPENSE_CREATED',
      title: 'Recent',
      body: 'Keep',
    });

    const notifs = notificationService.getNotificationsForUser(friend.id);
    assert.equal(notifs.some((n) => n.tripId === trip8Days.id), false);
    assert.equal(notifs.some((n) => n.tripId === trip2Days.id), true);
  });
});
