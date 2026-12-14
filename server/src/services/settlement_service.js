const crypto = require('crypto');
const { db } = require('../db/database');
const { dbManager } = require('../db/db_manager');
const { AppError } = require('../middleware/error_handler');
const pushNotificationService = require('./push_notification_service');

class SettlementService {
  constructor(adapter = null) {
    this.adapter = adapter || dbManager.getAdapter();
  }

  /**
   * Greedy min-cash-flow graph reduction algorithm.
   * Transforms O(N^2) pairwise debts into minimal O(N) direct transfers.
   * Preserves 100% integer paise conservation.
   */
  simplifyDebts(netBalances, recordedSettlements = []) {
    // Start with original net balances
    const adjustedBalances = { ...netBalances };

    // Apply recorded settlements to net balances
    for (const stl of recordedSettlements) {
      if (stl.isSettled) {
        if (adjustedBalances[stl.fromMemberId] !== undefined) {
          adjustedBalances[stl.fromMemberId] += stl.amountInPaise;
        }
        if (adjustedBalances[stl.toMemberId] !== undefined) {
          adjustedBalances[stl.toMemberId] -= stl.amountInPaise;
        }
      }
    }

    // Separate creditors and debtors
    const debtors = [];
    const creditors = [];

    for (const [memberId, balance] of Object.entries(adjustedBalances)) {
      if (balance < 0) {
        debtors.push({ memberId, amount: -balance });
      } else if (balance > 0) {
        creditors.push({ memberId, amount: balance });
      }
    }

    // Sort descending for minimal transactions
    debtors.sort((a, b) => b.amount - a.amount);
    creditors.sort((a, b) => b.amount - a.amount);

    const transactions = [];
    let dIdx = 0;
    let cIdx = 0;

    while (dIdx < debtors.length && cIdx < creditors.length) {
      const debtor = debtors[dIdx];
      const creditor = creditors[cIdx];

      const settleAmount = Math.min(debtor.amount, creditor.amount);

      if (settleAmount > 0) {
        transactions.push({
          id: `stl_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`,
          fromMemberId: debtor.memberId,
          toMemberId: creditor.memberId,
          amountInPaise: settleAmount,
          currency: 'INR',
          isSettled: false,
          settledAt: null,
        });

        debtor.amount -= settleAmount;
        creditor.amount -= settleAmount;
      }

      if (debtor.amount === 0) dIdx++;
      if (creditor.amount === 0) cIdx++;
    }

    return transactions;
  }

  /**
   * Records an explicit settlement payment between two members.
   * Validates participant membership, caller authorization, lifecycle state,
   * and ensures settlement amount does not exceed the debtor's actual pending debt.
   */
  recordSettlement(user, tripId, {
    id = null,
    clientMutationId = null,
    fromMemberId,
    toMemberId,
    amountInPaise,
    paymentReference = null,
    recipientUpiId = null,
    status = 'paid',
    note = null,
  }, realtimeHub = null) {
    return db.runInTransaction(() => {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const canonical = processed.entityId
          ? db.get('settlements', processed.entityId)
          : (id ? db.get('settlements', id) : null);
        if (canonical) {
          return { settlement: canonical, settlements: this.getSettlementsForTrip(tripId), idempotentReplay: true };
        }
      }
    }

    if (!Number.isSafeInteger(amountInPaise) || amountInPaise <= 0) {
      throw AppError.badRequest('Settlement amount must be a positive safe integer in paise');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    if (trip.lifecycleState === 'settled') {
      throw AppError.badRequest('This trip is already settled. No further settlements can be recorded.');
    }

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    if (!authMember) throw AppError.forbidden('You are not a member of this trip');

    if (id) {
      const existing = db.get('settlements', id);
      if (existing) {
        if (existing.tripId !== tripId) {
          throw AppError.forbidden('Settlement does not belong to this trip');
        }
        if (cleanMutationId) {
          db.recordProcessedMutation({
            clientMutationId: cleanMutationId,
            tripId,
            entityId: existing.id,
            entityType: 'settlement',
            operationType: 'recordSettlement',
            actorUserId: user.id,
            result: { settlementId: existing.id },
          });
        }
        return { settlement: existing, settlements: this.getSettlementsForTrip(tripId), idempotentReplay: true };
      }
    }

    const fromMember = db.findOne(
      'trip_members',
      (m) =>
        m.tripId === tripId &&
        !m.isMerged &&
        (m.id === fromMemberId || m.userId === fromMemberId || (m.kithId && m.kithId === fromMemberId))
    );
    const toMember = db.findOne(
      'trip_members',
      (m) =>
        m.tripId === tripId &&
        !m.isMerged &&
        (m.id === toMemberId || m.userId === toMemberId || (m.kithId && m.kithId === toMemberId))
    );

    if (!fromMember || !toMember) {
      throw AppError.badRequest('Both settlement participants must be members of this trip');
    }

    if (fromMember.id === toMember.id) {
      throw AppError.badRequest('Settlement cannot be made to the same member');
    }

    // Authorization: User must be payer, receiver, or trip creator
    const isPayer = fromMember.userId === user.id;
    const isReceiver = toMember.userId === user.id;
    const isTripCreator = trip.creatorId === user.id || authMember.role === 'creator';

    if (!isPayer && !isReceiver && !isTripCreator) {
      throw AppError.forbidden('You do not have permission to record this settlement');
    }

    // Financial Validation: Ensure debtor actually owes money and amount doesn't exceed debt
    const expenseService = require('./expense_service');
    const summary = expenseService.getBalanceSummary(tripId, user.id);
    const debtorAdjustedBalance = summary.adjustedBalancesInPaise
      ? (summary.adjustedBalancesInPaise[fromMember.id] || 0)
      : (() => {
          const expenses = db.find('expenses', (e) => e.tripId === tripId && !e.isDeleted);
          const prevSettlements = this.getSettlementsForTrip(tripId);
          let debtorPaid = 0;
          let debtorOwed = 0;
          for (const exp of expenses) {
            const isPartial = Boolean(exp.isPartialPaymentEnabled);
            const effPaid = isPartial ? (exp.paidAmountInPaise ?? exp.amountInPaise) : exp.amountInPaise;
            if (effPaid <= 0) continue;
            const ledger = isPartial ? db.find('expense_partial_payments', (p) => p.expenseId === exp.id) : [];
            const ledgerSum = ledger.reduce((s, p) => s + (Number(p.amountInPaise) || 0), 0);
            if (isPartial && ledger.length > 0 && ledgerSum === effPaid) {
              for (const inst of ledger) {
                if (inst.paidByMemberId === fromMember.id) debtorPaid += inst.amountInPaise;
              }
            } else if (exp.paidByMap && exp.paidByMap[fromMember.id] !== undefined) {
              debtorPaid += Number(exp.paidByMap[fromMember.id]);
            } else if (exp.paidById === fromMember.id) {
              debtorPaid += effPaid;
            }
            const effSplits = isPartial && effPaid < exp.amountInPaise
              ? expenseService.prorateSplitsForPaidAmount(exp.amountInPaise, effPaid, exp.splits, exp.paidById)
              : exp.splits;
            for (const s of effSplits) {
              if (s.memberId === fromMember.id) debtorOwed += s.amountInPaise;
            }
          }
          let net = debtorPaid - debtorOwed;
          for (const stl of prevSettlements) {
            if (stl.isSettled) {
              if (stl.fromMemberId === fromMember.id) net += stl.amountInPaise;
              if (stl.toMemberId === fromMember.id) net -= stl.amountInPaise;
            }
          }
          return net;
        })();
    const debtorNetDebt = -debtorAdjustedBalance;

    if (debtorNetDebt <= 0) {
      throw AppError.badRequest(`${fromMember.displayName} does not have any pending debt to settle in this trip.`);
    }

    if (amountInPaise > debtorNetDebt) {
      throw AppError.badRequest(
        `Settlement amount ₹${(amountInPaise / 100).toFixed(2)} exceeds ${fromMember.displayName}'s total pending debt of ₹${(debtorNetDebt / 100).toFixed(2)}`
      );
    }

    const isActuallyPaid = status === 'paid' || status === 'confirmed' || status === 'completed';
    const now = new Date().toISOString();
    const settlement = {
      id: id || `stl_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`,
      tripId,
      clientMutationId: cleanMutationId || null,
      fromMemberId: fromMember.id,
      toMemberId: toMember.id,
      fromUserId: fromMember.userId || null,
      toUserId: toMember.userId || null,
      payerName: fromMember.displayName || 'Member',
      recipientName: toMember.displayName || 'Member',
      amountInPaise,
      paymentReference: paymentReference || null,
      recipientUpiId: recipientUpiId || null,
      status: isActuallyPaid ? 'confirmed' : (status || 'marked_paid'),
      note: note || null,
      isSettled: isActuallyPaid,
      recordedByUserId: user.id,
      markedPaidAt: now,
      lastAlertSentAt: now,
      settledAt: isActuallyPaid ? now : null,
      confirmedAt: isActuallyPaid ? now : null,
      disputedAt: null,
      disputeReason: null,
      transactionRef: paymentReference || null,
      proofImageUrl: null,
      proofNote: null,
      proofSubmittedAt: null,
      createdAt: now,
    };

    db.insert('settlements', settlement);
    db.update('trips', tripId, { updatedAt: now, revision: (trip.revision || 1) + 1 });

    // 1. Log Trip Activity for settlement event
    const tripService = require('./trip_service');
    tripService.logActivity(tripId, {
      type: 'settlement_recorded',
      actorId: user.id,
      actorName: fromMember.displayName || user.displayName || 'Member',
      description: `${fromMember.displayName} marked ₹${(amountInPaise / 100).toFixed(0)} as paid to ${toMember.displayName}`,
      metadata: {
        settlementId: settlement.id,
        fromMemberId: fromMember.id,
        fromUserId: fromMember.userId,
        toMemberId: toMember.id,
        toUserId: toMember.userId,
        amountInPaise,
        status: settlement.status,
      },
    });

    const allSettlements = this.getSettlementsForTrip(tripId);

    // 2. Build notification payload (used by both WebSocket and FCM)
    const notificationPayload = {
      type: 'settlement_marked_paid',
      tripId,
      tripName: trip.name,
      settlementId: settlement.id,
      payerName: fromMember.displayName || 'Friend',
      payerUserId: fromMember.userId,
      recipientMemberId: toMember.id,
      recipientUserId: toMember.userId,
      amountInPaise,
      currency: trip.currencyCode || 'INR',
      message: `${fromMember.displayName} marked ₹${(amountInPaise / 100).toFixed(0)} as paid to you`,
      timestamp: now,
    };

    if (realtimeHub) {
      // Broadcast 'settlement_marked_paid' — matches the Flutter TripDetailViewModel listener
      realtimeHub.broadcastToTrip(tripId, 'settlement_marked_paid', {
        tripId,
        settlementId: settlement.id,
        settlement,
        settlements: allSettlements,
        notification: notificationPayload,
        // Also include recipientUserId at top-level for fallback detection
        recipientUserId: toMember.userId,
        payerName: fromMember.displayName,
        amountInPaise,
      });
    }

    // Safe Diagnostic Logging (Rule 55)
    console.info(`[Payment] PAYMENT CREATED: id=${settlement.id}, tripId=${tripId}, payerUserId=${fromMember.userId}, receiverUserId=${toMember.userId}, amountInPaise=${amountInPaise}`);

    // Persistent Database Notification strictly for receiver (Rule 10, 11)
    if (toMember.userId) {
      const formattedAmount = (amountInPaise / 100).toFixed(amountInPaise % 100 === 0 ? 0 : 2);
      const notificationService = require('./notification_service');
      const idempotencyKey = `settlement_confirm_${settlement.id}`;
      const existingNotif = db.findOne(
        'notifications',
        (n) =>
          n.recipientUserId === toMember.userId &&
          (n.idempotencyKey === idempotencyKey ||
            (n.settlementId === settlement.id && n.type === 'PAYMENT_CONFIRMATION_REQUIRED')) &&
          !n.deleted
      );
      if (!existingNotif) {
        notificationService.createNotification({
          recipientUserId: toMember.userId,
          actorUserId: fromMember.userId,
          actorName: fromMember.displayName || 'Member',
          tripId,
          tripName: trip.name,
          paymentId: settlement.id,
          settlementId: settlement.id,
          type: 'PAYMENT_CONFIRMATION_REQUIRED',
          title: 'Payment received',
          body: `${fromMember.displayName} says they paid you ₹${formattedAmount}.`,
          amountInPaise,
          currencyCode: trip.currencyCode || 'INR',
          route: `/trip/${tripId}?settlementId=${settlement.id}`,
          idempotencyKey,
          metadata: {
            settlementId: settlement.id,
            tripId,
            fromMemberId: fromMember.id,
            toMemberId: toMember.id,
            amountInPaise,
          },
        });

        // FCM push strictly to receiver (Rule 1, 10, 12, 13)
        pushNotificationService.sendToUser(db, toMember.userId, {
          title: 'Payment received',
          body: `${fromMember.displayName} says they paid you ₹${formattedAmount}.`,
          data: {
            type: 'settlement_marked_paid',
            route: `/trip/${tripId}?settlementId=${settlement.id}`,
            tripId,
            settlementId: settlement.id,
            idempotencyKey,
            channelId: 'kith_settlements',
          },
        });
      }
    }

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: settlement.id,
        entityType: 'settlement',
        operationType: 'recordSettlement',
        actorUserId: user.id,
        result: { settlementId: settlement.id },
      });
    }

    return { settlement, settlements: allSettlements };
    });
  }

  /**
   * Confirms a settlement payment by the recipient or trip creator.
   * Transitions settlement status to 'confirmed' and sets isSettled to true.
   */
  confirmSettlement(user, tripId, settlementId, realtimeHub = null, { clientMutationId = null } = {}) {
    return db.runInTransaction(() => {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const canonical = db.get('settlements', processed.entityId || settlementId);
        if (canonical) {
          return { settlement: canonical, settlements: this.getSettlementsForTrip(tripId), idempotentReplay: true };
        }
      }
    }

    const settlement = db.get('settlements', settlementId);
    if (!settlement || settlement.tripId !== tripId) {
      throw AppError.notFound('Settlement not found');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    if (!authMember) throw AppError.forbidden('You are not a member of this trip');

    const toMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === settlement.toMemberId);
    const fromMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === settlement.fromMemberId);

    const isReceiver = toMember && toMember.userId === user.id;
    const isTripCreator = trip.creatorId === user.id || authMember.role === 'creator';

    if (!isReceiver && !isTripCreator) {
      throw AppError.forbidden('Only the payment receiver or trip creator can confirm this payment');
    }

    const finalStatuses = new Set(['confirmed', 'confirmed_received', 'settled', 'paid', 'disputed', 'not_received', 'not_received_disputed', 'rejected']);
    if (settlement.isSettled || finalStatuses.has(String(settlement.status || '').toLowerCase())) {
      throw new AppError(409, 'SETTLEMENT_ALREADY_VERIFIED', 'You already marked this payment. Once verified, this status cannot be changed.');
    }

    const now = new Date().toISOString();
    const updatedSettlement = {
      ...settlement,
      status: 'confirmed',
      isSettled: true,
      confirmedAt: now,
      settledAt: now,
    };

    db.update('settlements', settlementId, updatedSettlement);
    db.update('trips', tripId, { updatedAt: now, revision: (trip.revision || 1) + 1 });

    const tripService = require('./trip_service');
    tripService.logActivity(tripId, {
      type: 'settlement_confirmed',
      actorId: user.id,
      actorName: toMember?.displayName || user.displayName || 'Receiver',
      description: `${toMember?.displayName || 'Receiver'} confirmed receiving ₹${(settlement.amountInPaise / 100).toFixed(0)} from ${fromMember?.displayName || 'Payer'} ✓`,
      metadata: {
        settlementId,
        fromMemberId: settlement.fromMemberId,
        fromUserId: fromMember?.userId,
        toMemberId: settlement.toMemberId,
        toUserId: toMember?.userId,
        amountInPaise: settlement.amountInPaise,
        status: 'confirmed',
      },
    });

    const allSettlements = this.getSettlementsForTrip(tripId);

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'settlement_confirmed', {
        tripId,
        settlement: updatedSettlement,
        settlements: allSettlements,
        notification: {
          type: 'settlement_confirmed',
          tripId,
          tripName: trip.name,
          settlementId,
          payerName: fromMember?.displayName || 'Friend',
          payerUserId: fromMember?.userId,
          receiverName: toMember?.displayName || 'Friend',
          amountInPaise: settlement.amountInPaise,
          currency: trip.currencyCode || 'INR',
          message: `${toMember?.displayName || 'Receiver'} confirmed your payment of ₹${(settlement.amountInPaise / 100).toFixed(0)} ✓`,
          timestamp: now,
        },
      });
    }

    // Resolve pending receiver notification and create confirmation notification for payer (Rule 27)
    const notificationService = require('./notification_service');
    notificationService.resolveNotificationForSettlement(settlementId, 'RESOLVED');

    if (fromMember?.userId) {
      const formattedAmount = (settlement.amountInPaise / 100).toFixed(settlement.amountInPaise % 100 === 0 ? 0 : 2);
      notificationService.createNotification({
        recipientUserId: fromMember.userId,
        actorUserId: toMember?.userId,
        actorName: toMember?.displayName || 'Receiver',
        tripId,
        tripName: trip.name,
        paymentId: settlement.id,
        settlementId: settlement.id,
        type: 'PAYMENT_CONFIRMED',
        title: 'Payment Confirmed ✅',
        body: `${toMember?.displayName || 'Receiver'} confirmed receiving ₹${formattedAmount}. Payment complete!`,
        amountInPaise: settlement.amountInPaise,
        currencyCode: trip.currencyCode || 'INR',
        route: `/trip/${tripId}`,
        metadata: { settlementId, tripId, status: 'confirmed' },
      });

      // FCM push to payer (notify them that the receiver confirmed)
      pushNotificationService.sendToUser(db, fromMember.userId, {
        title: 'Payment Confirmed ✅',
        body: `${toMember?.displayName || 'Your friend'} confirmed receiving ₹${formattedAmount}. Payment complete!`,
        data: {
          type: 'settlement_confirmed',
          route: `/trip/${tripId}`,
          tripId,
          settlementId,
          idempotencyKey: `${settlementId}_confirmed`,
        },
      });
    }

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: settlementId,
        entityType: 'settlement',
        operationType: 'confirmSettlement',
        actorUserId: user.id,
        result: { settlementId, status: 'confirmed' },
      });
    }

    return { settlement: updatedSettlement, settlements: allSettlements };
    });
  }

  /**
   * Disputes a settlement payment by the recipient when money was not received.
   * Transitions settlement status to 'disputed' and keeps isSettled false.
   */
  disputeSettlement(user, tripId, settlementId, { reason = null, clientMutationId = null } = {}, realtimeHub = null) {
    return db.runInTransaction(() => {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const canonical = db.get('settlements', processed.entityId || settlementId);
        if (canonical) {
          return { settlement: canonical, settlements: this.getSettlementsForTrip(tripId), idempotentReplay: true };
        }
      }
    }

    const settlement = db.get('settlements', settlementId);
    if (!settlement || settlement.tripId !== tripId) {
      throw AppError.notFound('Settlement not found');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    if (!authMember) throw AppError.forbidden('You are not a member of this trip');

    const toMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === settlement.toMemberId);
    const fromMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === settlement.fromMemberId);

    const isReceiver = toMember && toMember.userId === user.id;
    const isTripCreator = trip.creatorId === user.id || authMember.role === 'creator';

    if (!isReceiver && !isTripCreator) {
      throw AppError.forbidden('Only the payment receiver or trip creator can dispute this payment');
    }

    const finalStatuses = new Set(['confirmed', 'confirmed_received', 'settled', 'paid', 'disputed', 'not_received', 'not_received_disputed', 'rejected']);
    if (settlement.isSettled || finalStatuses.has(String(settlement.status || '').toLowerCase())) {
      throw new AppError(409, 'SETTLEMENT_ALREADY_VERIFIED', 'You already marked this payment. Once verified, this status cannot be changed.');
    }

    const now = new Date().toISOString();
    const updatedSettlement = {
      ...settlement,
      status: 'disputed',
      isSettled: false,
      disputedAt: now,
      disputeReason: reason || 'Marked not received by receiver',
    };

    db.update('settlements', settlementId, updatedSettlement);
    db.update('trips', tripId, { updatedAt: now, revision: (trip.revision || 1) + 1 });

    const tripService = require('./trip_service');
    tripService.logActivity(tripId, {
      type: 'settlement_disputed',
      actorId: user.id,
      actorName: toMember?.displayName || user.displayName || 'Receiver',
      description: `${toMember?.displayName || 'Receiver'} reported that ₹${(settlement.amountInPaise / 100).toFixed(0)} was NOT received from ${fromMember?.displayName || 'Payer'}`,
      metadata: {
        settlementId,
        fromMemberId: settlement.fromMemberId,
        fromUserId: fromMember?.userId,
        toMemberId: settlement.toMemberId,
        toUserId: toMember?.userId,
        amountInPaise: settlement.amountInPaise,
        status: 'disputed',
        reason: reason || 'Not received',
      },
    });

    const allSettlements = this.getSettlementsForTrip(tripId);

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'settlement_disputed', {
        tripId,
        settlement: updatedSettlement,
        settlements: allSettlements,
        notification: {
          type: 'settlement_disputed',
          tripId,
          tripName: trip.name,
          settlementId,
          payerName: fromMember?.displayName || 'Friend',
          payerUserId: fromMember?.userId,
          receiverName: toMember?.displayName || 'Friend',
          amountInPaise: settlement.amountInPaise,
          currency: trip.currencyCode || 'INR',
          message: `${toMember?.displayName || 'Receiver'} reported that your ₹${(settlement.amountInPaise / 100).toFixed(0)} payment was not received`,
          timestamp: now,
        },
      });
    }

    // Resolve pending receiver notification and create dispute notification for payer (Rule 28)
    const notificationService = require('./notification_service');
    notificationService.resolveNotificationForSettlement(settlementId, 'RESOLVED');

    if (fromMember?.userId) {
      const formattedAmount = (settlement.amountInPaise / 100).toFixed(settlement.amountInPaise % 100 === 0 ? 0 : 2);
      notificationService.createNotification({
        recipientUserId: fromMember.userId,
        actorUserId: toMember?.userId,
        actorName: toMember?.displayName || 'Receiver',
        tripId,
        tripName: trip.name,
        paymentId: settlement.id,
        settlementId: settlement.id,
        type: 'PAYMENT_DISPUTED',
        title: 'Payment Disputed ⚠️',
        body: `${toMember?.displayName || 'Receiver'} reported they didn't receive your ₹${formattedAmount} payment.`,
        amountInPaise: settlement.amountInPaise,
        currencyCode: trip.currencyCode || 'INR',
        route: `/trip/${tripId}`,
        metadata: { settlementId, tripId, status: 'disputed', reason: reason || 'Not received' },
      });

      // FCM push to payer (notify them that the receiver disputed the payment)
      pushNotificationService.sendToUser(db, fromMember.userId, {
        title: 'Payment Disputed ⚠️',
        body: `${toMember?.displayName || 'Your friend'} reported they didn't receive your ₹${formattedAmount} payment. Please review.`,
        data: {
          type: 'settlement_disputed',
          route: `/trip/${tripId}`,
          tripId,
          settlementId,
          idempotencyKey: `${settlementId}_disputed`,
        },
      });
    }

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: settlementId,
        entityType: 'settlement',
        operationType: 'disputeSettlement',
        actorUserId: user.id,
        result: { settlementId, status: 'disputed' },
      });
    }

    return { settlement: updatedSettlement, settlements: allSettlements };
    });
  }

  /**
   * Submits payment proof (UTR / transaction reference / screenshot / note) by the payer.
   * Transitions settlement status to 'proof_submitted'.
   */
  submitPaymentProof(user, tripId, settlementId, { transactionRef = null, proofImageUrl = null, proofNote = null, clientMutationId = null } = {}, realtimeHub = null) {
    return db.runInTransaction(() => {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const canonical = db.get('settlements', processed.entityId || settlementId);
        if (canonical) {
          return { settlement: canonical, settlements: this.getSettlementsForTrip(tripId), idempotentReplay: true };
        }
      }
    }

    const settlement = db.get('settlements', settlementId);
    if (!settlement || settlement.tripId !== tripId) {
      throw AppError.notFound('Settlement not found');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    if (!authMember) throw AppError.forbidden('You are not a member of this trip');

    const fromMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === settlement.fromMemberId);
    const toMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === settlement.toMemberId);

    const isPayer = fromMember && fromMember.userId === user.id;
    const isTripCreator = trip.creatorId === user.id || authMember.role === 'creator';

    if (!isPayer && !isTripCreator) {
      throw AppError.forbidden('Only the payment payer or trip creator can submit payment proof');
    }

    const now = new Date().toISOString();
    const updatedSettlement = {
      ...settlement,
      status: 'proof_submitted',
      isSettled: false,
      transactionRef: transactionRef || settlement.transactionRef || settlement.paymentReference,
      proofImageUrl: proofImageUrl || settlement.proofImageUrl,
      proofNote: proofNote || settlement.proofNote,
      proofSubmittedAt: now,
    };

    db.update('settlements', settlementId, updatedSettlement);
    db.update('trips', tripId, { updatedAt: now, revision: (trip.revision || 1) + 1 });

    const tripService = require('./trip_service');
    tripService.logActivity(tripId, {
      type: 'payment_proof_submitted',
      actorId: user.id,
      actorName: fromMember?.displayName || user.displayName || 'Payer',
      description: `${fromMember?.displayName || 'Payer'} submitted payment proof for ₹${(settlement.amountInPaise / 100).toFixed(0)} to ${toMember?.displayName || 'Receiver'}`,
      metadata: {
        settlementId,
        fromMemberId: settlement.fromMemberId,
        fromUserId: fromMember?.userId,
        toMemberId: settlement.toMemberId,
        toUserId: toMember?.userId,
        amountInPaise: settlement.amountInPaise,
        transactionRef,
        status: 'proof_submitted',
      },
    });

    const allSettlements = this.getSettlementsForTrip(tripId);

    if (realtimeHub) {
      // Use 'payment_proof_submitted' to match Flutter listener in TripDetailViewModel
      realtimeHub.broadcastToTrip(tripId, 'payment_proof_submitted', {
        tripId,
        settlement: updatedSettlement,
        settlements: allSettlements,
        notification: {
          type: 'payment_proof_submitted',
          tripId,
          tripName: trip.name,
          settlementId,
          payerName: fromMember?.displayName || 'Friend',
          payerUserId: fromMember?.userId,
          recipientMemberId: toMember?.id,
          recipientUserId: toMember?.userId,
          amountInPaise: settlement.amountInPaise,
          currency: trip.currencyCode || 'INR',
          message: `Payment proof submitted by ${fromMember?.displayName || 'Payer'} for ₹${(settlement.amountInPaise / 100).toFixed(0)}`,
          timestamp: now,
        },
      });
    }

    // FCM push to receiver (notify them that payer submitted proof)
    if (toMember?.userId) {
      pushNotificationService.sendToUser(db, toMember.userId, {
        title: 'Payment Proof Uploaded 📎',
        body: `${fromMember?.displayName || 'Your friend'} submitted payment proof for ₹${(settlement.amountInPaise / 100).toFixed(0)}. Review and confirm receipt.`,
        data: {
          type: 'payment_proof_submitted',
          route: `/trip/${tripId}`,
          tripId,
          settlementId,
          idempotencyKey: `${settlementId}_proof`,
        },
      });
    }

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: settlementId,
        entityType: 'settlement',
        operationType: 'submitPaymentProof',
        actorUserId: user.id,
        result: { settlementId, status: 'proof_submitted' },
      });
    }

    return { settlement: updatedSettlement, settlements: allSettlements };
    });
  }

  /**
   * Payer manually resends a confirmation alert for a PENDING_CONFIRMATION settlement
   * once the 10-minute cooldown has elapsed.
   */
  resendAlert(user, tripId, settlementId, realtimeHub = null) {
    return db.runInTransaction(() => {
      const settlement = db.get('settlements', settlementId);
      if (!settlement || settlement.tripId !== tripId) {
        throw AppError.notFound('Settlement not found');
      }

      const trip = db.get('trips', tripId);
      if (!trip) throw AppError.notFound('Trip not found');

      const fromMember = db.get('trip_members', settlement.fromMemberId);
      const toMember = db.get('trip_members', settlement.toMemberId);
      if (!fromMember || fromMember.userId !== user.id) {
        throw AppError.forbidden('Only the payer can resend a confirmation reminder');
      }

      const st = (settlement.status || '').toLowerCase();
      if (
        settlement.isSettled ||
        (st !== 'marked_paid' && st !== 'pending_verification' && st !== 'pending_confirmation')
      ) {
        throw AppError.conflict(
          'Only pending confirmation settlements can be reminded',
          'SETTLEMENT_NOT_PENDING'
        );
      }

      const lastSentIso = settlement.lastAlertSentAt || settlement.markedPaidAt || settlement.createdAt;
      const lastSentMs = lastSentIso ? new Date(lastSentIso).getTime() : 0;
      const elapsedMs = Date.now() - lastSentMs;
      const cooldownMs = 10 * 60 * 1000;
      if (elapsedMs < cooldownMs) {
        const retryAfterSeconds = Math.max(1, Math.ceil((cooldownMs - elapsedMs) / 1000));
        const remainingMinutes = Math.max(1, Math.ceil(retryAfterSeconds / 60));
        throw new AppError(
          429,
          `Alert recently sent. Resend available in ${remainingMinutes}m`,
          'ALERT_COOLDOWN_ACTIVE',
          { retryAfterSeconds }
        );
      }

      const now = new Date().toISOString();
      const updatedSettlement = db.update('settlements', settlementId, {
        lastAlertSentAt: now,
      });

      const formattedAmount = (settlement.amountInPaise / 100).toFixed(
        settlement.amountInPaise % 100 === 0 ? 0 : 2
      );
      const payerName = fromMember.displayName || user.displayName || 'Friend';

      if (toMember && toMember.userId) {
        const notificationService = require('./notification_service');
        notificationService.createNotification({
          recipientUserId: toMember.userId,
          actorUserId: user.id,
          actorName: payerName,
          tripId,
          tripName: trip.name,
          paymentId: settlement.id,
          settlementId: settlement.id,
          type: 'PAYMENT_REMINDER',
          title: 'Payment confirmation reminder',
          body: `${payerName} sent a reminder: Please confirm ₹${formattedAmount} payment for ${trip.name}`,
          amountInPaise: settlement.amountInPaise,
          currencyCode: trip.currencyCode || 'INR',
          route: `/trip/${tripId}?settlementId=${settlement.id}`,
          metadata: {
            settlementId: settlement.id,
            tripId,
            fromMemberId: fromMember.id,
            toMemberId: toMember.id,
            amountInPaise: settlement.amountInPaise,
            reminderSentAt: now,
          },
        });

        pushNotificationService.sendToUser(db, toMember.userId, {
          title: 'Payment confirmation reminder',
          body: `${payerName} sent a reminder: Please confirm ₹${formattedAmount} payment for ${trip.name}`,
          data: {
            type: 'settlement_reminder',
            route: `/trip/${tripId}?settlementId=${settlement.id}`,
            tripId,
            settlementId: settlement.id,
            channelId: 'kith_settlements',
          },
        });
      }

      if (realtimeHub) {
        realtimeHub.broadcastToTrip(tripId, 'settlement_alert_resent', {
          tripId,
          settlementId: settlement.id,
          settlement: updatedSettlement,
          lastAlertSentAt: now,
        });
      }

      return {
        settlement: updatedSettlement,
        lastAlertSentAt: now,
      };
    });
  }

  /**
   * Retrieves all settlements recorded for a trip with optional user membership verification.
   */
  getSettlementsForTrip(userOrTripId, possibleTripId) {
    let user = null;
    let tripId = null;
    if (possibleTripId !== undefined) {
      user = userOrTripId;
      tripId = possibleTripId;
    } else {
      tripId = userOrTripId;
    }

    if (user && tripId) {
      const trip = db.get('trips', tripId);
      if (!trip) throw AppError.notFound('Trip not found');
      const isMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
      if (!isMember) throw AppError.forbidden('You are not a member of this trip');
    }

    const settlements = db.find('settlements', (s) => s.tripId === tripId);
    return settlements.sort((a, b) => new Date(b.settledAt || b.confirmedAt || b.createdAt) - new Date(a.settledAt || a.confirmedAt || a.createdAt));
  }
}

module.exports = new SettlementService();
