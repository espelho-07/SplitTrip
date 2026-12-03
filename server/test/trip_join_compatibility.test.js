const { describe, test, before, after } = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');

describe('Backward-Compatible Trip Join Code Resolution Suite', () => {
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
    const text = await res.text();
    let json;
    try {
      json = JSON.parse(text);
    } catch {
      json = { raw: text };
    }
    return { status: res.status, body: json };
  }

  test('1. Joins via standard uppercase 6-char code and lowercase/whitespace-padded code', async () => {
    const host = (await api('POST', '/api/auth/guest', null, { displayName: 'Host' })).body.data;
    const joiner1 = (await api('POST', '/api/auth/guest', null, { displayName: 'Joiner1' })).body.data;
    const joiner2 = (await api('POST', '/api/auth/guest', null, { displayName: 'Joiner2' })).body.data;

    const created = (await api('POST', '/api/trips', host.token, {
      name: 'Manali Legacy',
      inviteCode: 'MNL123',
    })).body.data;

    // Standard uppercase
    const j1 = await api('POST', '/api/trips/join', joiner1.token, { inviteCode: 'MNL123' });
    assert.strictEqual(j1.status, 200);
    assert.strictEqual(j1.body.data.id, created.id);

    // Lowercase + whitespace padded
    const j2 = await api('POST', '/api/trips/join', joiner2.token, { inviteCode: ' mnl123 ' });
    assert.strictEqual(j2.status, 200);
    assert.strictEqual(j2.body.data.id, created.id);

    // GET /api/trips/code/:code preview works with padded lowercase too
    const preview = await api('GET', '/api/trips/code/%20mnl123%20', joiner2.token);
    assert.strictEqual(preview.status, 200);
    assert.strictEqual(preview.body.data.inviteCode, 'MNL123');
  });

  test('2. Resolves and backfills legacy trip rows created without normalized inviteCode', async () => {
    const host = (await api('POST', '/api/auth/guest', null, { displayName: 'OldHost' })).body.data;
    const joiner = (await api('POST', '/api/auth/guest', null, { displayName: 'NewJoiner' })).body.data;

    const tripId = 'trip_leg999abcdef';
    db.insert('trips', {
      id: tripId,
      name: 'Legacy 2024 Trip',
      emoji: '🏔️',
      currencyCode: 'INR',
      creatorId: host.user.id,
      tripCode: ' leg-999 ',
      lifecycleState: 'active',
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString(),
    });
    db.insert('trip_members', {
      id: 'mbr_old_host',
      tripId,
      userId: host.user.id,
      displayName: 'OldHost',
      role: 'creator',
      joinedAt: new Date().toISOString(),
    });

    const res = await api('POST', '/api/trips/join', joiner.token, { code: ' leg999 ' });
    assert.strictEqual(res.status, 200);
    assert.strictEqual(res.body.data.id, tripId);
    assert.strictEqual(db.get('trips', tripId).inviteCode, 'LEG999');
  });
});
