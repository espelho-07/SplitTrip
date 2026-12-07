const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

describe('Leave Trip -> Virtual Conversion -> Notification Sever -> Re-Join Claim Flow', () => {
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

  test('Nil leaves -> stays "Nil" (not Member E146), gets 0 notifications, appears as "Join as Nil" in preview, and reclaims with 0-paisa drift', async () => {
    const host = (await api('POST', '/api/auth/guest', null, { displayName: 'Darpan' })).body.data;
    const nil = (await api('POST', '/api/auth/guest', null, { displayName: 'Nil' })).body.data;

    // 1. Host creates trip and Nil joins
    const tripRes = await api('POST', '/api/trips', host.token, {
      name: 'Goa Beach Trip',
      currencyCode: 'INR',
      initialFriendNames: ['Yash', 'Karan'],
    });
    assert.equal(tripRes.status, 201);
    const trip = tripRes.body.data;

    const joinRes = await api('POST', '/api/trips/join', nil.token, {
      inviteCode: trip.inviteCode,
    });
    assert.equal(joinRes.status, 200);
    const nilMember = joinRes.body.data.members.find((m) => m.displayName === 'Nil');
    assert.ok(nilMember, 'Nil should be an active trip member after joining');

    // 2. Host adds ₹600 expense split between Darpan & Nil (₹300 each)
    const darpanMember = joinRes.body.data.members.find((m) => m.userId === host.user.id);
    const exp1 = await api('POST', `/api/trips/${trip.id}/expenses`, host.token, {
      title: 'Beach Shack Lunch',
      amountInPaise: 60000,
      paidById: darpanMember.id,
      splitType: 'equal',
      splits: [
        { memberId: darpanMember.id, amountInPaise: 30000 },
        { memberId: nilMember.id, amountInPaise: 30000 },
      ],
    });
    assert.equal(exp1.status, 201);

    // 3. Nil leaves the trip
    const leaveRes = await api('POST', `/api/trips/${trip.id}/leave`, nil.token, {
      clientMutationId: `leave_${Date.now()}`,
    });
    assert.equal(leaveRes.status, 200);
    assert.equal(leaveRes.body.data.left, true);
    assert.equal(leaveRes.body.data.convertedToVirtual, true);

    // Verify Nil's member row preserves exact name "Nil" (NEVER "Member E146") and is virtual/unclaimed
    const hostTripAfterLeave = (await api('GET', `/api/trips/${trip.id}`, host.token)).body.data;
    const nilVirtual = hostTripAfterLeave.members.find((m) => m.id === nilMember.id);
    assert.ok(nilVirtual, 'Nil member row should still exist in trip ledger');
    assert.equal(nilVirtual.displayName, 'Nil');
    assert.equal(nilVirtual.isVirtual, true);
    assert.equal(nilVirtual.isClaimed, false);
    assert.equal(nilVirtual.userId, null);

    // Verify trip is absent from Nil's active trips list
    const nilTripsAfterLeave = (await api('GET', '/api/trips', nil.token)).body.data;
    assert.equal(
      nilTripsAfterLeave.some((t) => t.id === trip.id),
      false,
      'Departed trip must not appear in Nil active trips'
    );

    // 4. Host adds a new expense after Nil leaves -> Nil must receive ZERO notifications
    const nilNotifsBefore = (await api('GET', '/api/notifications', nil.token)).body.data || [];
    const exp2 = await api('POST', `/api/trips/${trip.id}/expenses`, host.token, {
      title: 'Scooter Rental',
      amountInPaise: 40000,
      paidById: darpanMember.id,
      splitType: 'equal',
      splits: [
        { memberId: darpanMember.id, amountInPaise: 20000 },
        { memberId: nilMember.id, amountInPaise: 20000 },
      ],
    });
    assert.equal(exp2.status, 201);

    const nilNotifsAfter = (await api('GET', '/api/notifications', nil.token)).body.data || [];
    const newTripNotifs = nilNotifsAfter.filter(
      (n) =>
        n.tripId === trip.id &&
        !nilNotifsBefore.some((prev) => prev.id === n.id)
    );
    assert.equal(
      newTripNotifs.length,
      0,
      'Nil must receive 0 notifications for expenses added after leaving'
    );

    // 5. Nil re-scans QR / enters invite code -> preview must include "Nil" under unclaimedMembers
    const previewRes = await api('GET', `/api/trips/code/${trip.inviteCode}`, nil.token);
    assert.equal(previewRes.status, 200);
    const previewUnclaimed = previewRes.body.data.unclaimedMembers || [];
    const nilClaimOption = previewUnclaimed.find((m) => m.id === nilMember.id);
    assert.ok(nilClaimOption, 'Preview unclaimedMembers must include Nil for CLAIM YOUR SPOT');
    assert.equal(nilClaimOption.displayName, 'Nil');

    // 6. Nil claims "Join as Nil" -> re-links userId, restores active access & exact past splits
    const reclaimRes = await api('POST', '/api/trips/join', nil.token, {
      inviteCode: trip.inviteCode,
      claimMemberId: nilMember.id,
    });
    assert.equal(reclaimRes.status, 200);
    const nilReclaimed = reclaimRes.body.data.members.find((m) => m.id === nilMember.id);
    assert.ok(nilReclaimed);
    assert.equal(nilReclaimed.userId, nil.user.id);
    assert.equal(nilReclaimed.displayName, 'Nil');
    assert.equal(nilReclaimed.isVirtual, false);
    assert.equal(nilReclaimed.isClaimed, true);

    const nilTripsAfterRejoin = (await api('GET', '/api/trips', nil.token)).body.data;
    assert.equal(
      nilTripsAfterRejoin.some((t) => t.id === trip.id),
      true,
      'Reclaimed trip must appear in Nil active trips'
    );

    const nilExpenses = (await api('GET', `/api/trips/${trip.id}/expenses`, nil.token)).body.data;
    const totalNilShare = nilExpenses.reduce((sum, e) => {
      const s = (e.splits || []).find((sp) => sp.memberId === nilMember.id);
      return sum + (s ? s.amountInPaise : 0);
    }, 0);
    assert.equal(totalNilShare, 50000, 'Prior + post-leave splits on Nil memberId stay intact (₹300 + ₹200 = ₹500)');
  });
});
