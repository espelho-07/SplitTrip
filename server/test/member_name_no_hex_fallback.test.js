const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');

describe('No "Member <hex>" Fallback & Virtual Member Rename', () => {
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

  test('Nil pays Coffee & Train then leaves -> Members & Expenses preserve "Nil" (never Member 959af6) and Creator can rename virtual member', async () => {
    const host = (await api('POST', '/api/auth/guest', null, { displayName: 'Darpan' })).body.data;
    const nil = (await api('POST', '/api/auth/guest', null, { displayName: 'Nil' })).body.data;

    const trip = (await api('POST', '/api/trips', host.token, { name: 'Pune Trip' })).body.data;
    const joined = (await api('POST', '/api/trips/join', nil.token, { inviteCode: trip.inviteCode })).body.data;
    const nilMember = joined.members.find((m) => m.userId === nil.user.id);
    const darpanMember = joined.members.find((m) => m.userId === host.user.id);

    // Nil pays Coffee & Train
    await api('POST', `/api/trips/${trip.id}/expenses`, nil.token, {
      title: 'Coffee',
      amountInPaise: 20000,
      paidById: nilMember.id,
      splitType: 'equal',
      splits: [
        { memberId: darpanMember.id, amountInPaise: 10000 },
        { memberId: nilMember.id, amountInPaise: 10000 },
      ],
    });
    await api('POST', `/api/trips/${trip.id}/expenses`, nil.token, {
      title: 'Train',
      amountInPaise: 50000,
      paidById: nilMember.id,
      splitType: 'equal',
      splits: [
        { memberId: darpanMember.id, amountInPaise: 25000 },
        { memberId: nilMember.id, amountInPaise: 25000 },
      ],
    });

    // Nil leaves the trip
    const leaveRes = await api('POST', `/api/trips/${trip.id}/leave`, nil.token, {});
    assert.equal(leaveRes.status, 200);

    const tripAfter = (await api('GET', `/api/trips/${trip.id}`, host.token)).body.data;
    const nilVirtual = tripAfter.members.find((m) => m.id === nilMember.id);
    assert.equal(nilVirtual.displayName, 'Nil');
    assert.equal(nilVirtual.isVirtual, true);
    assert.equal(nilVirtual.userId, null);

    // Adding an expense with an unknown placeholder memberId never creates "Member <hex>"
    await api('POST', `/api/trips/${trip.id}/expenses`, host.token, {
      title: 'Snacks',
      amountInPaise: 10000,
      paidById: 'mbr_959af61234',
      splitType: 'equal',
      splits: [
        { memberId: darpanMember.id, amountInPaise: 5000 },
        { memberId: 'mbr_959af61234', amountInPaise: 5000 },
      ],
    });
    const tripWithPlaceholder = (await api('GET', `/api/trips/${trip.id}`, host.token)).body.data;
    const fallbackMember = tripWithPlaceholder.members.find((m) => m.id === 'mbr_959af61234');
    assert.ok(fallbackMember);
    assert.equal(/^Member\s+[0-9a-f]{4,8}/i.test(fallbackMember.displayName), false);

    // Creator can rename any virtual member cleanly via PATCH /members/:memberId
    const renameRes = await api(
      'PATCH',
      `/api/trips/${trip.id}/members/${nilMember.id}`,
      host.token,
      { displayName: 'Nil Patel' }
    );
    assert.equal(renameRes.status, 200);
    const renamed = renameRes.body.data.members.find((m) => m.id === nilMember.id);
    assert.equal(renamed.displayName, 'Nil Patel');
  });

  test('sanitizeCorruptedPlaceholderMemberNames repairs "Member 959af6" from settlement/user snapshots', () => {
    const tripId = `trip_repair_${Date.now()}`;
    const memberId = 'mbr_959af6abcd';
    db.insert('trips', {
      id: tripId,
      name: 'Repair Trip',
      creatorId: 'u_host',
      inviteCode: 'REP123',
      lifecycleState: 'active',
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString(),
    });
    db.insert('trip_members', {
      id: memberId,
      tripId,
      userId: null,
      displayName: 'Member 959af6',
      role: 'member',
      isVirtual: true,
      isClaimed: false,
      status: 'VIRTUAL_CONVERTED',
      joinedAt: new Date().toISOString(),
    });
    db.insert('settlements', {
      id: `stl_rep_${Date.now()}`,
      tripId,
      fromMemberId: memberId,
      toMemberId: 'mbr_host',
      payerName: 'Nil',
      recipientName: 'Darpan',
      amountInPaise: 10000,
      status: 'confirmed',
      isSettled: true,
      createdAt: new Date().toISOString(),
    });

    db.sanitizeCorruptedPlaceholderMemberNames();
    const repaired = db.get('trip_members', memberId);
    assert.equal(repaired.displayName, 'Nil');
  });
});
