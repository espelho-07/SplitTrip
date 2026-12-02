const { describe, it, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const app = require('../src/app');
const { db } = require('../src/db/database');
const { realtimeHub } = require('../src/realtime/websocket_hub');

describe('10-Member Multi-Device Chaos & Sync Stress Suite', () => {
  let server;
  const PORT = 10077;
  const BASE = `http://127.0.0.1:${PORT}`;

  before(async () => {
    server = http.createServer(app);
    realtimeHub.attach(server);
    await new Promise((resolve) => server.listen(PORT, '0.0.0.0', resolve));
  });

  after(async () => {
    realtimeHub.close();
    if (server) {
      server.closeAllConnections?.();
      await new Promise((resolve) => server.close(resolve));
    }
  });

  beforeEach(() => {
    db.clearAll();
  });

  async function req(method, path, body = null, token = null) {
    const headers = { 'Content-Type': 'application/json' };
    if (token) headers.Authorization = `Bearer ${token}`;
    const res = await fetch(`${BASE}${path}`, {
      method,
      headers,
      body: body ? JSON.stringify(body) : undefined,
    });
    const json = await res.json().catch(() => ({}));
    return { status: res.status, data: json.data ?? json, raw: json };
  }

  it('Simulates 10-member squad (5 real + 5 virtual), partial payments, concurrent merges, 5G reconnect storm, zero-sum balances, and removal guardrails', async () => {
    // 1. Create 5 real users
    const users = [];
    for (let i = 1; i <= 5; i++) {
      const g = await req('POST', '/api/auth/guest', { displayName: `Real M${i}` });
      assert.equal(g.status, 201);
      users.push(g.data);
    }

    const host = users[0];
    // 2. Host creates trip with 5 virtual members
    const tripRes = await req(
      'POST',
      '/api/trips',
      {
        name: 'Manali 10-Squad Expedition',
        emoji: '🏔️',
        currencyCode: 'INR',
        initialFriendNames: ['Virtual V1', 'Virtual V2', 'Virtual V3', 'Virtual V4', 'Virtual V5'],
      },
      host.token
    );
    assert.equal(tripRes.status, 201);
    const tripId = tripRes.data.id;
    const inviteCode = tripRes.data.inviteCode;

    // 3. Remaining 4 real users join
    for (let i = 1; i < 5; i++) {
      const j = await req('POST', '/api/trips/join', { inviteCode }, users[i].token);
      assert.ok(j.status === 200 || j.status === 201);
    }

    const fullTrip = (await req('GET', `/api/trips/${tripId}`, null, host.token)).data.trip ||
      (await req('GET', `/api/trips/${tripId}`, null, host.token)).data;
    const members = fullTrip.members;
    assert.equal(members.length, 10);

    const realMembers = members.filter((m) => !m.isVirtual);
    const virtualMembers = members.filter((m) => m.isVirtual);
    assert.equal(realMembers.length, 5);
    assert.equal(virtualMembers.length, 5);

    const m1 = realMembers.find((m) => m.displayName === 'Real M1');
    const m2 = realMembers.find((m) => m.displayName === 'Real M2');
    const m4 = realMembers.find((m) => m.displayName === 'Real M4');
    const v1 = virtualMembers.find((m) => m.displayName === 'Virtual V1');
    const v2 = virtualMembers.find((m) => m.displayName === 'Virtual V2');
    const v3 = virtualMembers.find((m) => m.displayName === 'Virtual V3');

    // 4. Add ₹10,000 equal 10-way expense with ₹3,500 advance partial payment
    const exp1Res = await req(
      'POST',
      `/api/trips/${tripId}/expenses`,
      {
        id: 'exp_chaos_hotel',
        title: 'Manali Hotel',
        amountInPaise: 1000000,
        paidById: m1.id,
        splitType: 'equal',
        splits: members.map((m) => ({ memberId: m.id, amountInPaise: 100000 })),
        isPartialPaymentEnabled: true,
        paidAmountInPaise: 350000,
        clientMutationId: 'mut_chaos_hotel_1',
      },
      host.token
    );
    assert.equal(exp1Res.status, 201);
    const createdExp1 = exp1Res.data.expense ?? exp1Res.data;
    assert.equal(createdExp1.remainingAmountInPaise, 650000);

    // 5. Record second partial installment (+₹2,500) -> ₹4,000 remaining
    const ppRes = await req(
      'POST',
      `/api/trips/${tripId}/expenses/exp_chaos_hotel/partial-payments`,
      {
        paidByMemberId: m1.id,
        amountInPaise: 250000,
        note: 'Second advance',
        clientMutationId: 'mut_chaos_pp_2',
      },
      host.token
    );
    assert.equal(ppRes.status, 201);

    // 6. 5G Reconnect Storm: 3 devices flush overlapping expense with same clientMutationId simultaneously
    const stormPayload = {
      id: 'exp_chaos_cab',
      title: 'Solang Cab',
      amountInPaise: 100000,
      paidById: m1.id,
      splitType: 'equal',
      splits: [
        { memberId: m1.id, amountInPaise: 33334 },
        { memberId: v1.id, amountInPaise: 33333 },
        { memberId: v2.id, amountInPaise: 33333 },
      ],
      clientMutationId: 'mut_chaos_cab_storm',
    };
    const stormResults = await Promise.all([
      req('POST', `/api/trips/${tripId}/expenses`, stormPayload, users[0].token),
      req('POST', `/api/trips/${tripId}/expenses`, stormPayload, users[1].token),
      req('POST', `/api/trips/${tripId}/expenses`, stormPayload, users[3].token),
    ]);
    for (const r of stormResults) {
      assert.ok(r.status === 200 || r.status === 201);
    }

    // Add Expense 3 paid by Virtual V3 (₹4,500)
    const exp3Res = await req(
      'POST',
      `/api/trips/${tripId}/expenses`,
      {
        id: 'exp_chaos_gear',
        title: 'Snow Gear',
        amountInPaise: 450000,
        paidById: v3.id,
        splitType: 'exact',
        splits: [
          { memberId: m2.id, amountInPaise: 150000 },
          { memberId: m4.id, amountInPaise: 150000 },
          { memberId: v3.id, amountInPaise: 150000 },
        ],
        clientMutationId: 'mut_chaos_gear_3',
      },
      users[3].token
    );
    assert.equal(exp3Res.status, 201);

    // 7. Merge V1 -> M2 and V3 -> M4 (and replay idempotently)
    const merge1 = await req(
      'POST',
      `/api/trips/${tripId}/members/merge`,
      { sourceMemberId: v1.id, canonicalMemberId: m2.id, operationId: 'op_merge_v1' },
      host.token
    );
    assert.equal(merge1.status, 200);
    const merge1Replay = await req(
      'POST',
      `/api/trips/${tripId}/members/merge`,
      { sourceMemberId: v1.id, canonicalMemberId: m2.id, operationId: 'op_merge_v1' },
      host.token
    );
    assert.equal(merge1Replay.status, 200);

    const merge2 = await req(
      'POST',
      `/api/trips/${tripId}/members/merge`,
      { sourceMemberId: v3.id, canonicalMemberId: m4.id, operationId: 'op_merge_v3' },
      host.token
    );
    assert.equal(merge2.status, 200);

    // 8. Verify exactly 3 expenses (zero duplicates from 5G storm) & 8 active members
    const expsRes = await req('GET', `/api/trips/${tripId}/expenses`, null, host.token);
    assert.equal(expsRes.status, 200);
    assert.equal(expsRes.data.length, 3);

    const afterTrip = (await req('GET', `/api/trips/${tripId}`, null, host.token)).data.trip ||
      (await req('GET', `/api/trips/${tripId}`, null, host.token)).data;
    const activeAfter = afterTrip.members.filter((m) => m.status !== 'merged' && !m.mergedIntoMemberId);
    assert.equal(activeAfter.length, 8);

    // 9. Verify zero-sum settlement math
    const stlRes = await req('GET', `/api/trips/${tripId}/settlements`, null, host.token);
    assert.equal(stlRes.status, 200);
    const netBalances = stlRes.data.netBalances || {};
    const totalNet = Object.values(netBalances).reduce((a, b) => a + b, 0);
    assert.equal(totalNet, 0);

    // 10. Removal guardrail: cannot remove M2 (has expense splits)
    const delFail = await req('DELETE', `/api/trips/${tripId}/members/${m2.id}`, null, host.token);
    assert.ok(delFail.status === 400 || delFail.status === 409);
  });
});
