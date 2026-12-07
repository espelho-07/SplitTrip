const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

let server;
let baseUrl;

async function req(method, path, token, body) {
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const text = await res.text();
  let json = {};
  try {
    json = JSON.parse(text);
  } catch (_) {}
  return { status: res.status, body: json };
}

test.describe('Advance Payment Custody & Transfer API', () => {
  test.before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    baseUrl = `http://127.0.0.1:${server.address().port}`;
  });

  test.after(async () => {
    if (server) {
      await new Promise((resolve) => server.close(resolve));
    }
  });

  test('Enforces remainingCustodianMemberId on partial payments and allows custodian transfer', async () => {
    const x = (await req('POST', '/api/auth/guest', null, { displayName: 'Alex' })).body.data;
    const y = (await req('POST', '/api/auth/guest', null, { displayName: 'Yash' })).body.data;

    const trip = (
      await req('POST', '/api/trips', x.token, {
        name: 'Custody Trip',
        currencyCode: 'INR',
      })
    ).body.data;

    const joined = (
      await req('POST', '/api/trips/join', y.token, {
        inviteCode: trip.inviteCode,
      })
    ).body.data;

    const mX = joined.members.find((m) => m.userId === x.user.id);
    const mY = joined.members.find((m) => m.userId === y.user.id);

    // X creates ₹8,000 bill with ₹7,500 advance -> X is default custodian
    const expRes = await req('POST', `/api/trips/${trip.id}/expenses`, x.token, {
      title: 'Hotel Stay',
      amountInPaise: 800000,
      paidById: mX.id,
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 750000,
      splits: [
        { memberId: mX.id, amountInPaise: 400000 },
        { memberId: mY.id, amountInPaise: 400000 },
      ],
    });
    assert.equal(expRes.status, 201);
    const exp = expRes.body.data.expense;
    assert.equal(exp.remainingCustodianMemberId, mX.id);

    // Y cannot record remaining ₹500 while X is custodian (403 CUSTODY_FORBIDDEN)
    const yBlocked = await req(
      'POST',
      `/api/trips/${trip.id}/expenses/${exp.id}/partial-payments`,
      y.token,
      { paidByMemberId: mY.id, amountInPaise: 50000 }
    );
    assert.equal(yBlocked.status, 403);
    assert.equal(yBlocked.body.error?.code, 'CUSTODY_FORBIDDEN');

    // X transfers custody to Y
    const xfer = await req(
      'POST',
      `/api/trips/${trip.id}/expenses/${exp.id}/transfer-custody`,
      x.token,
      { newCustodianMemberId: mY.id }
    );
    assert.equal(xfer.status, 200);
    assert.equal(xfer.body.data.remainingCustodianMemberId, mY.id);

    // X is now blocked; Y records final ₹500
    const xBlocked = await req(
      'POST',
      `/api/trips/${trip.id}/expenses/${exp.id}/partial-payments`,
      x.token,
      { paidByMemberId: mX.id, amountInPaise: 50000 }
    );
    assert.equal(xBlocked.status, 403);

    const yPaid = await req(
      'POST',
      `/api/trips/${trip.id}/expenses/${exp.id}/partial-payments`,
      y.token,
      { paidByMemberId: mY.id, amountInPaise: 50000 }
    );
    assert.equal(yPaid.status, 201);
    assert.equal(yPaid.body.data.expense.remainingAmountInPaise, 0);
    assert.equal(yPaid.body.data.expense.paymentStatus, 'paid_full');
  });
});
