'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const os = require('os');

const { db } = require('../src/db/database');
const pushNotificationService = require('../src/services/push_notification_service');
const notificationService = require('../src/services/notification_service');
const tripService = require('../src/services/trip_service');
const expenseService = require('../src/services/expense_service');
const settlementService = require('../src/services/settlement_service');

function setupTestData() {
  db.clearAll();

  const now = new Date().toISOString();
  db.insert('users', { id: 'u_darpan', displayName: 'Darpan', kithId: 'KITH-DARP-0001', createdAt: now });
  db.insert('users', { id: 'u_meet', displayName: 'Meet', kithId: 'KITH-MEET-0002', createdAt: now });
  db.insert('users', { id: 'u_rushi', displayName: 'Rushi', kithId: 'KITH-RUSH-0003', createdAt: now });

  db.insert('user_fcm_tokens', {
    id: 'tok_darpan',
    userId: 'u_darpan',
    token: 'fcm_tok_darpan_1',
    deviceId: 'dev_1',
    platform: 'android',
    deleted: false,
    createdAt: now,
  });
  db.insert('user_fcm_tokens', {
    id: 'tok_meet',
    userId: 'u_meet',
    token: 'fcm_tok_meet_1',
    deviceId: 'dev_2',
    platform: 'android',
    deleted: false,
    createdAt: now,
  });
  db.insert('user_fcm_tokens', {
    id: 'tok_rushi',
    userId: 'u_rushi',
    token: 'fcm_tok_rushi_1',
    deviceId: 'dev_3',
    platform: 'android',
    deleted: false,
    createdAt: now,
  });

  db.insert('trips', {
    id: 'trip_goa',
    name: 'Goa Squad',
    creatorId: 'u_darpan',
    hostId: 'u_darpan',
    inviteCode: 'GOA123',
    lifecycleState: 'active',
    revision: 1,
    createdAt: now,
    updatedAt: now,
  });

  // Active real members: Darpan, Meet
  db.insert('trip_members', {
    id: 'm_darpan',
    tripId: 'trip_goa',
    userId: 'u_darpan',
    displayName: 'Darpan',
    role: 'creator',
    isVirtual: false,
    isClaimed: true,
    status: 'active',
    joinedAt: now,
  });
  db.insert('trip_members', {
    id: 'm_meet',
    tripId: 'trip_goa',
    userId: 'u_meet',
    displayName: 'Meet',
    role: 'member',
    isVirtual: false,
    isClaimed: true,
    status: 'active',
    joinedAt: now,
  });
  // Virtual member: Yash
  db.insert('trip_members', {
    id: 'm_yash_virtual',
    tripId: 'trip_goa',
    userId: null,
    displayName: 'Yash',
    role: 'member',
    isVirtual: true,
    isVirtualMember: true,
    isClaimed: false,
    status: 'unclaimed',
    joinedAt: now,
  });
  // Departed member converted to virtual: Rushi
  db.insert('trip_members', {
    id: 'm_rushi_left',
    tripId: 'trip_goa',
    userId: null,
    displayName: 'Rushi',
    role: 'member',
    isVirtual: true,
    isVirtualMember: true,
    isClaimed: false,
    status: 'VIRTUAL_CONVERTED',
    joinedAt: now,
  });

  return null;
}

test('FCM push dispatches dual notification+data payload to active real members only (0 to actor/virtual/departed) and prunes dead tokens', async () => {
  setupTestData();
  const sentMessages = [];
  let failUnregistered = false;

  const mockAdmin = {
    messaging: () => ({
      sendEachForMulticast: async (message) => {
        sentMessages.push(message);
        if (failUnregistered) {
          return {
            successCount: 0,
            failureCount: 1,
            responses: [
              {
                success: false,
                error: { code: 'messaging/registration-token-not-registered' },
              },
            ],
          };
        }
        return {
          successCount: message.tokens.length,
          failureCount: 0,
          responses: message.tokens.map(() => ({ success: true })),
        };
      },
    }),
  };

  pushNotificationService._setAdminForTesting(mockAdmin, true);

  try {
    // 1. Add expense by Darpan -> should push ONLY to Meet (not Darpan, not Yash virtual, not Rushi departed)
    const expRes = expenseService.createExpense(
      { id: 'u_darpan', displayName: 'Darpan' },
      'trip_goa',
      {
        title: 'Dinner',
        amountInPaise: 120000,
        paidById: 'm_darpan',
        splitType: 'equal',
      }
    );
    assert.ok(expRes.expense);

    await new Promise((r) => setTimeout(r, 20));
    assert.equal(sentMessages.length, 1);
    assert.deepEqual(sentMessages[0].tokens, ['fcm_tok_meet_1']);
    assert.equal(sentMessages[0].notification.title, 'New expense added');
    assert.equal(sentMessages[0].data.tripId, 'trip_goa');
    assert.equal(sentMessages[0].data.click_action, 'FLUTTER_NOTIFICATION_CLICK');

    // 2. Confirm settlement (Meet paid Darpan -> Darpan confirms -> Meet receives FCM push)
    sentMessages.length = 0;
    const now = new Date().toISOString();
    db.insert('settlements', {
      id: 'settle_1',
      tripId: 'trip_goa',
      fromMemberId: 'm_meet',
      toMemberId: 'm_darpan',
      amountInPaise: 60000,
      status: 'marked_paid',
      isSettled: false,
      createdAt: now,
      markedPaidAt: now,
    });
    settlementService.confirmSettlement(
      { id: 'u_darpan', displayName: 'Darpan' },
      'trip_goa',
      'settle_1'
    );
    await new Promise((r) => setTimeout(r, 20));
    assert.equal(sentMessages.length, 1);
    assert.deepEqual(sentMessages[0].tokens, ['fcm_tok_meet_1']);
    assert.equal(sentMessages[0].data.settlementId, 'settle_1');
    assert.equal(sentMessages[0].data.click_action, 'FLUTTER_NOTIFICATION_CLICK');

    // 3. Reopen request on deleted trip -> Creator (Darpan) receives FCM push
    sentMessages.length = 0;
    db.update('trips', 'trip_goa', { lifecycleState: 'completed', isDeletedByCreator: true });
    await notificationService.notifyTripReopeningRequested({
      trip: db.get('trips', 'trip_goa'),
      actor: { id: 'u_meet', displayName: 'Meet' },
      reasonCategory: 'deleted_by_creator',
      request: { id: 'req_1' },
      isDeletedTrip: true,
    });
    await new Promise((r) => setTimeout(r, 20));
    assert.equal(sentMessages.length, 1);
    assert.deepEqual(sentMessages[0].tokens, ['fcm_tok_darpan_1']);
    assert.equal(sentMessages[0].notification.title, 'Reopen Request');

    // 4. Stale token cleanup on messaging/registration-token-not-registered
    failUnregistered = true;
    await pushNotificationService.sendToUser(db, 'u_meet', {
      title: 'Test',
      body: 'Prune stale token',
      data: { type: 'trip_updated', tripId: 'trip_goa' },
    });
    const meetTokenRecord = db.get('user_fcm_tokens', 'tok_meet');
    assert.equal(meetTokenRecord.deleted, true);
  } finally {
    pushNotificationService._setAdminForTesting(null, false);
    db.clearAll();
  }
});
