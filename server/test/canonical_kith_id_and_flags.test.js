const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert');
const http = require('http');
const app = require('../src/app');
const { db } = require('../src/db/database');
const versionService = require('../src/services/version_service');

describe('Canonical Kith ID & Remote Feature Flags Integration Tests', () => {
  let server;
  const PORT = 10048;
  const BASE_URL = `http://127.0.0.1:${PORT}`;
  const KITH_ID_REGEX = /^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$/;

  before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(PORT, '0.0.0.0', resolve));
  });

  after(async () => {
    if (server) {
      await new Promise((resolve) => server.close(resolve));
    }
  });

  beforeEach(() => {
    db.clearAll();
  });

  it('POST /api/auth/guest assigns unique immutable kith_id distinct from recoveryKey', async () => {
    const res1 = await fetch(`${BASE_URL}/api/auth/guest`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ displayName: 'Aarav' }),
    });
    assert.strictEqual(res1.status, 201);
    const body1 = await res1.json();

    const res2 = await fetch(`${BASE_URL}/api/auth/guest`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ displayName: 'Bhavna' }),
    });
    assert.strictEqual(res2.status, 201);
    const body2 = await res2.json();

    const u1 = body1.data.user;
    const u2 = body2.data.user;

    assert.match(u1.kithId, KITH_ID_REGEX);
    assert.strictEqual(u1.kith_id, u1.kithId);
    assert.match(u2.kithId, KITH_ID_REGEX);
    assert.notStrictEqual(u1.kithId, u2.kithId);
    assert.notStrictEqual(u1.kithId, u1.recoveryKey);
  });

  it('POST /api/auth/google assigns canonical kith_id on account creation', async () => {
    const res = await fetch(`${BASE_URL}/api/auth/google`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        email: 'launch.user@gmail.com',
        displayName: 'Launch User',
        googleId: 'goog_launch_1',
      }),
    });
    assert.strictEqual(res.status, 200);
    const body = await res.json();
    const user = body.data.user;
    assert.match(user.kithId, KITH_ID_REGEX);
    assert.strictEqual(user.kith_id, user.kithId);
  });

  it('Database enforces UNIQUE NOT NULL and immutability on users.kithId', () => {
    const u1 = db.insert('users', {
      id: 'usr_db_1',
      displayName: 'One',
      recoveryKeyHash: 'h1',
    });
    assert.match(u1.kithId, KITH_ID_REGEX);

    assert.throws(
      () => db.insert('users', { id: 'usr_db_2', kithId: u1.kithId, displayName: 'Dup', recoveryKeyHash: 'h2' }),
      /Duplicate kith_id/
    );

    assert.throws(
      () => db.update('users', 'usr_db_1', { kithId: 'KITH-ZZZZ-9999' }),
      /immutable/
    );
  });

  it('POST /api/auth/sync-guest seamlessly backfills missing kith_id and GET /api/auth/lookup/:kithId resolves user', async () => {
    // Seed legacy user record missing kithId directly in internal map to simulate pre-migration row
    db.tables.users.set('usr_legacy_guest', {
      id: 'usr_legacy_guest',
      displayName: 'Legacy Traveler',
      isGuest: true,
      recoveryKey: 'KITH-LEG1-ACT2',
      createdAt: new Date().toISOString(),
    });

    const syncRes = await fetch(`${BASE_URL}/api/auth/sync-guest`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        id: 'usr_legacy_guest',
        displayName: 'Legacy Traveler',
        recoveryKey: 'KITH-LEG1-ACT2',
        token: 'tok_legacy_123',
      }),
    });
    assert.strictEqual(syncRes.status, 200);
    const syncBody = await syncRes.json();
    const backfilledKithId = syncBody.data.user.kithId;
    assert.match(backfilledKithId, KITH_ID_REGEX);

    // Lookup by canonical Kith ID
    const lookupRes = await fetch(`${BASE_URL}/api/auth/lookup/${backfilledKithId}`, {
      headers: { Authorization: 'Bearer tok_legacy_123' },
    });
    assert.strictEqual(lookupRes.status, 200);
    const lookupBody = await lookupRes.json();
    assert.strictEqual(lookupBody.data.id, 'usr_legacy_guest');
    assert.strictEqual(lookupBody.data.kithId, backfilledKithId);
    assert.strictEqual(lookupBody.data.recoveryKey, undefined);
  });

  it('GET /api/version serves flavorFlags defaults and supports remote overrides', async () => {
    const res1 = await fetch(`${BASE_URL}/api/version?clientVersion=2.0.25&flavor=main`);
    assert.strictEqual(res1.status, 200);
    const body1 = await res1.json();
    assert.strictEqual(body1.data.flavorFlags.main.enableOfflineMutations, true);
    assert.strictEqual(body1.data.flavorFlags.main.enableBleMeshSync, true);
    assert.strictEqual(body1.data.flavorFlags.main.enablePartialPayments, true);
    assert.strictEqual(body1.data.flavorFlags.beta.enableOfflineMutations, true);
    assert.strictEqual(body1.data.flavorFlags.beta.enablePartialPayments, true);

    versionService.updateConfig({
      flavorFlags: {
        main: { enableOfflineMutations: false, enablePartialPayments: false },
      },
    });

    const res2 = await fetch(`${BASE_URL}/api/version?clientVersion=2.0.25&flavor=main`);
    const body2 = await res2.json();
    assert.strictEqual(body2.data.flavorFlags.main.enableOfflineMutations, false);
    assert.strictEqual(body2.data.flavorFlags.main.enablePartialPayments, false);

    // Restore clean default for subsequent tests
    versionService.updateConfig({
      flavorFlags: {
        main: { enableOfflineMutations: true, enableBleMeshSync: true, enablePartialPayments: true },
      },
    });
  });

  it('IPO routes (/api/ipos & /api/ipo) return 404 ROUTE_NOT_FOUND unless ENABLE_IPO_MODULE === "true"', async () => {
    for (const path of ['/api/ipos', '/api/ipo']) {
      const res = await fetch(`${BASE_URL}${path}`);
      assert.strictEqual(res.status, 404);
      const body = await res.json();
      assert.strictEqual(body.error?.code, 'ROUTE_NOT_FOUND');
    }
  });
});
