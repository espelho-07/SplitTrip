const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');
const authService = require('../src/services/auth_service');
const tripService = require('../src/services/trip_service');
const expenseService = require('../src/services/expense_service');

async function withServer(fn) {
  const server = http.createServer(app);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address();
  const baseUrl = `http://127.0.0.1:${addr.port}`;
  try {
    await fn(baseUrl);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
}

describe('Release Update & Multi-Skill Security Audit (Cross-Trip IDOR, Invite Normalization & Member Name Preservation)', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. Cross-trip IDOR: User C blocked (403) from reading/modifying Trip A expenses, custody, or virtual members', async () => {
    const { user: userA } = authService.createGuest({ displayName: 'Darpan' });
    const { user: userC, token: tokenC } = authService.createGuest({ displayName: 'Attacker' });

    const trip = tripService.createTrip(userA, { name: 'Trip A' });
    const mA = trip.members.find((m) => m.userId === userA.id);
    const { expense } = expenseService.createExpense(userA, trip.id, {
      title: 'Stay',
      amountInPaise: 1000000,
      paidById: mA.id,
      splitType: 'equal',
      isPartialPaymentEnabled: true,
      paidAmountInPaise: 350000,
      splits: [{ memberId: mA.id, amountInPaise: 1000000 }],
    });

    await withServer(async (baseUrl) => {
      const readRes = await fetch(`${baseUrl}/api/trips/${trip.id}`, {
        headers: { Authorization: `Bearer ${tokenC}` },
      });
      assert.equal(readRes.status, 403);

      const expRes = await fetch(`${baseUrl}/api/trips/${trip.id}/expenses`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${tokenC}`,
        },
        body: JSON.stringify({
          title: 'Injected',
          amountInPaise: 5000,
          paidById: mA.id,
          splitType: 'equal',
          splits: [{ memberId: mA.id, amountInPaise: 5000 }],
        }),
      });
      assert.equal(expRes.status, 403);

      const custodyRes = await fetch(
        `${baseUrl}/api/trips/${trip.id}/expenses/${expense.id}/custody`,
        {
          method: 'PATCH',
          headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${tokenC}`,
          },
          body: JSON.stringify({ newCustodianMemberId: 'mbr_fake' }),
        }
      );
      assert.equal(custodyRes.status, 403);

      const virtualRes = await fetch(`${baseUrl}/api/trips/${trip.id}/members`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${tokenC}`,
        },
        body: JSON.stringify({ displayName: 'Phantom', isVirtual: true }),
      });
      assert.equal(virtualRes.status, 403);
    });
  });

  test('2. Legacy invite code " xk6png " & Member <hex> name preservation after leave', async () => {
    const { user: host, token: hostToken } = authService.createGuest({ displayName: 'Darpan' });
    const { user: nilUser } = authService.createGuest({ displayName: 'Nil' });

    const trip = tripService.createTrip(host, { name: 'Goa', inviteCode: 'XK6PNG' });
    tripService.joinTripByCode(nilUser, 'XK6PNG');
    tripService.leaveTrip(trip.id, nilUser.id);

    await withServer(async (baseUrl) => {
      const previewRes = await fetch(`${baseUrl}/api/trips/code/${encodeURIComponent(' xk6png ')}`, {
        headers: { Authorization: `Bearer ${hostToken}` },
      });
      assert.equal(previewRes.status, 200);
      const body = await previewRes.json();
      assert.equal(body.data.inviteCode, 'XK6PNG');
      const nilMember = body.data.unclaimedMembers.find((m) => m.displayName === 'Nil');
      assert.ok(nilMember);
      assert.equal(nilMember.isVirtual, true);
    });
  });
});
