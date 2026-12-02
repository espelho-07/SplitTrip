const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert');
const http = require('http');
const app = require('../src/app');
const authService = require('../src/services/auth_service');
const { db } = require('../src/db/database');

describe('Shaitaan Adversarial Chaos & Regression Backend Suite', () => {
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

  async function api(method, path, token, body) {
    const res = await fetch(`${baseUrl}${path}`, {
      method,
      headers: {
        'Content-Type': 'application/json',
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
      },
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    const json = await res.json().catch(() => ({}));
    return { status: res.status, body: json };
  }

  it('1. Empty trip name rejected, invalid invite code rejected, duplicate join is idempotent', async () => {
    const alice = authService.createGuest({ displayName: 'Alice' });
    const bob = authService.createGuest({ displayName: 'Bob' });

    const emptyTrip = await api('POST', '/api/trips', alice.token, { name: '   ' });
    assert.ok(emptyTrip.status >= 400, 'Empty trip name must be rejected');

    const badJoin = await api('POST', '/api/trips/join', bob.token, { inviteCode: 'ZZZZZZ' });
    assert.strictEqual(badJoin.status, 404);

    const tripRes = await api('POST', '/api/trips', alice.token, {
      name: 'Shaitaan Ladakh',
      currencyCode: 'INR',
    });
    assert.strictEqual(tripRes.status, 201);
    const { id: tripId, inviteCode } = tripRes.body.data;

    const join1 = await api('POST', '/api/trips/join', bob.token, { inviteCode });
    assert.strictEqual(join1.status, 200);
    const join2 = await api('POST', '/api/trips/join', bob.token, { inviteCode });
    assert.strictEqual(join2.status, 200);

    const bobMembers = db.find('trip_members', (m) => m.tripId === tripId && m.userId === bob.user.id);
    assert.strictEqual(bobMembers.length, 1, 'Duplicate join must not create duplicate member');
  });

  it('2. Expense split bounds: rejects 0 amount, split sum mismatch, and partial overpayment', async () => {
    const alice = authService.createGuest({ displayName: 'Alice' });
    const bob = authService.createGuest({ displayName: 'Bob' });

    const tripRes = await api('POST', '/api/trips', alice.token, { name: 'Goa Chaos', currencyCode: 'INR' });
    const { id: tripId, inviteCode } = tripRes.body.data;
    await api('POST', '/api/trips/join', bob.token, { inviteCode });

    const mAlice = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === alice.user.id);
    const mBob = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === bob.user.id);

    // 0 amount rejected
    const zeroExp = await api('POST', `/api/trips/${tripId}/expenses`, alice.token, {
      title: 'Zero',
      amountInPaise: 0,
      paidById: mAlice.id,
      splits: [{ memberId: mAlice.id, amountInPaise: 0 }],
    });
    assert.ok(zeroExp.status >= 400);

    // Split mismatch rejected
    const mismatchExp = await api('POST', `/api/trips/${tripId}/expenses`, alice.token, {
      title: 'Mismatch',
      amountInPaise: 1000,
      paidById: mAlice.id,
      splits: [
        { memberId: mAlice.id, amountInPaise: 500 },
        { memberId: mBob.id, amountInPaise: 499 },
      ],
    });
    assert.ok(mismatchExp.status >= 400);

    // Partial payment ₹3,500 out of ₹7,700
    const partialExp = await api('POST', `/api/trips/${tripId}/expenses`, alice.token, {
      title: 'Villa',
      amountInPaise: 770000,
      paidById: mAlice.id,
      splits: [
        { memberId: mAlice.id, amountInPaise: 385000 },
        { memberId: mBob.id, amountInPaise: 385000 },
      ],
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000,
    });
    assert.strictEqual(partialExp.status, 201);
    const expId = partialExp.body.data.expense?.id || partialExp.body.data.id;

    // Overpayment ₹4,201 when ₹4,200 remaining rejected
    const overpay = await api('POST', `/api/trips/${tripId}/expenses/${expId}/partial-payments`, alice.token, {
      paidByMemberId: mBob.id,
      amountInPaise: 420100,
      paymentMethod: 'upi',
    });
    assert.ok(overpay.status >= 400, 'Overpayment beyond remainingAmountInPaise must be rejected');

    // Exact ₹4,200 succeeds
    const exactPay = await api('POST', `/api/trips/${tripId}/expenses/${expId}/partial-payments`, alice.token, {
      paidByMemberId: mBob.id,
      amountInPaise: 420000,
      paymentMethod: 'upi',
    });
    assert.strictEqual(exactPay.status, 201);
  });

  it('3. 5G Reconnect Storm: concurrent duplicate clientMutationId flushes create strictly 1 expense', async () => {
    const alice = authService.createGuest({ displayName: 'Alice' });
    const tripRes = await api('POST', '/api/trips', alice.token, { name: 'Storm Trip', currencyCode: 'INR' });
    const tripId = tripRes.body.data.id;
    const mAlice = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === alice.user.id);

    const payload = {
      title: 'Storm Cab',
      amountInPaise: 100000,
      paidById: mAlice.id,
      splits: [{ memberId: mAlice.id, amountInPaise: 100000 }],
      clientMutationId: 'storm-mut-001',
    };

    const [r1, r2, r3] = await Promise.all([
      api('POST', `/api/trips/${tripId}/expenses`, alice.token, payload),
      api('POST', `/api/trips/${tripId}/expenses`, alice.token, payload),
      api('POST', `/api/trips/${tripId}/expenses`, alice.token, payload),
    ]);

    assert.ok([200, 201].includes(r1.status));
    assert.ok([200, 201].includes(r2.status));
    assert.ok([200, 201].includes(r3.status));

    const expenses = db.find('expenses', (e) => e.tripId === tripId && !e.isDeleted);
    assert.strictEqual(expenses.length, 1, 'Idempotent storm must produce exactly 1 expense');
  });

  it('4. Account deletion converts shared member to VIRTUAL_CONVERTED & hybrid completion enforces post-completion lock', async () => {
    const alice = authService.createGuest({ displayName: 'Alice' });
    const bob = authService.createGuest({ displayName: 'Bob' });

    const tripRes = await api('POST', '/api/trips', alice.token, { name: 'Crew Trip', currencyCode: 'INR' });
    const { id: tripId, inviteCode } = tripRes.body.data;
    await api('POST', '/api/trips/join', bob.token, { inviteCode });

    const mAlice = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === alice.user.id);
    const mBob = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === bob.user.id);

    await api('POST', `/api/trips/${tripId}/expenses`, bob.token, {
      title: 'Dinner',
      amountInPaise: 100000,
      paidById: mBob.id,
      splits: [
        { memberId: mAlice.id, amountInPaise: 50000 },
        { memberId: mBob.id, amountInPaise: 50000 },
      ],
    });

    // Non-creator Bob cannot complete trip
    const nonCreatorComplete = await api('POST', `/api/trips/${tripId}/complete`, bob.token, {});
    assert.strictEqual(
      nonCreatorComplete.status,
      403,
      `Expected 403 for non-creator complete, got ${nonCreatorComplete.status}`,
    );

    // Bob deletes account -> converted to virtual in shared trip & Alice becomes creator
    const delBob = await api('DELETE', '/api/account', bob.token);
    assert.strictEqual(delBob.status, 200);
    const virtualBob = db.get('trip_members', mBob.id);
    assert.strictEqual(virtualBob.isVirtual, true);
    assert.strictEqual(virtualBob.status, 'VIRTUAL_CONVERTED');
    assert.strictEqual(virtualBob.userId, null);

    // Sole remaining online creator (Alice) can complete trip normally
    const normalComplete = await api('POST', `/api/trips/${tripId}/complete`, alice.token, {});
    assert.strictEqual(normalComplete.status, 200);
    assert.strictEqual(db.get('trips', tripId).lifecycleState, 'completed');

    // Late expense reopens trip to active (late reconciliation)
    const postCompleteExp = await api('POST', `/api/trips/${tripId}/expenses`, alice.token, {
      title: 'After Close',
      amountInPaise: 50000,
      paidById: mAlice.id,
      splits: [{ memberId: mAlice.id, amountInPaise: 50000 }],
    });
    assert.strictEqual(postCompleteExp.status, 201);
    assert.strictEqual(db.get('trips', tripId).lifecycleState, 'active');

    // Forced completion -> completed_with_pending_changes, then updating that expense also reopens to active
    const forceComplete = await api('POST', `/api/trips/${tripId}/complete`, alice.token, {
      forceComplete: true,
    });
    assert.strictEqual(forceComplete.status, 200);
    assert.strictEqual(db.get('trips', tripId).lifecycleState, 'completed_with_pending_changes');

    const lateExpId = postCompleteExp.body.data.expense?.id || postCompleteExp.body.data.id;
    const editLateExp = await api(
      'PUT',
      `/api/trips/${tripId}/expenses/${lateExpId}`,
      alice.token,
      {
        title: 'After Close Edited',
        amountInPaise: 50000,
        paidById: mAlice.id,
        splits: [{ memberId: mAlice.id, amountInPaise: 50000 }],
      },
    );
    assert.strictEqual(editLateExp.status, 200);
    assert.strictEqual(db.get('trips', tripId).lifecycleState, 'active');
  });
});
