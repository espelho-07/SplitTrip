const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert');
const http = require('http');
const app = require('../src/app');
const authService = require('../src/services/auth_service');
const { db } = require('../src/db/database');

describe('DELETE /api/account End-to-End Cloud Account Deletion', () => {
  let server;
  let baseUrl;

  before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address();
    baseUrl = `http://127.0.0.1:${port}`;
  });

  after(async () => {
    if (server) {
      await new Promise((resolve) => server.close(resolve));
    }
  });

  beforeEach(() => {
    db.clearAll();
  });

  async function apiCall(method, path, token, body) {
    const res = await fetch(`${baseUrl}${path}`, {
      method,
      headers: {
        'Content-Type': 'application/json',
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    const json = await res.json().catch(() => ({}));
    return { status: res.status, body: json };
  }

  it('1. DELETE /api/account deletes user, sessions, sole-member trips, processed_mutations, and preserves shared trips', async () => {
    const alice = authService.createGuest({ displayName: 'Alice' });
    const bob = authService.createGuest({ displayName: 'Bob' });

    // Create a sole-member trip for Alice
    const soleTripRes = await apiCall('POST', '/api/trips', alice.token, {
      name: 'Solo Ladakh',
      currencyCode: 'INR',
    });
    assert.strictEqual(soleTripRes.status, 201);
    const soleTripId = soleTripRes.body.data.id;

    // Create a shared trip with Alice + Bob
    const sharedTripRes = await apiCall('POST', '/api/trips', alice.token, {
      name: 'Goa Squad',
      currencyCode: 'INR',
      friendNames: ['Bob'],
    });
    assert.strictEqual(sharedTripRes.status, 201);
    const sharedTripId = sharedTripRes.body.data.id;

    const joinRes = await apiCall('POST', '/api/trips/join', bob.token, {
      inviteCode: sharedTripRes.body.data.inviteCode,
    });
    assert.strictEqual(joinRes.status, 200);

    // Record a processed_mutation owned by Alice
    db.insert('processed_mutations', {
      id: 'mut-alice-1',
      clientMutationId: 'mut-alice-1',
      tripId: soleTripId,
      actorUserId: alice.user.id,
      entityId: soleTripId,
      entityType: 'trip',
      operationType: 'CREATE_TRIP',
      processedAt: new Date().toISOString(),
    });

    // Call canonical DELETE /api/account
    const delRes = await apiCall('DELETE', '/api/account', alice.token);
    assert.strictEqual(delRes.status, 200);
    assert.strictEqual(delRes.body.status, 'deleted');
    assert.ok(delRes.body.deletedAt, 'deletedAt timestamp must be returned');

    // User, sessions, sole trip, and processed_mutation are permanently deleted
    assert.strictEqual(db.get('users', alice.user.id), null);
    assert.strictEqual(
      db.find('sessions', (s) => s.userId === alice.user.id).length,
      0,
    );
    assert.strictEqual(db.get('trips', soleTripId), null);
    assert.strictEqual(db.get('processed_mutations', 'mut-alice-1'), null);

    // Shared trip is preserved for Bob with creatorId reassigned
    const sharedTripAfter = db.get('trips', sharedTripId);
    assert.ok(sharedTripAfter, 'Shared trip must still exist for remaining members');
    assert.notStrictEqual(sharedTripAfter.creatorId, alice.user.id);
    assert.strictEqual(
      db.find('trip_members', (m) => m.tripId === sharedTripId && m.userId === alice.user.id).length,
      0,
    );

    // Subsequent requests with deleted user token are rejected (401/403)
    const followUp = await apiCall('GET', '/api/trips', alice.token);
    assert.ok(
      followUp.status === 401 || followUp.status === 403,
      `Expected 401 or 403 after deletion, got ${followUp.status}`,
    );
  });
});
