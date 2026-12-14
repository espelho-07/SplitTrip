'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');
const authService = require('../src/services/auth_service');
const tripService = require('../src/services/trip_service');
const expenseService = require('../src/services/expense_service');
const settlementService = require('../src/services/settlement_service');
const pushNotificationService = require('../src/services/push_notification_service');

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

test('Settlement confirmation deduplication & 10-minute manual Resend Alert cooldown', async () => {
  db.clearAll();
  const sentPushes = [];
  const mockAdmin = {
    messaging: () => ({
      sendEachForMulticast: async (msg) => {
        sentPushes.push(msg);
        return {
          successCount: msg.tokens.length,
          failureCount: 0,
          responses: msg.tokens.map(() => ({ success: true })),
        };
      },
    }),
  };
  pushNotificationService._setAdminForTesting(mockAdmin, true);

  try {
    const { user: darpan, token: darpanToken } = authService.createGuest({ displayName: 'Darpan' });
    const { user: meet } = authService.createGuest({ displayName: 'Meet' });

    const now = new Date().toISOString();
    db.insert('user_fcm_tokens', {
      id: 'tok_meet',
      userId: meet.id,
      token: 'fcm_meet_device',
      deviceId: 'dev_meet',
      platform: 'android',
      deleted: false,
      createdAt: now,
    });

    const trip = tripService.createTrip(darpan, { name: 'Goa Squad', currencyCode: 'INR' });
    tripService.joinTripByCode(meet, trip.inviteCode);

    const enriched = tripService.getTripById(trip.id, darpan.id);
    const mDarpan = enriched.members.find((m) => m.userId === darpan.id);
    const mMeet = enriched.members.find((m) => m.userId === meet.id);

    // Meet pays ₹1000 split equally -> Darpan owes Meet ₹500
    expenseService.createExpense(meet, trip.id, {
      title: 'Cab',
      amountInPaise: 100000,
      paidById: mMeet.id,
      splitType: 'equal',
    });

    // 1. Darpan records settlement with idempotent clientMutationId twice -> only 1 notification
    sentPushes.length = 0;
    const stlRes1 = settlementService.recordSettlement(darpan, trip.id, {
      fromMemberId: mDarpan.id,
      toMemberId: mMeet.id,
      amountInPaise: 50000,
      status: 'marked_paid',
      clientMutationId: 'mut_stl_once',
    });
    const stlRes2 = settlementService.recordSettlement(darpan, trip.id, {
      fromMemberId: mDarpan.id,
      toMemberId: mMeet.id,
      amountInPaise: 50000,
      status: 'marked_paid',
      clientMutationId: 'mut_stl_once',
    });
    assert.equal(stlRes2.idempotentReplay, true);
    const confirmNotifs = db.find(
      'notifications',
      (n) => n.recipientUserId === meet.id && n.settlementId === stlRes1.settlement.id && n.type === 'PAYMENT_CONFIRMATION_REQUIRED'
    );
    assert.equal(confirmNotifs.length, 1);

    // 2. Calling resend-alert before 10m returns 429 ALERT_COOLDOWN_ACTIVE
    await withServer(async (baseUrl) => {
      const earlyRes = await fetch(
        `${baseUrl}/api/trips/${trip.id}/settlements/${stlRes1.settlement.id}/resend-alert`,
        {
          method: 'POST',
          headers: { Authorization: `Bearer ${darpanToken}` },
        }
      );
      assert.equal(earlyRes.status, 429);

      // 3. Backdate lastAlertSentAt to 11 minutes ago -> resend-alert succeeds (200 OK)
      const elevenMinsAgo = new Date(Date.now() - 11 * 60 * 1000).toISOString();
      db.update('settlements', stlRes1.settlement.id, { lastAlertSentAt: elevenMinsAgo });

      sentPushes.length = 0;
      const okRes = await fetch(
        `${baseUrl}/api/trips/${trip.id}/settlements/${stlRes1.settlement.id}/resend-alert`,
        {
          method: 'POST',
          headers: { Authorization: `Bearer ${darpanToken}` },
        }
      );
      assert.equal(okRes.status, 200);
      await new Promise((r) => setTimeout(r, 20));
      assert.equal(sentPushes.length, 1);
      assert.equal(sentPushes[0].notification.title, 'Payment confirmation reminder');

      // 4. Immediate second resend within 10 minutes is rejected with 429
      const repeatRes = await fetch(
        `${baseUrl}/api/trips/${trip.id}/settlements/${stlRes1.settlement.id}/resend-alert`,
        {
          method: 'POST',
          headers: { Authorization: `Bearer ${darpanToken}` },
        }
      );
      assert.equal(repeatRes.status, 429);
    });
  } finally {
    pushNotificationService._setAdminForTesting(null, false);
    db.clearAll();
  }
});
