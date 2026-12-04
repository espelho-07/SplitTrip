const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

describe('Trip Membership Rules: Leave Trip & Creator-Only Virtual Members', () => {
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

  test('Non-creator cannot add virtual member (403); creator can; Leave Trip converts member to VIRTUAL with 0-paisa drift', async () => {
    const creator = (await api('POST', '/api/auth/guest', null, { displayName: 'Creator' })).body.data;
    const member = (await api('POST', '/api/auth/guest', null, { displayName: 'Bob' })).body.data;

    const trip = (
      await api('POST', '/api/trips', creator.token, {
        name: 'Spiti Valley',
        currencyCode: 'INR',
      })
    ).body.data;

    const joined = await api('POST', '/api/trips/join', member.token, {
      inviteCode: trip.inviteCode,
    });
    assert.equal(joined.status, 200);
    const bobMember = joined.body.data.members.find((m) => m.displayName === 'Bob');
    assert.ok(bobMember);

    // 1. Non-creator attempting to add virtual member -> 403 Forbidden
    const forbidRes = await api('POST', `/api/trips/${trip.id}/members`, member.token, {
      displayName: 'Ghost Friend',
      isVirtual: true,
    });
    assert.equal(forbidRes.status, 403);

    // 2. Creator adding virtual member -> 201 Created
    const allowRes = await api('POST', `/api/trips/${trip.id}/members`, creator.token, {
      displayName: 'Offline Friend',
      isVirtual: true,
    });
    assert.equal(allowRes.status, 201);

    // 3. Add expense split between Creator and Bob
    const creatorMember = trip.members[0];
    const expRes = await api('POST', `/api/trips/${trip.id}/expenses`, creator.token, {
      title: 'Camp',
      amountInPaise: 100000,
      paidById: creatorMember.id,
      splits: [
        { memberId: creatorMember.id, amountInPaise: 50000 },
        { memberId: bobMember.id, amountInPaise: 50000 },
      ],
    });
    assert.equal(expRes.status, 201);

    // 4. Bob leaves trip -> converts to VIRTUAL_CONVERTED without deleting splits
    const mutId = `mut_leave_${Date.now()}`;
    const leaveRes = await api('POST', `/api/trips/${trip.id}/leave`, member.token, {
      clientMutationId: mutId,
    });
    assert.equal(leaveRes.status, 200);
    assert.equal(leaveRes.body.data.left, true);
    assert.equal(leaveRes.body.data.convertedToVirtual, true);

    // Idempotent replay
    const replayRes = await api('POST', `/api/trips/${trip.id}/leave`, member.token, {
      clientMutationId: mutId,
    });
    assert.equal(replayRes.status, 200);
    assert.equal(replayRes.body.data.idempotent, true);

    // Creator fetches trip -> Bob is now virtual with expenses preserved
    const afterTrip = (await api('GET', `/api/trips/${trip.id}`, creator.token)).body.data;
    const bobAfter = afterTrip.members.find((m) => m.id === bobMember.id);
    assert.equal(bobAfter.isVirtual === true || bobAfter.isVirtualMember === true, true);
    assert.equal(bobAfter.userId, null);
    assert.equal(bobAfter.displayName, 'Bob');
    const exps = (await api('GET', `/api/trips/${trip.id}/expenses`, creator.token)).body.data;
    assert.equal(exps.length, 1);
    assert.equal(exps[0].amountInPaise, 100000);
    assert.equal(
      exps[0].splits.reduce((s, sp) => s + sp.amountInPaise, 0),
      100000
    );
  });
});
