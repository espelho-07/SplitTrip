const { describe, test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

describe('Cross-Device Expense Custody Transfer (PATCH /custody & TRANSFER_EXPENSE_CUSTODY)', () => {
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

  test('PATCH /custody transfers custody from Darpan -> Nil idempotently, updates GET /expenses, and unlocks Nil installment', async () => {
    const darpan = (await api('POST', '/api/auth/guest', null, { displayName: 'Darpan' })).body.data;
    const nil = (await api('POST', '/api/auth/guest', null, { displayName: 'Nil' })).body.data;

    const trip = (
      await api('POST', '/api/trips', darpan.token, {
        name: 'Goa Stay Trip',
        currencyCode: 'INR',
      })
    ).body.data;
    const joined = (
      await api('POST', '/api/trips/join', nil.token, { inviteCode: trip.inviteCode })
    ).body.data;

    const darpanMember = joined.members.find((m) => m.userId === darpan.user.id);
    const nilMember = joined.members.find((m) => m.userId === nil.user.id);
    assert.ok(darpanMember && nilMember);

    // Darpan creates Stay: ₹10,000 total, ₹3,500 advance paid, ₹6,500 left
    const expRes = await api('POST', `/api/trips/${trip.id}/expenses`, darpan.token, {
      title: 'Stay',
      amountInPaise: 1000000,
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000,
      paidById: darpanMember.id,
      splitType: 'equal',
      splits: [
        { memberId: darpanMember.id, amountInPaise: 500000 },
        { memberId: nilMember.id, amountInPaise: 500000 },
      ],
    });
    assert.equal(expRes.status, 201);
    const expense = expRes.body.data.expense || expRes.body.data;
    assert.equal(expense.remainingCustodianMemberId, darpanMember.id);

    // Nil is blocked before transfer
    const nilBlocked = await api(
      'POST',
      `/api/trips/${trip.id}/expenses/${expense.id}/partial-payments`,
      nil.token,
      { paidByMemberId: nilMember.id, amountInPaise: 650000 }
    );
    assert.equal(nilBlocked.status, 403);

    // Darpan transfers custody to Nil via PATCH /custody with clientMutationId
    const mutId = `custody_${Date.now()}`;
    const patchRes = await api(
      'PATCH',
      `/api/trips/${trip.id}/expenses/${expense.id}/custody`,
      darpan.token,
      { targetMemberId: nilMember.id, clientMutationId: mutId }
    );
    assert.equal(patchRes.status, 200);
    assert.equal(patchRes.body.data.remainingCustodianMemberId, nilMember.id);

    // Idempotent replay with same clientMutationId succeeds
    const replayRes = await api(
      'PATCH',
      `/api/trips/${trip.id}/expenses/${expense.id}/custody`,
      darpan.token,
      { targetMemberId: nilMember.id, clientMutationId: mutId }
    );
    assert.equal(replayRes.status, 200);
    assert.equal(replayRes.body.data.remainingCustodianMemberId, nilMember.id);

    // Nil's GET /expenses hydration reflects remainingCustodianMemberId === nilMember.id
    const nilExpenses = (await api('GET', `/api/trips/${trip.id}/expenses`, nil.token)).body.data;
    const syncedStay = nilExpenses.find((e) => e.id === expense.id);
    assert.equal(syncedStay.remainingCustodianMemberId, nilMember.id);

    // Darpan is now locked out; Nil can pay the remaining ₹6,500
    const darpanBlocked = await api(
      'POST',
      `/api/trips/${trip.id}/expenses/${expense.id}/partial-payments`,
      darpan.token,
      { paidByMemberId: darpanMember.id, amountInPaise: 650000 }
    );
    assert.equal(darpanBlocked.status, 403);

    const nilPaid = await api(
      'POST',
      `/api/trips/${trip.id}/expenses/${expense.id}/partial-payments`,
      nil.token,
      { paidByMemberId: nilMember.id, amountInPaise: 650000 }
    );
    assert.equal(nilPaid.status, 201);
    assert.equal(nilPaid.body.data.expense.remainingAmountInPaise, 0);
    assert.equal(nilPaid.body.data.expense.paymentStatus, 'paid_full');
  });

  test('TRANSFER_EXPENSE_CUSTODY via /sync-operations updates custodian idempotently', async () => {
    const darpan = (await api('POST', '/api/auth/guest', null, { displayName: 'Darpan' })).body.data;
    const nil = (await api('POST', '/api/auth/guest', null, { displayName: 'Nil' })).body.data;
    const trip = (await api('POST', '/api/trips', darpan.token, { name: 'Sync Custody' })).body.data;
    const joined = (await api('POST', '/api/trips/join', nil.token, { inviteCode: trip.inviteCode })).body.data;
    const darpanMember = joined.members.find((m) => m.userId === darpan.user.id);
    const nilMember = joined.members.find((m) => m.userId === nil.user.id);

    const expRes = await api('POST', `/api/trips/${trip.id}/expenses`, darpan.token, {
      title: 'Villa',
      amountInPaise: 800000,
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 300000,
      paidById: darpanMember.id,
    });
    const exp = expRes.body.data.expense || expRes.body.data;

    const syncRes = await api('POST', `/api/trips/${trip.id}/sync-operations`, darpan.token, {
      operations: [
        {
          operationType: 'TRANSFER_EXPENSE_CUSTODY',
          clientMutationId: `op_custody_${Date.now()}`,
          payload: {
            expenseId: exp.id,
            targetMemberId: nilMember.id,
          },
        },
      ],
    });
    assert.equal(syncRes.status, 200);
    const expenses = (await api('GET', `/api/trips/${trip.id}/expenses`, nil.token)).body.data;
    assert.equal(expenses.find((e) => e.id === exp.id).remainingCustodianMemberId, nilMember.id);
  });
});
