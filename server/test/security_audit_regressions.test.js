const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');

let server;
let baseUrl;

async function req(method, path, token, body) {
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const text = await res.text();
  let json = {};
  try {
    json = JSON.parse(text);
  } catch (_) {}
  return { status: res.status, body: json };
}

test.describe('Security Audit Regression Tests', () => {
  test.before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address();
    baseUrl = `http://127.0.0.1:${addr.port}`;
  });

  test.after(async () => {
    if (server) {
      await new Promise((resolve) => server.close(resolve));
    }
  });

  test('1. POST /api/auth/recover rejects public userId passed as recoveryKey (401)', async () => {
    const victim = (await req('POST', '/api/auth/guest', null, { displayName: 'Victim' })).body.data;
    const res = await req('POST', '/api/auth/recover', null, { recoveryKey: victim.user.id });
    assert.equal(res.status, 401);
  });

  test('2. POST /api/auth/sync-guest rejects unauthenticated overwrite of existing user (403)', async () => {
    const victim = (await req('POST', '/api/auth/guest', null, { displayName: 'VictimSync' })).body.data;
    const res = await req('POST', '/api/auth/sync-guest', null, {
      id: victim.user.id,
      displayName: 'AttackerOverwrite',
      token: 'tok_attacker_injected',
    });
    assert.equal(res.status, 403);
  });

  test('3. POST /api/trips upsert blocks non-member trip takeover without inviteCode (403)', async () => {
    const alice = (await req('POST', '/api/auth/guest', null, { displayName: 'Alice' })).body.data;
    const attacker = (await req('POST', '/api/auth/guest', null, { displayName: 'Attacker' })).body.data;

    const trip = (
      await req('POST', '/api/trips', alice.token, {
        id: 'trip_sec_upsert_1',
        name: 'Private Trip',
        currencyCode: 'INR',
      })
    ).body.data;

    const hijack = await req('POST', '/api/trips', attacker.token, {
      id: trip.id,
      name: 'Private Trip',
      members: [{ id: 'mbr_attacker', userId: attacker.user.id, displayName: 'Attacker' }],
    });
    assert.equal(hijack.status, 403);
  });

  test('4. GET /api/trips/preview/:code rejects short trip ID prefix enumeration (404)', async () => {
    const alice = (await req('POST', '/api/auth/guest', null, { displayName: 'Alice' })).body.data;
    const trip = (
      await req('POST', '/api/trips', alice.token, {
        id: 'trip_prefixenum_999',
        name: 'Secret Trip',
        currencyCode: 'INR',
      })
    ).body.data;

    const preview = await req('GET', '/api/trips/preview/PREFIX', alice.token);
    assert.equal(preview.status, 404);
    assert.ok(trip.inviteCode);
  });

  test('5. GET /api/auth/users/:userId/upi blocks cross-trip UPI lookup (403)', async () => {
    const alice = (await req('POST', '/api/auth/guest', null, { displayName: 'AliceUpi' })).body.data;
    const stranger = (await req('POST', '/api/auth/guest', null, { displayName: 'Stranger' })).body.data;

    await req('PUT', '/api/auth/payment', alice.token, { upiId: 'alice@okicici' });
    const res = await req('GET', `/api/auth/users/${alice.user.id}/upi`, stranger.token);
    assert.equal(res.status, 403);
  });

  test('6. POST /api/auth/fcm-token requires Bearer authentication (401)', async () => {
    const alice = (await req('POST', '/api/auth/guest', null, { displayName: 'AliceFcm' })).body.data;
    const res = await req('POST', '/api/auth/fcm-token', null, {
      userId: alice.user.id,
      token: 'fcm_fake_token',
    });
    assert.equal(res.status, 401);
  });
});
