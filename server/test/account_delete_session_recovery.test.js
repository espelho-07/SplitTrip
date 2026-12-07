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

describe('Account Deletion Session Recovery & Shared Trip Virtual Conversion', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. Expired session refreshed via /api/auth/refresh deletes account and preserves virtual member displayName in shared trip', async () => {
    const { user: host } = authService.createGuest({ displayName: 'Host' });
    const { user: leaver, token: oldToken } = authService.createGuest({ displayName: 'Darpan' });

    const trip = tripService.createTrip(host, { name: 'Shared Goa' });
    tripService.joinTripByCode(leaver, trip.inviteCode);

    await withServer(async (baseUrl) => {
      const staleDel = await fetch(`${baseUrl}/api/account`, {
        method: 'DELETE',
        headers: { Authorization: 'Bearer expired_invalid_token_xyz' },
      });
      assert.equal(staleDel.status, 401);

      const refreshRes = await fetch(`${baseUrl}/api/auth/refresh`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          recoveryKey: leaver.recoveryKey,
          kithId: leaver.kithId,
          userId: leaver.id,
        }),
      });
      assert.equal(refreshRes.status, 200);
      const refreshBody = await refreshRes.json();

      const delRes = await fetch(`${baseUrl}/api/account`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${refreshBody.data.token}` },
      });
      assert.equal(delRes.status, 200);
    });

    const updatedTrip = tripService.getTripById(trip.id, host.id);
    const virtualMember = updatedTrip.members.find((m) => m.displayName === 'Darpan');
    assert.ok(virtualMember);
    assert.equal(virtualMember.isVirtual, true);
    assert.equal(virtualMember.userId, null);
  });
});
