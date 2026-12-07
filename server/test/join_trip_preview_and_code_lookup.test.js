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

describe('Join Trip Preview & Code Lookup Normalization', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. Lowercase/spaced active code " xk6png " resolves preview with unclaimed virtual members (Join as Nil)', async () => {
    const { user: host, token: hostToken } = authService.createGuest({ displayName: 'Darpan' });
    const { user: nilUser, token: nilToken } = authService.createGuest({ displayName: 'Nil' });

    const trip = tripService.createTrip(host, {
      name: 'Goa Beach',
      inviteCode: 'XK6PNG',
    });
    tripService.joinTripByCode(nilUser, 'XK6PNG');
    tripService.leaveTrip(trip.id, nilUser.id);

    await withServer(async (baseUrl) => {
      const encoded = encodeURIComponent(' xk6png ');
      const res = await fetch(`${baseUrl}/api/trips/code/${encoded}`, {
        headers: { Authorization: `Bearer ${hostToken}` },
      });
      assert.equal(res.status, 200);
      const body = await res.json();
      assert.equal(body.data.inviteCode, 'XK6PNG');
      assert.ok(body.data.unclaimedMembers.some((m) => m.displayName === 'Nil' && m.isVirtual === true));

      const joinRes = await fetch(`${baseUrl}/api/trips/join`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${nilToken}`,
        },
        body: JSON.stringify({
          code: ' xk6png ',
          claimMemberId: body.data.unclaimedMembers.find((m) => m.displayName === 'Nil').id,
        }),
      });
      assert.equal(joinRes.status, 200);
    });
  });

  test('2. Completed trip returns 410 "This trip has already been completed" instead of generic "code expired"', async () => {
    const { user: host, token: hostToken } = authService.createGuest({ displayName: 'Darpan' });
    const trip = tripService.createTrip(host, {
      name: 'Completed Trip',
      inviteCode: 'CMP999',
    });
    tripService.completeTrip(trip.id, host.id, { forceComplete: true });

    await withServer(async (baseUrl) => {
      const res = await fetch(`${baseUrl}/api/trips/code/cmp999`, {
        headers: { Authorization: `Bearer ${hostToken}` },
      });
      assert.equal(res.status, 410);
      const body = await res.json();
      assert.equal(body.error.message, 'This trip has already been completed');
    });
  });
});
