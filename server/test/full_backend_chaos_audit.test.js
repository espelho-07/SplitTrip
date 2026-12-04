const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

describe('Full Backend Chaos Audit', () => {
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

  test('Legacy join, duplicate clientMutationId idempotency & DELETE /api/account virtual conversion', async () => {
    const hostRes = await api('POST', '/api/auth/guest', null, { displayName: 'Host' });
    assert.equal(hostRes.status, 201);
    const host = hostRes.body.data;
    const hostToken = host.token;
    assert.ok(host.kithId || host.user?.kithId);

    const joinerRes = await api('POST', '/api/auth/guest', null, { displayName: 'Joiner' });
    assert.equal(joinerRes.status, 201);
    const joinerToken = joinerRes.body.data.token;

    const tripRes = await api('POST', '/api/trips', hostToken, {
      name: 'Chaos Goa',
      currencyCode: 'INR',
    });
    assert.equal(tripRes.status, 201);
    const trip = tripRes.body.data;
    const code = trip.inviteCode;

    // Join with lowercase + whitespace-padded code
    const joinRes = await api('POST', '/api/trips/join', joinerToken, {
      code: `  ${code.toLowerCase()}  `,
    });
    assert.equal(joinRes.status, 200);
    const joinedTrip = joinRes.body.data;
    assert.equal(joinedTrip.id, trip.id);

    // Duplicate clientMutationId expense idempotency
    const mutId = `mut_chaos_exp_${Date.now()}`;
    const expPayload = {
      title: 'Dinner',
      amountInPaise: 50000,
      paidById: trip.members[0].id,
      splits: [
        { memberId: trip.members[0].id, amountInPaise: 25000 },
        { memberId: joinedTrip.members[1].id, amountInPaise: 25000 },
      ],
      clientMutationId: mutId,
    };
    const exp1 = await api('POST', `/api/trips/${trip.id}/expenses`, hostToken, expPayload);
    const exp2 = await api('POST', `/api/trips/${trip.id}/expenses`, hostToken, expPayload);
    assert.equal(exp1.status, 201);
    assert.equal(exp2.status, 200);
    assert.equal(exp1.body.data.id, exp2.body.data.id);

    // Host deletes account -> shared trip preserved & host converted to virtual member
    const delRes = await api('DELETE', '/api/account', hostToken);
    assert.equal(delRes.status, 200);

    const afterTripRes = await api('GET', `/api/trips/${trip.id}`, joinerToken);
    assert.equal(afterTripRes.status, 200);
    const converted = afterTripRes.body.data.members.find((m) => m.id === trip.members[0].id);
    assert.equal(converted.isVirtual === true || converted.isVirtualMember === true, true);
    assert.equal(converted.userId, null);
  });
});
