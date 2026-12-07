const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

describe('Virtual Member Display Name Preservation on Account Deletion & Leave Trip', () => {
  let server;
  let baseUrl;

  before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address();
    baseUrl = `http://127.0.0.1:${addr.port}`;
  });

  after(async () => {
    if (server) {
      server.closeAllConnections?.();
      await new Promise((resolve) => server.close(resolve));
    }
  });

  async function api(method, path, token, body) {
    const res = await fetch(`${baseUrl}${path}`, {
      method,
      headers: {
        'Content-Type': 'application/json',
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    let parsed = null;
    try {
      parsed = await res.json();
    } catch {
      parsed = null;
    }
    return { status: res.status, body: parsed };
  }

  test('DELETE /api/account preserves real displayName ("Darpan") and converts to VIRTUAL', async () => {
    const neel = (await api('POST', '/api/auth/guest', null, { displayName: 'Neel' })).body.data;
    const darpan = (await api('POST', '/api/auth/guest', null, { displayName: 'Darpan' })).body.data;

    const trip = (
      await api('POST', '/api/trips', neel.token, {
        name: 'Goa Shared Trip',
        currencyCode: 'INR',
      })
    ).body.data;

    const joinRes = await api('POST', '/api/trips/join', darpan.token, {
      inviteCode: trip.inviteCode,
    });
    assert.equal(joinRes.status, 200);

    // Darpan deletes his account
    const delRes = await api('DELETE', '/api/account', darpan.token);
    assert.equal(delRes.status, 200);

    // Neel fetches the trip -> Darpan's member row is virtual with displayName === 'Darpan'
    const tripAfter = (await api('GET', `/api/trips/${trip.id}`, neel.token)).body.data;
    const darpanMember = tripAfter.members.find((m) => m.displayName === 'Darpan');
    assert.ok(darpanMember, 'Expected member with preserved displayName "Darpan"');
    assert.equal(darpanMember.isVirtual, true);
    assert.equal(darpanMember.userId, null);
    assert.equal(darpanMember.displayName.includes('(fast)'), false);
  });

  test('POST /api/trips/:tripId/leave preserves real displayName ("Neel") and converts to VIRTUAL', async () => {
    const darpan = (await api('POST', '/api/auth/guest', null, { displayName: 'Darpan' })).body.data;
    const neel = (await api('POST', '/api/auth/guest', null, { displayName: 'Neel' })).body.data;

    const trip = (
      await api('POST', '/api/trips', darpan.token, {
        name: 'Manali Trip',
        currencyCode: 'INR',
      })
    ).body.data;

    await api('POST', '/api/trips/join', neel.token, {
      inviteCode: trip.inviteCode,
    });

    const leaveRes = await api('POST', `/api/trips/${trip.id}/leave`, neel.token, {
      clientMutationId: 'mut_leave_neel_name_check',
    });
    assert.equal(leaveRes.status, 200);

    const tripAfter = (await api('GET', `/api/trips/${trip.id}`, darpan.token)).body.data;
    const neelMember = tripAfter.members.find((m) => m.displayName === 'Neel');
    assert.ok(neelMember, 'Expected member with preserved displayName "Neel"');
    assert.equal(neelMember.isVirtual, true);
    assert.equal(neelMember.userId, null);
    assert.equal(neelMember.displayName.includes('(fast)'), false);
  });
});
