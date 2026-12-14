const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');
const authService = require('../src/services/auth_service');
const tripService = require('../src/services/trip_service');
const expenseService = require('../src/services/expense_service');
const settlementService = require('../src/services/settlement_service');
const notificationService = require('../src/services/notification_service');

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

describe('Background Push Token Route & Trip Mutation Notifications', () => {
  beforeEach(() => {
    db.clearAll();
  });

  test('1. PATCH /api/users/me/push-token registers & isolates device FCM tokens across accounts', async () => {
    const { user: u1, token: t1 } = authService.createGuest({ displayName: 'Darpan' });
    const { user: u2, token: t2 } = authService.createGuest({ displayName: 'Meet' });

    await withServer(async (baseUrl) => {
      const res1 = await fetch(`${baseUrl}/api/users/me/push-token`, {
        method: 'PATCH',
        headers: {
          Authorization: `Bearer ${t1}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          token: 'fcm_tok_shared_device',
          deviceId: 'dev_pixel',
          platform: 'android',
        }),
      });
      assert.equal(res1.status, 200);
      assert.equal((await res1.json()).data.registered, true);
      assert.equal(db.find('user_fcm_tokens', (r) => r.userId === u1.id && !r.deleted).length, 1);

      // Account switch on same device unbinds u1's token cleanly
      const res2 = await fetch(`${baseUrl}/api/users/me/push-token`, {
        method: 'PATCH',
        headers: {
          Authorization: `Bearer ${t2}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          token: 'fcm_tok_shared_device',
          deviceId: 'dev_pixel',
          platform: 'android',
        }),
      });
      assert.equal(res2.status, 200);
      assert.equal(db.find('user_fcm_tokens', (r) => r.userId === u1.id && !r.deleted).length, 0);
      assert.equal(db.find('user_fcm_tokens', (r) => r.userId === u2.id && !r.deleted).length, 1);
    });
  });

  test('2. Expense & settlement mutations notify all active trip members except the actor', () => {
    const { user: darpan } = authService.createGuest({ displayName: 'Darpan' });
    const { user: meet } = authService.createGuest({ displayName: 'Meet' });
    const { user: rushi } = authService.createGuest({ displayName: 'Rushi' });

    const trip = tripService.createTrip(darpan, { name: 'Push Trip' });
    const joined1 = tripService.joinTripByCode(meet, trip.inviteCode);
    const joined2 = tripService.joinTripByCode(rushi, trip.inviteCode);

    const mDarpan = joined2.members.find((m) => m.userId === darpan.id);
    const mMeet = joined2.members.find((m) => m.userId === meet.id);
    const mRushi = joined2.members.find((m) => m.userId === rushi.id);

    expenseService.createExpense(darpan, trip.id, {
      title: 'Dinner',
      amountInPaise: 30000,
      paidById: mDarpan.id,
      splitType: 'equal',
      splits: [
        { memberId: mDarpan.id, amountInPaise: 10000 },
        { memberId: mMeet.id, amountInPaise: 10000 },
        { memberId: mRushi.id, amountInPaise: 10000 },
      ],
    });

    // Meet and Rushi received EXPENSE_CREATED; actor Darpan did not
    assert.ok(notificationService.getNotificationsForUser(meet.id).some((n) => n.type === 'EXPENSE_CREATED'));
    assert.ok(notificationService.getNotificationsForUser(rushi.id).some((n) => n.type === 'EXPENSE_CREATED'));
    assert.equal(notificationService.getNotificationsForUser(darpan.id).some((n) => n.type === 'EXPENSE_CREATED'), false);

    // Settlement triggers notification to receiver Darpan
    settlementService.recordSettlement(meet, trip.id, {
      fromMemberId: mMeet.id,
      toMemberId: mDarpan.id,
      amountInPaise: 10000,
      status: 'marked_paid',
    });
    assert.ok(
      notificationService.getNotificationsForUser(darpan.id).some((n) => n.type === 'PAYMENT_CONFIRMATION_REQUIRED')
    );
  });
});
