const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

describe('5-Member Goa Beach Trip End-to-End Backend Suite', () => {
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

  test('Full 5-member Goa trip: invite normalization, creator-only virtual members, 4 expenses, partial proof settlement, and Leave Trip -> VIRTUAL', async () => {
    const darpan = (await api('POST', '/api/auth/guest', null, { displayName: 'Darpan' })).body.data;
    const neel = (await api('POST', '/api/auth/guest', null, { displayName: 'Neel' })).body.data;

    // 1. Darpan creates Goa Beach Trip
    const tripRes = await api('POST', '/api/trips', darpan.token, {
      name: 'Goa Beach Trip',
      currencyCode: 'INR',
    });
    assert.equal(tripRes.status, 201);
    const trip = tripRes.body.data;
    assert.equal(trip.inviteCode.length, 6);

    // 2. Neel joins using lowercase + whitespace (e.g., " goa555 ")
    const joinRes = await api('POST', '/api/trips/join', neel.token, {
      inviteCode: ` ${trip.inviteCode.toLowerCase()} `,
    });
    assert.equal(joinRes.status, 200);

    // 3. Governance: Neel (non-creator) is rejected (403) when adding a virtual member
    const forbiddenVirtual = await api('POST', `/api/trips/${trip.id}/members`, neel.token, {
      displayName: 'Unauthorized Virtual',
      isVirtual: true,
    });
    assert.equal(forbiddenVirtual.status, 403);

    // 4. Creator Darpan adds 3 virtual members: Rushi, Yash, Karan
    const rushiRes = await api('POST', `/api/trips/${trip.id}/members`, darpan.token, {
      displayName: 'Rushi',
      isVirtual: true,
    });
    const yashRes = await api('POST', `/api/trips/${trip.id}/members`, darpan.token, {
      displayName: 'Yash',
      isVirtual: true,
    });
    const karanRes = await api('POST', `/api/trips/${trip.id}/members`, darpan.token, {
      displayName: 'Karan',
      isVirtual: true,
    });
    assert.equal(rushiRes.status, 201);
    assert.equal(yashRes.status, 201);
    assert.equal(karanRes.status, 201);

    const latestTrip = (await api('GET', `/api/trips/${trip.id}`, darpan.token)).body.data;
    assert.equal(latestTrip.members.length, 5);

    const darpanM = latestTrip.members.find((m) => m.displayName === 'Darpan');
    const neelM = latestTrip.members.find((m) => m.displayName === 'Neel');
    const rushiM = latestTrip.members.find((m) => m.displayName === 'Rushi');
    const yashM = latestTrip.members.find((m) => m.displayName === 'Yash');
    const karanM = latestTrip.members.find((m) => m.displayName === 'Karan');

    // 5. Add the 4 expenses
    // E1: AirBnB ₹9,000 paid by Darpan, split equally (₹1,800 each)
    const e1 = await api('POST', `/api/trips/${trip.id}/expenses`, darpan.token, {
      title: 'AirBnB',
      amountInPaise: 900000,
      category: 'stay',
      paidById: darpanM.id,
      splits: [
        { memberId: darpanM.id, amountInPaise: 180000 },
        { memberId: neelM.id, amountInPaise: 180000 },
        { memberId: rushiM.id, amountInPaise: 180000 },
        { memberId: yashM.id, amountInPaise: 180000 },
        { memberId: karanM.id, amountInPaise: 180000 },
      ],
    });
    assert.equal(e1.status, 201);

    // E2: Cab ₹250 paid by Neel, split Neel & Darpan (₹125 each)
    const e2 = await api('POST', `/api/trips/${trip.id}/expenses`, neel.token, {
      title: 'Cab',
      amountInPaise: 25000,
      category: 'transport',
      paidById: neelM.id,
      splits: [
        { memberId: neelM.id, amountInPaise: 12500 },
        { memberId: darpanM.id, amountInPaise: 12500 },
      ],
    });
    assert.equal(e2.status, 201);

    // E3: Dinner ₹580 paid by Neel, split equally across 5 (₹116 each)
    const e3 = await api('POST', `/api/trips/${trip.id}/expenses`, neel.token, {
      title: 'Dinner',
      amountInPaise: 58000,
      category: 'food',
      paidById: neelM.id,
      splits: [
        { memberId: darpanM.id, amountInPaise: 11600 },
        { memberId: neelM.id, amountInPaise: 11600 },
        { memberId: rushiM.id, amountInPaise: 11600 },
        { memberId: yashM.id, amountInPaise: 11600 },
        { memberId: karanM.id, amountInPaise: 11600 },
      ],
    });
    assert.equal(e3.status, 201);

    // E4: Scooty Fuel ₹250 paid by Neel, split Neel & Rushi (₹125 each)
    const e4 = await api('POST', `/api/trips/${trip.id}/expenses`, neel.token, {
      title: 'Scooty Fuel',
      amountInPaise: 25000,
      category: 'transport',
      paidById: neelM.id,
      splits: [
        { memberId: neelM.id, amountInPaise: 12500 },
        { memberId: rushiM.id, amountInPaise: 12500 },
      ],
    });
    assert.equal(e4.status, 201);

    // 6. Neel records ₹500 partial payment to Darpan with proof
    const stlRes = await api('POST', `/api/trips/${trip.id}/settlements`, neel.token, {
      fromMemberId: neelM.id,
      toMemberId: darpanM.id,
      amountInPaise: 50000,
      status: 'pending_verification',
      proofImageUrl: 'https://example.com/proof.png',
    });
    assert.equal(stlRes.status, 201);
    const stlId = stlRes.body.data.settlement?.id ?? stlRes.body.data.id;
    assert.ok(stlId);

    // 7. Darpan confirms receipt -> status becomes confirmed
    const confirmRes = await api(
      'POST',
      `/api/trips/${trip.id}/settlements/${stlId}/confirm`,
      darpan.token,
      {},
    );
    assert.equal(confirmRes.status, 200);
    const confirmedStl = confirmRes.body.data.settlement ?? confirmRes.body.data;
    assert.equal(confirmedStl.status, 'confirmed');

    // 8. Neel leaves the trip -> converted in-place to VIRTUAL, expenses & balances preserved
    const leaveRes = await api('POST', `/api/trips/${trip.id}/leave`, neel.token, {
      clientMutationId: 'mut_neel_leave_goa555',
    });
    assert.equal(leaveRes.status, 200);

    const afterLeaveTrip = (await api('GET', `/api/trips/${trip.id}`, darpan.token)).body.data;
    const neelAfter = afterLeaveTrip.members.find((m) => m.id === neelM.id);
    assert.ok(neelAfter);
    assert.equal(neelAfter.isVirtual, true);

    const expensesAfter = (await api('GET', `/api/trips/${trip.id}/expenses`, darpan.token)).body.data;
    assert.equal(expensesAfter.length, 4);
  });
});
