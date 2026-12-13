const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');
const authService = require('../src/services/auth_service');
const tripService = require('../src/services/trip_service');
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

describe('Deleted Trips Bin & Reopen Flow', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. Creator soft-deletes active trip -> moves to Deleted Trips bin -> 1-tap Reopen restores active state for everyone', async () => {
    const { user: creator, token: creatorToken } = authService.createGuest({ displayName: 'Darpan' });
    const { user: member, token: memberToken } = authService.createGuest({ displayName: 'Nil' });

    const trip = tripService.createTrip(creator, { name: 'Goa Bin Test' });
    tripService.joinTripByCode(member, trip.inviteCode);

    await withServer(async (baseUrl) => {
      // Soft delete by creator
      const delRes = await fetch(`${baseUrl}/api/trips/${trip.id}`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${creatorToken}` },
      });
      assert.equal(delRes.status, 200);
      const delBody = await delRes.json();
      assert.equal(delBody.data.isDeletedByCreator, true);
      assert.ok(delBody.data.deletedAt);

      // Creator's main list is clean; Deleted Trips bin contains the trip
      assert.equal(tripService.getUserTrips(creator.id).length, 0);
      const binRes = await fetch(`${baseUrl}/api/trips/deleted`, {
        headers: { Authorization: `Bearer ${creatorToken}` },
      });
      assert.equal(binRes.status, 200);
      const binBody = await binRes.json();
      assert.equal(binBody.data.length, 1);
      assert.equal(binBody.data[0].id, trip.id);
      assert.equal(binBody.data[0].isDeletedByCreator, true);

      // Non-creator cannot reopen or permanently delete -> 403
      const memberReopen = await fetch(`${baseUrl}/api/trips/${trip.id}/reopen`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${memberToken}` },
      });
      assert.equal(memberReopen.status, 403);

      const memberPurge = await fetch(`${baseUrl}/api/trips/${trip.id}?permanent=true`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${memberToken}` },
      });
      assert.equal(memberPurge.status, 403);

      // Creator reopens in 1 tap
      const reopenRes = await fetch(`${baseUrl}/api/trips/${trip.id}/reopen`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${creatorToken}` },
      });
      assert.equal(reopenRes.status, 200);
      const reopened = (await reopenRes.json()).data;
      assert.equal(reopened.lifecycleState, 'active');
      assert.equal(reopened.isDeletedByCreator, false);
      assert.equal(reopened.deletedAt, null);

      // Bin is empty and BOTH creator and member see active trip
      const binAfter = await (await fetch(`${baseUrl}/api/trips/deleted`, {
        headers: { Authorization: `Bearer ${creatorToken}` },
      })).json();
      assert.equal(binAfter.data.length, 0);
      assert.equal(tripService.getUserTrips(creator.id).length, 1);
      assert.equal(tripService.getUserTrips(member.id).length, 1);
      assert.equal(tripService.getUserTrips(member.id)[0].lifecycleState, 'active');
      assert.equal(tripService.getUserTrips(member.id)[0].isDeletedByCreator, false);
    });
  });

  test('2. Member requests owner to reopen -> creator receives TRIP_REOPEN_REQUESTED notification -> approves & notifies member', async () => {
    const { user: creator, token: creatorToken } = authService.createGuest({ displayName: 'Darpan' });
    const { user: member, token: memberToken } = authService.createGuest({ displayName: 'Nil' });

    const trip = tripService.createTrip(creator, { name: 'Manali Squad' });
    tripService.joinTripByCode(member, trip.inviteCode);
    tripService.deleteTrip(trip.id, creator.id);

    await withServer(async (baseUrl) => {
      // First request -> 201
      const req1 = await fetch(`${baseUrl}/api/trips/${trip.id}/reopen-request`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${memberToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({}),
      });
      assert.equal(req1.status, 201);
      const r1Data = (await req1.json()).data;

      // Duplicate spam tap -> 200 idempotent replay (alreadyPending: true)
      const req2 = await fetch(`${baseUrl}/api/trips/${trip.id}/reopen-request`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${memberToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({}),
      });
      assert.equal(req2.status, 200);
      assert.equal((await req2.json()).data.alreadyPending, true);

      // Creator received notification with exact requested wording
      const ownerNotifs = notificationService.getNotificationsForUser(creator.id);
      const reopenNotif = ownerNotifs.find((n) => n.type === 'TRIP_REOPEN_REQUESTED');
      assert.ok(reopenNotif, 'Creator must receive TRIP_REOPEN_REQUESTED notification');
      assert.equal(reopenNotif.body, "Nil requested to reopen 'Manali Squad'");

      // Creator taps Reopen Trip from notification
      const approveRes = await fetch(`${baseUrl}/api/trips/${trip.id}/reopen`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${creatorToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ requestId: r1Data.id }),
      });
      assert.equal(approveRes.status, 200);
      const approvedTrip = (await approveRes.json()).data;
      assert.equal(approvedTrip.lifecycleState, 'active');
      assert.equal(approvedTrip.isDeletedByCreator, false);

      // Member notified that trip was reopened
      const memberNotifs = notificationService.getNotificationsForUser(member.id);
      assert.ok(memberNotifs.some((n) => n.type === 'TRIP_REOPENED'));

      // Creator can permanently delete ("Delete Forever")
      const purgeRes = await fetch(`${baseUrl}/api/trips/${trip.id}?permanent=true`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${creatorToken}` },
      });
      assert.equal(purgeRes.status, 200);
      assert.equal((await purgeRes.json()).data.mode, 'purged');
      assert.equal(db.get('trips', trip.id), null);
    });
  });
});
