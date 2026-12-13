const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');
const authService = require('../src/services/auth_service');
const tripService = require('../src/services/trip_service');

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

describe('Join as New Member vs Claim Virtual Spot & Leave Virtual Conversion', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. User named Darpan taps Join as New Member alongside existing virtual Darpan -> separate member row, converts to VIRTUAL on Leave Trip (never vanishes)', async () => {
    const { user: host, token: hostToken } = authService.createGuest({ displayName: 'Host' });
    const { user: darpanUser, token: darpanToken } = authService.createGuest({ displayName: 'Darpan' });

    const trip = tripService.createTrip(host, {
      name: 'Virtual Collision Trip',
      initialFriendNames: ['Meet', 'Darpan', 'Karan'],
    });
    const originalVirtualDarpan = trip.members.find(
      (m) => m.displayName === 'Darpan' && m.isVirtual
    );
    assert.ok(originalVirtualDarpan, 'Trip must start with virtual Darpan');
    const initialCount = trip.members.length; // Host + Meet + Darpan + Karan = 4
    assert.equal(initialCount, 4);

    await withServer(async (baseUrl) => {
      // Join as New Member (explicit joinAsNewMember: true, no claimMemberId)
      const joinRes = await fetch(`${baseUrl}/api/trips/join`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${darpanToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          inviteCode: trip.inviteCode,
          joinAsNewMember: true,
        }),
      });
      assert.equal(joinRes.status, 200);
      const joinedTrip = (await joinRes.json()).data;
      assert.equal(joinedTrip.members.length, 5, 'Must create a brand-new member row (5 total), NOT merge into 4');

      const newRealDarpan = joinedTrip.members.find((m) => m.userId === darpanUser.id);
      assert.ok(newRealDarpan, 'New real Darpan must exist with userId');
      assert.notEqual(newRealDarpan.id, originalVirtualDarpan.id);
      assert.equal(newRealDarpan.isVirtual, false);
      assert.equal(newRealDarpan.displayName, 'Darpan');

      const stillVirtualDarpan = joinedTrip.members.find((m) => m.id === originalVirtualDarpan.id);
      assert.ok(stillVirtualDarpan, 'Original virtual Darpan must remain intact');
      assert.equal(stillVirtualDarpan.isVirtual, true);

      // New Darpan leaves the trip
      const leaveRes = await fetch(`${baseUrl}/api/trips/${trip.id}/leave`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${darpanToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({}),
      });
      assert.equal(leaveRes.status, 200);

      // Trip vanishes from Darpan's own active trips
      assert.equal(tripService.getUserTrips(darpanUser.id).length, 0);

      // Host fetches trip: BOTH Darpan virtual entries preserved, neither vanished or named Member <hex>
      const hostViewRes = await fetch(`${baseUrl}/api/trips/${trip.id}`, {
        headers: { Authorization: `Bearer ${hostToken}` },
      });
      assert.equal(hostViewRes.status, 200);
      const hostTrip = (await hostViewRes.json()).data;
      assert.equal(hostTrip.members.length, 5, 'Both Darpan virtual rows must remain after leave');

      const darpanMembers = hostTrip.members.filter((m) => m.displayName === 'Darpan');
      assert.equal(darpanMembers.length, 2);
      for (const dm of darpanMembers) {
        assert.equal(dm.isVirtual, true);
        assert.ok(!dm.userId || dm.userId.startsWith('unclaimed_'));
        assert.equal(dm.displayName, 'Darpan');
      }
      assert.equal(
        hostTrip.members.some((m) => /^Member\s+[a-f0-9]+$/i.test(m.displayName)),
        false
      );
    });
  });

  test('2. User named Darpan taps Join as Darpan (claimMemberId) -> claims existing virtual slot (no extra row) and converts back to VIRTUAL on Leave Trip', async () => {
    const { user: host, token: hostToken } = authService.createGuest({ displayName: 'Host' });
    const { user: darpanUser, token: darpanToken } = authService.createGuest({ displayName: 'Darpan' });

    const trip = tripService.createTrip(host, {
      name: 'Claim Slot Trip',
      initialFriendNames: ['Meet', 'Darpan', 'Karan'],
    });
    const virtualDarpan = trip.members.find((m) => m.displayName === 'Darpan' && m.isVirtual);
    assert.ok(virtualDarpan);

    await withServer(async (baseUrl) => {
      const joinRes = await fetch(`${baseUrl}/api/trips/join`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${darpanToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          inviteCode: trip.inviteCode,
          claimMemberId: virtualDarpan.id,
        }),
      });
      assert.equal(joinRes.status, 200);
      const joinedTrip = (await joinRes.json()).data;
      assert.equal(joinedTrip.members.length, 4, 'Claiming existing slot keeps 4 total members');

      const claimed = joinedTrip.members.find((m) => m.id === virtualDarpan.id);
      assert.equal(claimed.userId, darpanUser.id);
      assert.equal(claimed.isVirtual, false);

      const leaveRes = await fetch(`${baseUrl}/api/trips/${trip.id}/leave`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${darpanToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({}),
      });
      assert.equal(leaveRes.status, 200);

      const hostTrip = (await (await fetch(`${baseUrl}/api/trips/${trip.id}`, {
        headers: { Authorization: `Bearer ${hostToken}` },
      })).json()).data;
      assert.equal(hostTrip.members.length, 4);
      const reverted = hostTrip.members.find((m) => m.id === virtualDarpan.id);
      assert.equal(reverted.isVirtual, true);
      assert.equal(reverted.userId, null);
      assert.equal(reverted.displayName, 'Darpan');
    });
  });
});
