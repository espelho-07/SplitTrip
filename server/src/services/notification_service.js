'use strict';

const { db } = require('../db/database');
const crypto = require('crypto');
const AppError = require('../middleware/error_handler').AppError;

class NotificationService {
  _isEligibleNotificationRecipient(m, excludeUserId = null) {
    if (!m || m.isMerged || m.status === 'merged') return false;
    if (!m.userId || typeof m.userId !== 'string') return false;
    if (m.userId.startsWith('unclaimed_') || m.userId.startsWith('virtual_')) return false;
    if (excludeUserId && m.userId === excludeUserId) return false;
    if (m.isVirtual === true || m.isVirtualMember === true) return false;
    if (m.isClaimed === false) return false;
    if (
      m.status === 'unclaimed' ||
      m.status === 'left_virtual' ||
      m.status === 'VIRTUAL_CONVERTED'
    ) {
      return false;
    }
    return true;
  }

  _getActiveNonVirtualMemberUserIds(tripId, excludeUserId = null) {
    const members = db.find(
      'trip_members',
      (m) => m.tripId === tripId && !m.isMerged && m.status !== 'merged'
    );
    const recipientUserIds = new Set();
    for (const m of members) {
      if (this._isEligibleNotificationRecipient(m, excludeUserId)) {
        recipientUserIds.add(m.userId);
      }
    }
    return recipientUserIds;
  }

  _isActiveTripRecipient(tripId, recipientUserId) {
    if (!tripId || !recipientUserId) return true;
    const member = db.findOne(
      'trip_members',
      (m) => m.tripId === tripId && m.userId === recipientUserId && !m.isMerged && m.status !== 'merged'
    );
    return this._isEligibleNotificationRecipient(member);
  }

  /**
   * Creates a persistent notification for a specific recipient user.
   */
  createNotification({
    recipientUserId,
    actorUserId = null,
    actorName = 'Member',
    tripId = null,
    tripName = null,
    paymentId = null,
    settlementId = null,
    expenseId = null,
    type = 'PAYMENT_CONFIRMATION_REQUIRED',
    title = 'Notification',
    body = '',
    amountInPaise = 0,
    currencyCode = 'INR',
    route = null,
    idempotencyKey = null,
    metadata = {},
  }) {
    if (!recipientUserId) {
      console.warn('[NotificationService] createNotification skipped: missing recipientUserId');
      return null;
    }

    if (idempotencyKey) {
      const existing = db.findOne(
        'notifications',
        (n) =>
          n.recipientUserId === recipientUserId &&
          n.idempotencyKey === idempotencyKey &&
          !n.deleted
      );
      if (existing) {
        return existing;
      }
    }

    if (tripId && !this._isActiveTripRecipient(tripId, recipientUserId)) {
      console.info(
        `[NotificationService] createNotification skipped: recipient=${recipientUserId} is no longer an active non-virtual member of trip=${tripId}`
      );
      return null;
    }

    const now = new Date().toISOString();
    const id = 'notif_' + crypto.randomUUID().replace(/-/g, '').substring(0, 12);

    const record = {
      id,
      recipientUserId,
      actorUserId,
      actorName,
      tripId,
      tripName,
      paymentId: paymentId || settlementId,
      settlementId: settlementId || paymentId,
      expenseId,
      type,
      title,
      body,
      description: body,
      amountInPaise,
      route: route || (tripId ? `/trip/${tripId}${expenseId ? `?expenseId=${expenseId}` : (settlementId ? `?settlementId=${settlementId}` : '')}` : '/notifications'),
      status: 'UNREAD', // 'UNREAD' | 'READ' | 'RESOLVED'
      isRead: false,
      idempotencyKey: idempotencyKey || null,
      metadata,
      createdAt: now,
      updatedAt: now,
      resolvedAt: null,
    };

    db.insert('notifications', record);
    console.info(`[NotificationService] NOTIFICATION CREATED: id=${id}, recipient=${recipientUserId}, type=${type}`);

    try {
      const { realtimeHub } = require('../realtime/websocket_hub');
      if (realtimeHub) {
        realtimeHub.broadcastToUser(recipientUserId, 'notification_created', record);
      }
    } catch (_) {}

    return record;
  }

  /**
   * Dispatches notifications and push alerts for a newly created expense.
   */
  async notifyExpenseCreated({ actor, trip, expense, authMember, realtimeHub = null }) {
    if (!trip || !expense || !actor) return;

    const pushService = require('./push_notification_service');
    const formattedAmt = '₹' + (expense.amountInPaise / 100).toLocaleString('en-IN', { maximumFractionDigits: 2 });
    const actorName = authMember?.displayName || actor.displayName || 'A member';
    const tripName = trip.name || 'Trip';

    // 1. Resolve eligible active non-virtual members of the trip, excluding the actor
    const recipientUserIds = this._getActiveNonVirtualMemberUserIds(trip.id, actor.id);

    console.info(`[NotificationService] EXPENSE CREATED DISPATCH: trip=${trip.id}, expense=${expense.id}, recipients=${recipientUserIds.size}`);

    for (const recipientUserId of recipientUserIds) {
      // Idempotency check: verify notification not already created for this expense and recipient
      const existing = db.findOne('notifications', (n) => 
        n.recipientUserId === recipientUserId && 
        n.expenseId === expense.id && 
        n.type === 'EXPENSE_CREATED' && 
        !n.deleted
      );
      if (existing) continue;

      const title = 'New expense added';
      const body = `${actorName} added ${formattedAmt} to ${tripName}.`;
      const route = `/trip/${trip.id}?expenseId=${expense.id}`;

      // Persist in database notifications table
      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        expenseId: expense.id,
        type: 'EXPENSE_CREATED',
        title,
        body,
        amountInPaise: expense.amountInPaise,
        route,
        metadata: {
          expenseTitle: expense.title,
          category: expense.category,
        },
      });

      // Dispatch FCM Push Notification for background/terminated devices
      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'expense_created',
          tripId: trip.id,
          tripName,
          expenseId: expense.id,
          actorUserId: actor.id,
          actorName,
          amountInPaise: String(expense.amountInPaise),
          route,
          channelId: 'kith_expenses',
        },
      });
    }
  }

  /**
   * Dispatches notifications and push alerts for an edited expense.
   */
  async notifyExpenseUpdated({ actor, trip, oldExpense, newExpense, authMember, realtimeHub = null }) {
    if (!trip || !newExpense || !actor) return;

    const pushService = require('./push_notification_service');
    const oldAmt = '₹' + (oldExpense.amountInPaise / 100).toLocaleString('en-IN', { maximumFractionDigits: 2 });
    const newAmt = '₹' + (newExpense.amountInPaise / 100).toLocaleString('en-IN', { maximumFractionDigits: 2 });
    const actorName = authMember?.displayName || actor.displayName || 'A member';
    const tripName = trip.name || 'Trip';

    const recipientUserIds = this._getActiveNonVirtualMemberUserIds(trip.id, actor.id);

    console.info(`[NotificationService] EXPENSE UPDATED DISPATCH: trip=${trip.id}, expense=${newExpense.id}, recipients=${recipientUserIds.size}`);

    for (const recipientUserId of recipientUserIds) {
      const title = 'Expense updated';
      let body;
      if (oldExpense.amountInPaise !== newExpense.amountInPaise) {
        body = `${actorName} updated ${newExpense.title} from ${oldAmt} to ${newAmt}.`;
      } else {
        body = `${actorName} updated "${newExpense.title}" in ${tripName}.`;
      }
      const route = `/trip/${trip.id}?expenseId=${newExpense.id}`;

      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        expenseId: newExpense.id,
        type: 'EXPENSE_UPDATED',
        title,
        body,
        amountInPaise: newExpense.amountInPaise,
        route,
        metadata: {
          expenseTitle: newExpense.title,
          oldAmountInPaise: oldExpense.amountInPaise,
          newAmountInPaise: newExpense.amountInPaise,
        },
      });

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'expense_updated',
          tripId: trip.id,
          tripName,
          expenseId: newExpense.id,
          actorUserId: actor.id,
          actorName,
          amountInPaise: String(newExpense.amountInPaise),
          route,
          channelId: 'kith_expenses',
        },
      });
    }
  }

  /**
   * Dispatches notifications and push alerts for a deleted expense.
   */
  async notifyExpenseDeleted({ actor, trip, expense, authMember, realtimeHub = null }) {
    if (!trip || !expense || !actor) return;

    const pushService = require('./push_notification_service');
    const formattedAmt = '₹' + (expense.amountInPaise / 100).toLocaleString('en-IN', { maximumFractionDigits: 2 });
    const actorName = authMember?.displayName || actor.displayName || 'A member';
    const tripName = trip.name || 'Trip';

    const recipientUserIds = this._getActiveNonVirtualMemberUserIds(trip.id, actor.id);

    console.info(`[NotificationService] EXPENSE DELETED DISPATCH: trip=${trip.id}, expense=${expense.id}, recipients=${recipientUserIds.size}`);

    for (const recipientUserId of recipientUserIds) {
      const title = 'Expense removed';
      const body = `${actorName} removed the ${formattedAmt} "${expense.title}" expense.`;
      const route = `/trip/${trip.id}`; // Navigates to trip overview, not broken deleted expense detail

      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        expenseId: expense.id,
        type: 'EXPENSE_DELETED',
        title,
        body,
        amountInPaise: expense.amountInPaise,
        route,
        metadata: {
          expenseTitle: expense.title,
        },
      });

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'expense_deleted',
          tripId: trip.id,
          tripName,
          expenseId: expense.id,
          actorUserId: actor.id,
          actorName,
          amountInPaise: String(expense.amountInPaise),
          route,
          channelId: 'kith_activity',
        },
      });
    }
  }

  /**
   * Dispatches notifications and push alerts when a member joins a trip.
   */
  async notifyMemberJoined({ trip, member, actor, realtimeHub = null }) {
    if (!trip || !member || !actor) return;

    const pushService = require('./push_notification_service');
    const actorName = member.displayName || actor.displayName || 'A new member';
    const tripName = trip.name || 'Trip';

    // 1. Resolve eligible active non-virtual members of the trip, excluding the newly joined user
    const recipientUserIds = this._getActiveNonVirtualMemberUserIds(trip.id, actor.id);

    console.info(`[NotificationService] MEMBER JOINED DISPATCH: trip=${trip.id}, member=${member.id}, recipients=${recipientUserIds.size}`);

    for (const recipientUserId of recipientUserIds) {
      const existing = db.findOne('notifications', (n) =>
        n.recipientUserId === recipientUserId &&
        n.tripId === trip.id &&
        n.actorUserId === actor.id &&
        n.type === 'MEMBER_JOINED' &&
        !n.deleted
      );
      if (existing) continue;

      const title = 'Member joined trip';
      const body = `${actorName} joined "${tripName}".`;
      const route = `/trip/${trip.id}/members`;

      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        type: 'MEMBER_JOINED',
        title,
        body,
        route,
        metadata: {
          memberId: member.id,
          tripId: trip.id,
        },
      });

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'member_joined',
          tripId: trip.id,
          tripName,
          actorUserId: actor.id,
          actorName,
          route,
          channelId: 'kith_activity',
        },
      });
    }
  }

  /**
   * Dispatches notifications and push alerts when a trip is completed / settled.
   */
  async notifyTripCompleted({ trip, actor, realtimeHub = null }) {
    if (!trip || !actor) return;

    const pushService = require('./push_notification_service');
    const actorName = actor.displayName || 'Creator';
    const tripName = trip.name || 'Trip';

    const recipientUserIds = this._getActiveNonVirtualMemberUserIds(trip.id, actor.id);

    console.info(`[NotificationService] TRIP COMPLETED DISPATCH: trip=${trip.id}, recipients=${recipientUserIds.size}`);

    for (const recipientUserId of recipientUserIds) {
      const title = 'Trip completed 🎉';
      const body = `"${tripName}" was marked completed by ${actorName}.`;
      const route = `/trip/${trip.id}`;

      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        type: 'TRIP_COMPLETED',
        title,
        body,
        route,
        metadata: {
          tripId: trip.id,
        },
      });

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'trip_completed',
          tripId: trip.id,
          tripName,
          actorUserId: actor.id,
          actorName,
          route,
          channelId: 'kith_activity',
        },
      });
    }
  }

  /**
   * Dispatches notifications and push alerts when a trip completion consent is requested from a member.
   */
  async notifyTripCompletionConsentRequested({ trip, member, actor, request, realtimeHub = null }) {
    if (!trip || !member || !actor || !request) return;
    const pushService = require('./push_notification_service');
    const actorName = actor.displayName || 'Trip Owner';
    const tripName = trip.name || 'Trip';
    const recipientUserId = member.userId;

    if (!recipientUserId || recipientUserId.startsWith('unclaimed_') || recipientUserId === actor.id) {
      return;
    }

    const title = 'Trip Completion Confirmation Required';
    const body = `${actorName} wants to complete "${tripName}". Please confirm if all your expenses and settlements are up to date.`;
    const route = `/trip/${trip.id}?action=confirm_completion&requestId=${request.id}`;

    const notification = this.createNotification({
      recipientUserId,
      actorUserId: actor.id,
      actorName,
      tripId: trip.id,
      tripName,
      type: 'TRIP_COMPLETION_CONSENT_REQUESTED',
      title,
      body,
      route,
      metadata: {
        tripId: trip.id,
        requestId: request.id,
        memberId: member.id,
      },
    });

    pushService.sendToUser(db, recipientUserId, {
      title,
      body,
      data: {
        type: 'trip_completion_consent_requested',
        tripId: trip.id,
        tripName,
        requestId: request.id,
        actorUserId: actor.id,
        actorName,
        route,
        channelId: 'kith_activity',
      },
    });

    return notification;
  }

  /**
   * Dispatches notifications and push alerts when the host requests all un-synced
   * members to sync their expenses before closing the trip.
   */
  async notifyTripCompletionSyncRequested({ trip, actor, targetMembers = [] }) {
    if (!trip || !actor || !Array.isArray(targetMembers) || targetMembers.length === 0) {
      return [];
    }
    const pushService = require('./push_notification_service');
    const actorName = actor.displayName || 'Host';
    const tripName = trip.name || 'Trip';
    const route = `/trip/${trip.id}?action=sync_for_completion`;
    const title = 'Sync Expenses to Close Trip';
    const body = `Host is closing ${tripName} — Sync your expenses now`;

    const created = [];
    for (const member of targetMembers) {
      const recipientUserId = member?.userId;
      if (!recipientUserId || recipientUserId.startsWith('unclaimed_') || recipientUserId === actor.id) {
        continue;
      }

      const notification = this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        type: 'TRIP_COMPLETION_REQUESTED',
        title,
        body,
        route,
        metadata: {
          tripId: trip.id,
          tripName,
          memberId: member.id,
        },
      });
      created.push(notification);

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'trip_completion_requested',
          tripId: trip.id,
          tripName,
          actorUserId: actor.id,
          actorName,
          route,
          channelId: 'kith_activity',
        },
      });
    }
    return created;
  }

  /**
   * Dispatches notifications and push alerts when a member blocks completion (responds NO).
   */
  async notifyTripCompletionBlocked({ trip, member, actor, note, realtimeHub = null }) {
    if (!trip || !member) return;
    const pushService = require('./push_notification_service');
    const memberName = member.displayName || 'A member';
    const tripName = trip.name || 'Trip';
    const recipientUserId = trip.creatorId;

    if (!recipientUserId) return;

    const title = 'Trip Completion Blocked';
    const body = `${memberName} marked themselves unavailable or reported pending expenses for "${tripName}"${note ? `: "${note}"` : '.'}`;
    const route = `/trip/${trip.id}`;

    const notification = this.createNotification({
      recipientUserId,
      actorUserId: member.userId || null,
      actorName: memberName,
      tripId: trip.id,
      tripName,
      type: 'TRIP_COMPLETION_BLOCKED',
      title,
      body,
      route,
      metadata: {
        tripId: trip.id,
        memberId: member.id,
        note: note || null,
      },
    });

    pushService.sendToUser(db, recipientUserId, {
      title,
      body,
      data: {
        type: 'trip_completion_blocked',
        tripId: trip.id,
        tripName,
        memberId: member.id,
        route,
        channelId: 'kith_activity',
      },
    });

    return notification;
  }

  /**
   * Dispatches notifications when a member requests reopening a completed trip.
   */
  async notifyTripReopeningRequested({ trip, actor, reasonCategory, note, request, eventType = 'TRIP_REOPENING_REQUESTED', isDeletedTrip = false, realtimeHub = null }) {
    if (!trip || !actor || !request) return;
    const pushService = require('./push_notification_service');
    const actorName = actor.displayName || 'A member';
    const tripName = trip.name || 'Trip';
    const recipientUserId = trip.creatorId;

    if (!recipientUserId || recipientUserId === actor.id) return;

    const title = isDeletedTrip ? 'Reopen Request' : 'Trip Reopening Requested';
    const body = isDeletedTrip
      ? `${actorName} requested to reopen '${tripName}'`
      : `${actorName} requested to reopen "${tripName}" (${reasonCategory.replace(/_/g, ' ')})${note ? `: "${note}"` : '.'}`;
    const route = `/trip/${trip.id}?action=review_reopen&requestId=${request.id}`;

    const notification = this.createNotification({
      recipientUserId,
      actorUserId: actor.id,
      actorName,
      tripId: trip.id,
      tripName,
      type: eventType,
      title,
      body,
      route,
      metadata: {
        tripId: trip.id,
        requestId: request.id,
        reasonCategory,
        isDeletedTrip: Boolean(isDeletedTrip),
        note: note || null,
      },
    });

    if (realtimeHub) {
      realtimeHub.broadcastToUser(recipientUserId, 'notification', notification);
    }

    pushService.sendToUser(db, recipientUserId, {
      title,
      body,
      data: {
        type: eventType.toLowerCase(),
        tripId: trip.id,
        tripName,
        requestId: request.id,
        actorUserId: actor.id,
        actorName,
        isDeletedTrip: String(Boolean(isDeletedTrip)),
        route,
        channelId: 'kith_activity',
      },
    });

    return notification;
  }

  /**
   * Dispatches notifications when a trip is reopened.
   */
  async notifyTripReopened({ trip, actor, realtimeHub = null }) {
    if (!trip || !actor) return;
    const pushService = require('./push_notification_service');
    const actorName = actor.displayName || 'Trip Owner';
    const tripName = trip.name || 'Trip';

    const recipientUserIds = this._getActiveNonVirtualMemberUserIds(trip.id, actor.id);

    for (const recipientUserId of recipientUserIds) {
      const title = 'Trip Reopened';
      const body = `"${tripName}" was reopened by ${actorName}. You can now add or edit expenses.`;
      const route = `/trip/${trip.id}`;

      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        type: 'TRIP_REOPENED',
        title,
        body,
        route,
        metadata: {
          tripId: trip.id,
        },
      });

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'trip_reopened',
          tripId: trip.id,
          tripName,
          actorUserId: actor.id,
          actorName,
          route,
          channelId: 'kith_activity',
        },
      });
    }
  }

  /**
   * Auto-deletes notifications linked to trips completed >= 7 days ago.
   */
  purgeExpiredCompletedTripNotifications(now = new Date()) {
    const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
    if (!Number.isFinite(nowMs)) return 0;
    const cutoffMs = nowMs - 7 * 24 * 60 * 60 * 1000;
    const cutoffIso = new Date(cutoffMs).toISOString();

    const expiredTrips = db.find('trips', (trip) => {
      const state = (trip.lifecycleState || trip.status || '').toLowerCase();
      const isCompleted = state === 'completed' || state === 'completed_with_pending_changes';
      if (!isCompleted || !trip.completedAt) return false;
      const completedMs = Date.parse(trip.completedAt);
      return Number.isFinite(completedMs) && completedMs <= cutoffMs;
    });
    const expiredTripIds = new Set(expiredTrips.map((t) => t.id));

    let purgedCount = 0;
    if (expiredTripIds.size > 0) {
      const stale = db.find(
        'notifications',
        (n) => n.tripId && expiredTripIds.has(n.tripId)
      );
      for (const n of stale) {
        if (db.delete('notifications', n.id)) {
          purgedCount++;
        }
      }
    }

    if (db.pgAdapter && db.pgAdapter.isConnected) {
      db.pgAdapter
        .query(
          `DELETE FROM notifications n
           USING trips t
           WHERE n.trip_id = t.id
             AND t.lifecycle_state IN ('completed', 'completed_with_pending_changes')
             AND t.completed_at IS NOT NULL
             AND t.completed_at <= $1`,
          [cutoffIso]
        )
        .catch((err) => console.warn('[NotificationService] PG 7-day purge failed:', err.message));
    }

    return purgedCount;
  }

  /**
   * Retrieves all notifications for a specific user, strictly newest first with deterministic tiebreaker.
   */
  getNotificationsForUser(userId, { limit = 100, offset = 0, type = null } = {}) {
    if (!userId) return [];
    this.purgeExpiredCompletedTripNotifications();
    let notifs = db.find('notifications', (r) => r.recipientUserId === userId && !r.deleted);
    if (type) {
      const typeLower = type.toLowerCase();
      notifs = notifs.filter((r) => r.type && r.type.toLowerCase() === typeLower);
    }
    const sorted = notifs.sort((a, b) => {
      const timeDiff = new Date(b.createdAt) - new Date(a.createdAt);
      if (timeDiff !== 0) return timeDiff;
      return (b.id || '').localeCompare(a.id || '');
    });
    const safeLimit = Math.min(200, Math.max(1, parseInt(limit, 10) || 100));
    const safeOffset = Math.max(0, parseInt(offset, 10) || 0);
    return sorted.slice(safeOffset, safeOffset + safeLimit);
  }

  /**
   * Returns the count of unread notifications for a user.
   */
  getUnreadCount(userId) {
    if (!userId) return 0;
    this.purgeExpiredCompletedTripNotifications();
    const unread = db.find('notifications', (r) => r.recipientUserId === userId && r.status === 'UNREAD' && !r.deleted);
    return unread.length;
  }

  /**
   * Marks a specific notification as read.
   */
  markAsRead(userId, notificationId) {
    const notif = db.get('notifications', notificationId);
    if (!notif) throw AppError.notFound('Notification not found');
    if (notif.recipientUserId !== userId) throw AppError.forbidden('Access denied');

    const updated = db.update('notifications', notificationId, {
      status: notif.status === 'RESOLVED' ? 'RESOLVED' : 'READ',
      isRead: true,
      updatedAt: new Date().toISOString(),
    });
    return updated;
  }

  /**
   * Marks all notifications as read for a user.
   */
  markAllAsRead(userId) {
    const userNotifs = db.find('notifications', (r) => r.recipientUserId === userId && r.status === 'UNREAD' && !r.deleted);
    const now = new Date().toISOString();
    for (const n of userNotifs) {
      db.update('notifications', n.id, {
        status: 'READ',
        isRead: true,
        updatedAt: now,
      });
    }
    return { success: true, count: userNotifs.length };
  }

  /**
   * Resolves a notification linked to a settlement ID (e.g. when confirmed or disputed).
   */
  resolveNotificationForSettlement(settlementId, resolutionStatus = 'RESOLVED') {
    if (!settlementId) return;
    const notifs = db.find('notifications', (r) => (r.settlementId === settlementId || r.paymentId === settlementId) && !r.deleted);
    const now = new Date().toISOString();
    for (const n of notifs) {
      db.update('notifications', n.id, {
        status: resolutionStatus,
        isRead: true,
        resolvedAt: now,
        updatedAt: now,
      });
    }
  }

  /**
   * Retrieves all pending settlement verifications across all trips for the authenticated user.
   */
  getPendingSettlementsForUser(userId) {
    if (!userId) return { pending: [], disputed: [] };

    // Find all trips where this user is a member
    const memberRecords = db.find('trip_members', (m) => m.userId === userId && m.status !== 'merged');
    const memberIds = new Set(memberRecords.map((m) => m.id));

    // Find settlements where this user is receiver and status is awaiting confirmation (marked_paid)
    const pendingSettlements = db.find('settlements', (s) => {
      return (
        memberIds.has(s.toMemberId) &&
        (s.status === 'marked_paid' || s.status === 'pending_verification' || (!s.isSettled && s.status !== 'confirmed' && s.status !== 'disputed'))
      );
    });

    // Also find disputed settlements where this user is the payer
    const disputedSettlements = db.find('settlements', (s) => {
      return memberIds.has(s.fromMemberId) && s.status === 'disputed';
    });

    // Enrich with trip name and member details
    const enrich = (s) => {
      const trip = db.get('trips', s.tripId) || {};
      const fromMember = db.get('trip_members', s.fromMemberId) || {};
      const toMember = db.get('trip_members', s.toMemberId) || {};

      return {
        id: 'pvr_' + s.id,
        settlementId: s.id,
        tripId: s.tripId,
        tripName: trip.name || 'Trip',
        payerMemberId: s.fromMemberId,
        payerUserId: fromMember.userId || null,
        payerName: fromMember.displayName || 'Friend',
        receiverMemberId: s.toMemberId,
        receiverUserId: toMember.userId || userId,
        receiverName: toMember.displayName || 'You',
        amountInPaise: s.amountInPaise,
        paymentMethod: s.paymentMethod || 'Direct',
        status: s.status === 'disputed' ? 'disputed' : 'pending_verification',
        paymentReference: s.paymentReference || s.transactionRef || null,
        markedAt: s.markedPaidAt || s.createdAt,
        disputeReason: s.disputeReason || null,
        proofImageUrl: s.proofImageUrl || null,
        proofNote: s.proofNote || null,
      };
    };

    return {
      pending: pendingSettlements.map(enrich),
      disputed: disputedSettlements.map(enrich),
    };
  }

  /**
   * Dispatches notifications and FCM push alerts when a member leaves a trip.
   * Departed member is already converted to virtual (userId = null) and excluded.
   */
  async notifyMemberLeft({ trip, member, actor }) {
    if (!trip || !member || !actor) return;
    const pushService = require('./push_notification_service');
    const actorName = member.displayName || actor.displayName || 'A member';
    const tripName = trip.name || 'Trip';
    const recipientUserIds = this._getActiveNonVirtualMemberUserIds(trip.id, actor.id);

    for (const recipientUserId of recipientUserIds) {
      const title = 'Member left trip';
      const body = `${actorName} left "${tripName}". Their expenses remain preserved.`;
      const route = `/trip/${trip.id}/members`;

      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        type: 'MEMBER_LEFT',
        title,
        body,
        route,
        metadata: { memberId: member.id, tripId: trip.id },
      });

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'member_left',
          tripId: trip.id,
          tripName,
          actorUserId: actor.id,
          actorName,
          route,
          channelId: 'kith_trip_updates',
        },
      });
    }
  }

  /**
   * Dispatches notifications and FCM push alerts when a creator deletes an active trip.
   */
  async notifyTripDeletedByCreator({ trip, actor, targetUserIds = [] }) {
    if (!trip || !actor) return;
    const pushService = require('./push_notification_service');
    const actorName = actor.displayName || 'Trip Owner';
    const tripName = trip.name || 'Trip';

    const recipients = targetUserIds.length > 0
      ? targetUserIds.filter((uid) => uid && uid !== actor.id)
      : Array.from(this._getActiveNonVirtualMemberUserIds(trip.id, actor.id));

    for (const recipientUserId of recipients) {
      const title = 'Trip closed by creator';
      const body = `${actorName} deleted "${tripName}". Your final hisab is still available in Past Trips.`;
      const route = `/trip/${trip.id}`;

      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        type: 'TRIP_DELETED_BY_CREATOR',
        title,
        body,
        route,
      });

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'trip_deleted_by_creator',
          tripId: trip.id,
          tripName,
          actorUserId: actor.id,
          actorName,
          route,
          channelId: 'kith_trip_updates',
        },
      });
    }
  }

  /**
   * Dispatches notification and FCM push alert when advance payment custody is transferred.
   */
  async notifyCustodyTransferred({ trip, expense, actor, targetMember, actorMember = null }) {
    if (!trip || !expense || !actor || !targetMember) return;
    if (!this._isEligibleNotificationRecipient(targetMember, actor.id)) return;

    const pushService = require('./push_notification_service');
    const actorName = actorMember?.displayName || actor.displayName || 'A member';
    const tripName = trip.name || 'Trip';
    const title = 'Remaining payment custody assigned';
    const body = `${actorName} transferred remaining payment custody for "${expense.title}" in ${tripName} to you.`;
    const route = `/trip/${trip.id}?expenseId=${expense.id}`;

    this.createNotification({
      recipientUserId: targetMember.userId,
      actorUserId: actor.id,
      actorName,
      tripId: trip.id,
      tripName,
      expenseId: expense.id,
      type: 'EXPENSE_CUSTODY_TRANSFERRED',
      title,
      body,
      amountInPaise: expense.remainingAmountInPaise || expense.amountInPaise,
      route,
    });

    pushService.sendToUser(db, targetMember.userId, {
      title,
      body,
      data: {
        type: 'expense_custody_transferred',
        tripId: trip.id,
        tripName,
        expenseId: expense.id,
        actorUserId: actor.id,
        actorName,
        route,
        channelId: 'kith_settlements',
      },
    });
  }

  /**
   * Dispatches notifications and FCM push alerts when a partial/remaining installment is recorded.
   */
  async notifyPartialPaymentRecorded({ trip, expense, payerMember, actor, amountInPaise, remainingAmountInPaise }) {
    if (!trip || !expense || !actor) return;
    const pushService = require('./push_notification_service');
    const actorName = payerMember?.displayName || actor.displayName || 'A member';
    const tripName = trip.name || 'Trip';
    const formattedAmt = '₹' + (amountInPaise / 100).toLocaleString('en-IN', { maximumFractionDigits: 2 });
    const recipientUserIds = this._getActiveNonVirtualMemberUserIds(trip.id, actor.id);

    for (const recipientUserId of recipientUserIds) {
      const title = remainingAmountInPaise <= 0 ? 'Expense paid in full' : 'Installment recorded';
      const body = remainingAmountInPaise <= 0
        ? `${actorName} paid the remaining ${formattedAmt} for "${expense.title}" in ${tripName}.`
        : `${actorName} paid ${formattedAmt} toward "${expense.title}" in ${tripName}.`;
      const route = `/trip/${trip.id}?expenseId=${expense.id}`;

      this.createNotification({
        recipientUserId,
        actorUserId: actor.id,
        actorName,
        tripId: trip.id,
        tripName,
        expenseId: expense.id,
        type: 'EXPENSE_PARTIAL_PAYMENT',
        title,
        body,
        amountInPaise,
        route,
      });

      pushService.sendToUser(db, recipientUserId, {
        title,
        body,
        data: {
          type: 'expense_partial_payment',
          tripId: trip.id,
          tripName,
          expenseId: expense.id,
          actorUserId: actor.id,
          actorName,
          amountInPaise: String(amountInPaise),
          route,
          channelId: 'kith_expenses',
        },
      });
    }
  }
}

module.exports = new NotificationService();
