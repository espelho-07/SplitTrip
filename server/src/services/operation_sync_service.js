'use strict';

const crypto = require('crypto');
const { db } = require('../db/database');
const { AppError } = require('../middleware/error_handler');
const expenseService = require('./expense_service');
const settlementService = require('./settlement_service');
const tripService = require('./trip_service');

class OperationSyncService {
  /**
   * Applies a single client mutation operation idempotently.
   * If operation was already processed, returns the previous result without duplicate mutations.
   */
  applyOperation(user, tripId, operation, realtimeHub = null) {
    if (!operation || typeof operation !== 'object') {
      throw AppError.badRequest('Invalid operation payload');
    }

    const opId = operation.clientMutationId ||
      operation.client_mutation_id ||
      operation.id ||
      operation.operationId ||
      operation.idempotencyKey;
    if (!opId || !opId.toString().trim()) {
      throw AppError.badRequest('Operation must have a stable unique clientMutationId / operation_id');
    }
    const cleanOpId = opId.toString().trim();
    const cleanClientMutationId = (operation.clientMutationId || operation.client_mutation_id || cleanOpId).toString().trim();

    return db.runInTransaction(() => {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    if (!authMember) throw AppError.forbidden('You are not a member of this trip');

    // 1. Strict Deduplication / Idempotency Check against both processed_mutations & processed_operations
    const existingMutation = db.getProcessedMutation(cleanClientMutationId);
    if (existingMutation && existingMutation.tripId === tripId) {
      return {
        status: 'ALREADY_PROCESSED',
        operationId: cleanOpId,
        clientMutationId: cleanClientMutationId,
        type: existingMutation.operationType,
        processedAt: existingMutation.processedAt,
        serverRevision: trip.revision || 1,
        entityId: existingMutation.entityId,
        result: existingMutation.result || null,
        idempotentReplay: true,
      };
    }

    const existingOp = db.get('processed_operations', cleanOpId);
    if (existingOp && existingOp.tripId === tripId) {
      return {
        status: 'ALREADY_PROCESSED',
        operationId: cleanOpId,
        clientMutationId: cleanClientMutationId,
        type: existingOp.type,
        processedAt: existingOp.processedAt,
        serverRevision: trip.revision || 1,
        entityId: existingOp.entityId,
        idempotentReplay: true,
      };
    }

    const opType = (operation.type || operation.operationType || '').toString().trim();
    const payload = operation.payload || {};
    const now = new Date().toISOString();
    let entityId = payload.id || null;
    let result = null;

    // 2. Dispatch and Execute Mutation based on Operation Type
    switch (opType) {
      case 'addExpense':
      case 'createExpense':
      case 'EXPENSE_CREATED': {
        const expenseId = payload.id || null;
        const res = expenseService.createExpense(user, tripId, {
          id: expenseId,
          clientMutationId: cleanClientMutationId,
          title: payload.title,
          amountInPaise: payload.amountInPaise,
          category: payload.category || 'general',
          paidById: payload.paidById,
          paidByMap: payload.paidByMap || null,
          splitType: payload.splitType || 'equal',
          splits: payload.splits || [],
          voiceTranscript: payload.voiceTranscript || null,
          receiptUrl: payload.receiptUrl || null,
          isPartialPaymentEnabled: payload.isPartialPaymentEnabled,
          paidAmountInPaise: payload.paidAmountInPaise,
          remainingAmountInPaise: payload.remainingAmountInPaise,
          paymentStatus: payload.paymentStatus,
          partialPayments: payload.partialPayments,
          remainingCustodianMemberId:
            payload.remainingCustodianMemberId ?? payload.remaining_custodian_member_id,
        }, realtimeHub);
        entityId = res.expense.id;
        result = { expenseId: res.expense.id, expense: res.expense };
        break;
      }

      case 'updateExpense':
      case 'EXPENSE_UPDATED': {
        const expenseId = payload.id || payload.expenseId;
        if (!expenseId) throw AppError.badRequest('Expense ID required for updateExpense');
        const res = expenseService.updateExpense(user, tripId, expenseId, {
          clientMutationId: cleanClientMutationId,
          title: payload.title,
          amountInPaise: payload.amountInPaise,
          category: payload.category,
          paidById: payload.paidById,
          paidByMap: payload.paidByMap || null,
          splitType: payload.splitType,
          splits: payload.splits,
          voiceTranscript: payload.voiceTranscript,
          receiptUrl: payload.receiptUrl,
          updatedAt: payload.updatedAt,
          baseExpense: payload.baseExpense || null,
          isPartialPaymentEnabled: payload.isPartialPaymentEnabled,
          paidAmountInPaise: payload.paidAmountInPaise,
          remainingAmountInPaise: payload.remainingAmountInPaise,
          paymentStatus: payload.paymentStatus,
          partialPayments: payload.partialPayments,
          remainingCustodianMemberId:
            payload.remainingCustodianMemberId ?? payload.remaining_custodian_member_id,
        }, realtimeHub);
        entityId = expenseId;
        result = { expenseId, expense: res.expense };
        break;
      }

      case 'transferCustody':
      case 'transferExpenseCustody':
      case 'TRANSFER_EXPENSE_CUSTODY':
      case 'EXPENSE_CUSTODY_TRANSFERRED': {
        const expenseId = payload.expenseId || payload.expense_id || payload.id;
        if (!expenseId) throw AppError.badRequest('Expense ID required for custody transfer');
        const targetMemberId =
          payload.targetMemberId ||
          payload.newCustodianMemberId ||
          payload.remainingCustodianMemberId ||
          payload.remaining_custodian_member_id;
        const updatedExpense = expenseService.transferRemainingCustody(
          user,
          tripId,
          expenseId,
          {
            targetMemberId,
            newCustodianMemberId: targetMemberId,
            clientMutationId: cleanClientMutationId,
          },
          realtimeHub
        );
        entityId = expenseId;
        result = {
          expenseId,
          remainingCustodianMemberId: updatedExpense.remainingCustodianMemberId,
          expense: updatedExpense,
        };
        break;
      }

      case 'recordExpensePartialPayment':
      case 'EXPENSE_PARTIAL_PAYMENT_RECORDED': {
        const expenseId = payload.expenseId || payload.expense_id;
        if (!expenseId) throw AppError.badRequest('Expense ID required for partial payment');
        const res = expenseService.recordPartialPayment(user, tripId, expenseId, {
          id: payload.id,
          clientMutationId: cleanClientMutationId,
          paidByMemberId: payload.paidByMemberId || payload.paid_by_member_id,
          amountInPaise: payload.amountInPaise,
          note: payload.note,
          paymentMethod: payload.paymentMethod || payload.payment_method,
          paidAt: payload.paidAt || payload.paid_at,
        }, realtimeHub);
        entityId = res.payment.id;
        result = { expenseId, paymentId: res.payment.id, payment: res.payment, expense: res.expense };
        break;
      }

      case 'deleteExpense':
      case 'EXPENSE_DELETED': {
        const expenseId = payload.id || payload.expenseId;
        if (!expenseId) throw AppError.badRequest('Expense ID required for deleteExpense');
        expenseService.deleteExpense(tripId, expenseId, user, realtimeHub, { clientMutationId: cleanClientMutationId });
        entityId = expenseId;
        result = { expenseId, deleted: true };
        break;
      }

      case 'recordTripSettlement':
      case 'recordSettlement':
      case 'SETTLEMENT_RECORDED': {
        const stlId = payload.id || payload.settlementId || null;
        const res = settlementService.recordSettlement(user, tripId, {
          id: stlId,
          clientMutationId: cleanClientMutationId,
          fromMemberId: payload.fromMemberId,
          toMemberId: payload.toMemberId,
          amountInPaise: payload.amountInPaise,
          paymentReference: payload.paymentReference || payload.transactionRef,
          recipientUpiId: payload.recipientUpiId,
          status: payload.status || 'marked_paid',
          note: payload.note,
        }, realtimeHub);
        entityId = res.settlement.id;
        result = { settlementId: res.settlement.id, settlement: res.settlement };
        break;
      }

      case 'confirmTripSettlement':
      case 'confirmSettlement':
      case 'SETTLEMENT_CONFIRMED': {
        const stlId = payload.id || payload.settlementId;
        if (!stlId) throw AppError.badRequest('Settlement ID required for confirmation');
        const res = settlementService.confirmSettlement(
          user,
          tripId,
          stlId,
          realtimeHub,
          { clientMutationId: cleanClientMutationId }
        );
        entityId = stlId;
        result = { settlementId: stlId, status: 'confirmed', settlement: res.settlement };
        break;
      }

      case 'disputeTripSettlement':
      case 'disputeSettlement':
      case 'SETTLEMENT_DISPUTED': {
        const stlId = payload.id || payload.settlementId;
        if (!stlId) throw AppError.badRequest('Settlement ID required for dispute');
        const res = settlementService.disputeSettlement(
          user,
          tripId,
          stlId,
          { reason: payload.reason, clientMutationId: cleanClientMutationId },
          realtimeHub
        );
        entityId = stlId;
        result = { settlementId: stlId, status: 'disputed', settlement: res.settlement };
        break;
      }

      case 'submitSettlementProof':
      case 'submitPaymentProof':
      case 'PAYMENT_PROOF_SUBMITTED': {
        const stlId = payload.id || payload.settlementId;
        if (!stlId) throw AppError.badRequest('Settlement ID required for proof submission');
        const res = settlementService.submitPaymentProof(user, tripId, stlId, {
          transactionRef: payload.transactionRef || payload.paymentReference,
          proofImageUrl: payload.proofImageUrl,
          proofNote: payload.proofNote,
          clientMutationId: cleanClientMutationId,
        }, realtimeHub);
        entityId = stlId;
        result = { settlementId: stlId, status: 'proof_submitted', settlement: res.settlement };
        break;
      }

      case 'updateTripLifecycle':
      case 'LIFECYCLE_UPDATED': {
        const newLifecycle = payload.lifecycleState || payload.lifecycle;
        const res = tripService.updateLifecycle(tripId, user.id, newLifecycle, realtimeHub);
        entityId = tripId;
        result = { lifecycleState: newLifecycle };
        break;
      }

      case 'completeTrip':
      case 'TRIP_COMPLETED': {
        const res = tripService.completeTrip(tripId, user.id, {
          completionMode: payload.completionMode || 'NORMAL',
          expectedRevision: payload.expectedRevision,
        }, realtimeHub);
        entityId = tripId;
        result = { completed: true, completionMode: payload.completionMode || 'NORMAL' };
        break;
      }

      case 'convertMemberToVirtual':
      case 'MEMBER_CONVERTED_TO_VIRTUAL': {
        const targetId = payload.memberId || payload.targetMemberId;
        const res = tripService.convertMemberToVirtual(tripId, user.id, targetId, realtimeHub);
        entityId = targetId;
        result = { memberId: targetId, status: 'VIRTUAL_CONVERTED', trip: res };
        break;
      }

      case 'mergeMembers':
      case 'mergeVirtualMember':
      case 'MEMBERS_MERGED':
      case 'MERGE_VIRTUAL_MEMBER': {
        const targetId = payload.canonicalMemberId || payload.targetMemberId;
        const res = tripService.mergeMembers(tripId, user.id, {
          sourceMemberId: payload.sourceMemberId,
          canonicalMemberId: targetId,
          operationId: cleanOpId,
        }, realtimeHub);
        entityId = targetId;
        result = { sourceMemberId: payload.sourceMemberId, canonicalMemberId: targetId, trip: res };
        break;
      }

      case 'addMember':
      case 'MEMBER_ADDED': {
        const res = tripService.addMember(tripId, user.id, {
          id: payload.id,
          userId: payload.userId,
          displayName: payload.displayName,
          claimToken: payload.claimToken,
          isVirtual: payload.isVirtual !== false,
          clientMutationId: cleanClientMutationId,
        }, realtimeHub);
        entityId = payload.id || tripId;
        result = { memberAdded: true, memberId: entityId, trip: res };
        break;
      }

      case 'renameMember':
      case 'MEMBER_RENAMED': {
        const res = tripService.renameMember(
          tripId,
          user.id,
          payload.memberId,
          payload.newDisplayName || payload.displayName,
          realtimeHub,
          { clientMutationId: cleanClientMutationId },
        );
        entityId = payload.memberId;
        result = { memberRenamed: true, memberId: entityId, trip: res };
        break;
      }

      default:
        throw AppError.badRequest(`Unsupported sync operation type: ${opType}`);
    }

    // 3. Record in Authoritative Processed Operations & Processed Mutations Tables
    const updatedTrip = db.get('trips', tripId) || trip;
    const processedOpRecord = {
      id: cleanOpId,
      tripId,
      actorUserId: user.id,
      entityId: entityId || null,
      type: opType,
      processedAt: now,
      serverRevision: updatedTrip.revision || 1,
    };
    if (!db.get('processed_operations', cleanOpId)) {
      db.insert('processed_operations', processedOpRecord);
    }
    db.recordProcessedMutation({
      clientMutationId: cleanClientMutationId,
      tripId,
      entityId: entityId || null,
      entityType: opType,
      operationType: opType,
      actorUserId: user.id,
      payloadChecksum: operation.payloadChecksum || null,
      result,
    });

    return {
      status: 'APPLIED',
      operationId: cleanOpId,
      clientMutationId: cleanClientMutationId,
      type: opType,
      processedAt: now,
      serverRevision: updatedTrip.revision || 1,
      entityId,
      result,
    };
    });
  }

  /**
   * Batch processes an array of client operations in dependency order.
   * Returns an array of execution results corresponding to each operation.
   */
  batchSyncOperations(user, tripId, operations = [], realtimeHub = null) {
    if (!Array.isArray(operations)) {
      throw AppError.badRequest('Operations must be an array');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    if (!authMember) throw AppError.forbidden('You are not a member of this trip');

    const results = [];
    for (const op of operations) {
      try {
        const res = this.applyOperation(user, tripId, op, realtimeHub);
        results.push(res);
      } catch (err) {
        const opId = op.id || op.operationId || 'unknown';
        results.push({
          status: 'FAILED',
          operationId: opId,
          errorCode: err.code || 'OPERATION_ERROR',
          errorMessage: err.message || 'Operation failed',
        });
      }
    }

    const finalTrip = tripService.getTripById(tripId, user.id);
    const balanceSummary = expenseService.getBalanceSummary(tripId, user.id);

    return {
      tripId,
      processedCount: results.length,
      serverRevision: finalTrip.revision || 1,
      results,
      trip: finalTrip,
      balanceSummary,
    };
  }

  /**
   * Returns list of operations processed for a trip since a specific revision or watermark.
   */
  getOperationsSince(tripId, userId, { sinceRevision = 0, knownOperationIds = [] } = {}) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === userId);
    if (!authMember) throw AppError.forbidden('You are not a member of this trip');

    const knownSet = new Set(Array.isArray(knownOperationIds) ? knownOperationIds : []);
    const ops = db.find('processed_operations', (op) =>
      op.tripId === tripId &&
      (op.serverRevision || 0) >= sinceRevision &&
      !knownSet.has(op.id)
    );

    return {
      tripId,
      currentRevision: trip.revision || 1,
      operations: ops.sort((a, b) => (a.serverRevision || 0) - (b.serverRevision || 0)),
    };
  }
}

module.exports = new OperationSyncService();
