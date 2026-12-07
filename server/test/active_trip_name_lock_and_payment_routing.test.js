const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

describe('Active-Trip Profile Name Lock & Immutable ID Payment Routing', () => {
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

  test('PATCH /api/users/me locks displayName during active trip (409), unlocks after completion, and keeps ₹3,500 payment & notification routing intact', async () => {
    const host = (await api('POST', '/api/auth/guest', null, { displayName: 'Darpan' })).body.data;
    const rishi = (await api('POST', '/api/auth/guest', null, { displayName: 'Rishi' })).body.data;

    // 1. Create active trip & Rishi joins
    const trip = (await api('POST', '/api/trips', host.token, { name: 'Coorg Trip', currencyCode: 'INR' })).body.data;
    const joined = (await api('POST', '/api/trips/join', rishi.token, { inviteCode: trip.inviteCode })).body.data;
    const hostMember = joined.members.find((m) => m.userId === host.user.id);
    const rishiMember = joined.members.find((m) => m.userId === rishi.user.id);
    assert.ok(hostMember && rishiMember);

    // 2. While active trip exists, PATCH /api/users/me changing displayName -> 409 ACTIVE_TRIP_NAME_LOCKED
    const lockedPatch = await api('PATCH', '/api/users/me', rishi.token, { displayName: 'Neil' });
    assert.equal(lockedPatch.status, 409);
    assert.equal(lockedPatch.body.error.code, 'ACTIVE_TRIP_NAME_LOCKED');

    // Non-name profile fields (e.g., upiId) are still allowed during active trips
    const upiPatch = await api('PATCH', '/api/users/me', rishi.token, {
      displayName: 'Rishi',
      upiId: 'rishi@okaxis',
    });
    assert.equal(upiPatch.status, 200);
    assert.equal(upiPatch.body.data.upiId, 'rishi@okaxis');

    // 3. Host adds ₹7,000 expense split equally (Rishi owes Darpan ₹3,500)
    const expRes = await api('POST', `/api/trips/${trip.id}/expenses`, host.token, {
      title: 'Coorg Homestay',
      amountInPaise: 700000,
      paidById: hostMember.id,
      splitType: 'equal',
      splits: [
        { memberId: hostMember.id, amountInPaise: 350000 },
        { memberId: rishiMember.id, amountInPaise: 350000 },
      ],
    });
    assert.equal(expRes.status, 201);

    // 4. Complete the trip -> name lock releases -> PATCH /api/users/me (Rishi -> Neil) succeeds & propagates
    const completeRes = await api('PATCH', `/api/trips/${trip.id}/lifecycle`, host.token, {
      lifecycleState: 'completed',
      completionMode: 'FORCED_WITH_PENDING_SYNC',
    });
    assert.equal(completeRes.status, 200);

    const unlockedPatch = await api('PATCH', '/api/users/me', rishi.token, { displayName: 'Neil' });
    assert.equal(unlockedPatch.status, 200);
    assert.equal(unlockedPatch.body.data.displayName, 'Neil');

    // Verify memberId & userId stayed identical while displayName updated to Neil
    const tripAfterRename = (await api('GET', `/api/trips/${trip.id}`, rishi.token)).body.data;
    const renamedMember = tripAfterRename.members.find((m) => m.id === rishiMember.id);
    assert.equal(renamedMember.userId, rishi.user.id);
    assert.equal(renamedMember.displayName, 'Neil');

    // 5. Reopen trip and mark ₹3,500 settlement paid by Rishi(now Neil) -> Darpan
    // Must still route confirmation notification & confirm action cleanly by immutable userId/memberId
    const reopenRes = await api('PATCH', `/api/trips/${trip.id}/lifecycle`, host.token, {
      lifecycleState: 'active',
    });
    assert.equal(reopenRes.status, 200);
    const stlRes = await api('POST', `/api/trips/${trip.id}/settlements`, rishi.token, {
      fromMemberId: rishiMember.id,
      toMemberId: hostMember.id,
      amountInPaise: 350000,
      status: 'marked_paid',
    });
    assert.equal(stlRes.status, 201);
    const stl = stlRes.body.data.settlement;
    assert.equal(stl.fromMemberId, rishiMember.id);
    assert.equal(stl.toMemberId, hostMember.id);
    assert.equal(stl.payerName, 'Neil');

    const hostNotifs = (await api('GET', '/api/notifications', host.token)).body.data || [];
    const paymentNotif = hostNotifs.find(
      (n) => n.settlementId === stl.id && n.type === 'PAYMENT_CONFIRMATION_REQUIRED'
    );
    assert.ok(paymentNotif, 'Darpan must receive PAYMENT_CONFIRMATION_REQUIRED after Rishi renamed to Neil');

    const confirmRes = await api('POST', `/api/trips/${trip.id}/settlements/${stl.id}/confirm`, host.token, {});
    assert.equal(confirmRes.status, 200);
    assert.equal(confirmRes.body.data.settlement.status, 'confirmed');
  });
});
