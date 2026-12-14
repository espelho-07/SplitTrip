const express = require('express');
const { db } = require('../db/database');
const tripService = require('../services/trip_service');
const operationSyncService = require('../services/operation_sync_service');
const { authMiddleware } = require('../middleware/auth');
const { realtimeHub } = require('../realtime/websocket_hub');

const router = express.Router();

// GET /api/trips/preview?code=... (Public preview)
router.get('/preview', (req, res, next) => {
  try {
    const { code } = req.query;
    const preview = tripService.getTripPreviewByCode(code);
    res.status(200).json({ data: preview });
  } catch (e) {
    next(e);
  }
});

// All subsequent routes require authentication
router.use(authMiddleware);

// GET /api/trips - List user's trips
router.get('/', (req, res, next) => {
  try {
    const trips = tripService.getUserTrips(req.user.id);
    res.status(200).json({ data: trips });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/deleted - List creator's deleted trips bin
router.get('/deleted', (req, res, next) => {
  try {
    const trips = tripService.getDeletedTripsForCreator(req.user.id);
    res.status(200).json({ data: trips });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips - Create new trip
router.post('/', (req, res, next) => {
  try {
    const { id, inviteCode, name, description, emoji, coverGradientIndex, currencyCode, initialFriendNames, tripMode, members } = req.body || {};
    const trip = tripService.createTrip(req.user, {
      id,
      inviteCode,
      name,
      description,
      emoji,
      coverGradientIndex,
      currencyCode,
      initialFriendNames,
      tripMode,
      members,
    }, realtimeHub);
    res.status(201).json({ data: trip });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/code/:code - Preview trip by invite code (legacy & modern)
router.get('/code/:code', (req, res, next) => {
  try {
    const preview = tripService.getTripPreviewByCode(req.params.code);
    res.status(200).json({ data: preview });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/join - Join trip by invite code
router.post('/join', (req, res, next) => {
  try {
    const { inviteCode, code, tripCode, claimMemberId, claimToken, joinAsNewMember, autoClaimByName } = req.body || {};
    const trip = tripService.joinTripByCode(
      req.user,
      inviteCode || code || tripCode,
      {
        claimMemberId,
        claimToken,
        joinAsNewMember: joinAsNewMember === true,
        autoClaimByName: autoClaimByName === true,
      },
      realtimeHub
    );
    res.status(200).json({ data: trip });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id - Get specific trip details
router.get('/:id', (req, res, next) => {
  try {
    const trip = tripService.getTripById(req.params.id, req.user.id);
    res.status(200).json({ data: trip });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id/sync-status - Authoritative sync status for trip and participants
router.get('/:id/sync-status', (req, res, next) => {
  try {
    const syncStatus = tripService.getTripSyncStatus(req.params.id, req.user.id, realtimeHub);
    res.status(200).json({ data: syncStatus });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/request-sync - Trigger realtime sync request to trip participants
router.post('/:id/request-sync', (req, res, next) => {
  try {
    const result = tripService.requestTripSync(req.params.id, req.user.id, realtimeHub);
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/ack-sync - Participant acknowledges sync up to revision
router.post('/:id/ack-sync', (req, res, next) => {
  try {
    const { revision, pendingCount } = req.body;
    const result = tripService.acknowledgeSync(req.params.id, req.user.id, { revision, pendingCount });
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/sync-operations - Batch operation reconciliation & deduplication
router.post('/:id/sync-operations', (req, res, next) => {
  try {
    const { operations } = req.body;
    const result = operationSyncService.batchSyncOperations(req.user, req.params.id, operations, realtimeHub);
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/operations - Single operation atomic apply & deduplication
router.post('/:id/operations', (req, res, next) => {
  try {
    const operation = req.body;
    const result = operationSyncService.applyOperation(req.user, req.params.id, operation, realtimeHub);
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id/operations - Fetch processed operations for watermarking/reconciliation
router.get('/:id/operations', (req, res, next) => {
  try {
    const sinceRevision = parseInt(req.query.sinceRevision || '0', 10);
    const knownIds = req.query.knownIds ? req.query.knownIds.split(',') : [];
    const result = operationSyncService.getOperationsSince(req.params.id, req.user.id, {
      sinceRevision,
      knownOperationIds: knownIds,
    });
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/heartbeat - Record member presence heartbeat
router.post('/:id/heartbeat', (req, res, next) => {
  try {
    const result = tripService.recordHeartbeat(req.params.id, req.user.id);
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id/completion-status - Detailed smart completion & member consent status
router.get('/:id/completion-status', (req, res, next) => {
  try {
    const status = tripService.getTripCompletionStatus(req.params.id, req.user.id, realtimeHub);
    res.status(200).json({ data: status });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/completion-requests - Request completion consent from specific member
router.post('/:id/completion-requests', (req, res, next) => {
  try {
    const { memberId } = req.body;
    const request = tripService.requestCompletionConsent(req.params.id, req.user.id, memberId, realtimeHub);
    res.status(201).json({ data: request });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/completion-requests/batch - Request completion consent from all unconfirmed members
router.post('/:id/completion-requests/batch', (req, res, next) => {
  try {
    const requests = tripService.batchRequestCompletionConsent(req.params.id, req.user.id, realtimeHub);
    res.status(200).json({ data: requests });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/completion-requests/:requestId/respond - Member responds to consent request
router.post('/:id/completion-requests/:requestId/respond', (req, res, next) => {
  try {
    const { response, note } = req.body;
    const updated = tripService.respondCompletionConsent(
      req.params.id,
      req.params.requestId,
      req.user.id,
      { response, note },
      realtimeHub
    );
    res.status(200).json({ data: updated });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id/completion-requests - List completion requests for a trip
router.get('/:id/completion-requests', (req, res, next) => {
  try {
    const requests = tripService.getCompletionRequests(req.params.id, req.user.id);
    res.status(200).json({ data: requests });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/reopen-request - Joined member requests owner to reopen deleted/completed trip
router.post('/:id/reopen-request', (req, res, next) => {
  try {
    const { reasonCategory, note } = req.body || {};
    const request = tripService.requestTripReopening(
      req.params.id,
      req.user.id,
      { reasonCategory: reasonCategory || 'OTHER', note: note || null, isDeletedTripRequest: true },
      realtimeHub
    );
    res.status(request.alreadyPending ? 200 : 201).json({ data: request });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/reopen - Creator-only direct reopen of a deleted/completed trip
router.post('/:id/reopen', (req, res, next) => {
  try {
    const { requestId } = req.body || {};
    const trip = tripService.reopenTrip(
      req.params.id,
      req.user.id,
      { requestId: requestId || null },
      realtimeHub
    );
    res.status(200).json({ data: trip });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/reopening-requests - Member requests reopening a completed trip
router.post('/:id/reopening-requests', (req, res, next) => {
  try {
    const { reasonCategory, note } = req.body;
    const request = tripService.requestTripReopening(
      req.params.id,
      req.user.id,
      { reasonCategory, note },
      realtimeHub
    );
    res.status(201).json({ data: request });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/reopening-requests/:requestId/review - Owner reviews reopening request
router.post('/:id/reopening-requests/:requestId/review', (req, res, next) => {
  try {
    const { action, reviewNote } = req.body;
    const result = tripService.reviewTripReopening(
      req.params.id,
      req.params.requestId,
      req.user.id,
      { action, reviewNote },
      realtimeHub
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id/reopening-requests - List reopening requests
router.get('/:id/reopening-requests', (req, res, next) => {
  try {
    const requests = tripService.getReopeningRequests(req.params.id, req.user.id);
    res.status(200).json({ data: requests });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id/lifecycle-history - Audit log of trip transitions
router.get('/:id/lifecycle-history', (req, res, next) => {
  try {
    const history = tripService.getLifecycleHistory(req.params.id, req.user.id);
    res.status(200).json({ data: history });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/request-completion-sync - Broadcast TRIP_COMPLETION_REQUESTED & push alert to un-synced members
router.post('/:id/request-completion-sync', async (req, res, next) => {
  try {
    const { unSyncedMemberIds, skippedMemberIds } = req.body || {};
    const result = await tripService.requestCompletionSync(
      req.params.id,
      req.user.id,
      { unSyncedMemberIds, skippedMemberIds },
      realtimeHub
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/complete - Complete trip with sync verification & optional force mode
router.post('/:id/complete', (req, res, next) => {
  try {
    const { completionMode, expectedRevision, isOwnerOnline, skippedMemberIds, forceComplete } = req.body || {};
    const trip = tripService.completeTrip(
      req.params.id,
      req.user.id,
      { completionMode, expectedRevision, isOwnerOnline, skippedMemberIds, forceComplete },
      realtimeHub
    );
    res.status(200).json({ data: trip });
  } catch (e) {
    next(e);
  }
});

// PATCH /api/trips/:id/lifecycle - Update trip lifecycle (e.g. complete trip)
router.patch('/:id/lifecycle', (req, res, next) => {
  try {
    const { lifecycleState, completionMode, expectedRevision } = req.body;
    if (lifecycleState === 'completed' || lifecycleState === 'completed_with_pending_changes') {
      const trip = tripService.completeTrip(
        req.params.id,
        req.user.id,
        { completionMode: completionMode || (lifecycleState === 'completed_with_pending_changes' ? 'FORCED_WITH_PENDING_SYNC' : 'NORMAL'), expectedRevision },
        realtimeHub
      );
      return res.status(200).json({ data: trip });
    }
    const trip = tripService.updateLifecycle(req.params.id, req.user.id, lifecycleState, realtimeHub);
    res.status(200).json({ data: trip });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/members - Add member to trip
router.post('/:id/members', (req, res, next) => {
  try {
    const { id, userId, displayName, claimToken, isVirtual, clientMutationId, client_mutation_id } = req.body;
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const alreadyProcessed = effectiveClientMutationId
      ? Boolean(db.getProcessedMutation(String(effectiveClientMutationId).trim()))
      : false;
    const result = tripService.addMember(
      req.params.id,
      req.user.id,
      { id, userId, displayName, claimToken, isVirtual, clientMutationId: effectiveClientMutationId },
      realtimeHub
    );
    res.status(alreadyProcessed ? 200 : 201).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/leave - Leave trip and convert member to VIRTUAL (zero ledger loss)
router.post('/:id/leave', (req, res, next) => {
  try {
    const { clientMutationId, client_mutation_id } = req.body || {};
    const effectiveClientMutationId =
      clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = tripService.leaveTrip(
      req.params.id,
      req.user.id,
      { clientMutationId: effectiveClientMutationId },
      realtimeHub
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// PATCH /api/trips/:id/members/:memberId - Rename an unclaimed member
router.patch('/:id/members/:memberId', (req, res, next) => {
  try {
    const { displayName, clientMutationId, client_mutation_id } = req.body || {};
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = tripService.renameMember(
      req.params.id,
      req.user.id,
      req.params.memberId,
      displayName,
      realtimeHub,
      { clientMutationId: effectiveClientMutationId }
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/members/:memberId/convert-virtual - Convert an inactive/uninstalled member to a Virtual Member
router.post('/:id/members/:memberId/convert-virtual', (req, res, next) => {
  try {
    const trip = tripService.convertMemberToVirtual(req.params.id, req.user.id, req.params.memberId, realtimeHub);
    res.status(200).json({ data: trip });
  } catch (e) {
    next(e);
  }
});

// DELETE /api/trips/:id/members/:memberId - Remove an eligible member with zero financial activity
router.delete('/:id/members/:memberId', (req, res, next) => {
  try {
    const trip = tripService.removeMember(req.params.id, req.user.id, req.params.memberId, realtimeHub);
    res.status(200).json({ data: trip });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/members/merge - Merge two duplicate members into a canonical member
router.post('/:id/members/merge', (req, res, next) => {
  try {
    const { sourceMemberId, canonicalMemberId, targetMemberId, operationId } = req.body || {};
    const trip = tripService.mergeMembers(
      req.params.id,
      req.user.id,
      {
        sourceMemberId,
        canonicalMemberId: canonicalMemberId || targetMemberId,
        operationId,
      },
      realtimeHub
    );
    res.status(200).json({ data: trip });
  } catch (e) {
    next(e);
  }
});


// POST /api/trips/:id/settle - Canonical top-level settlement endpoint with idempotency
router.post('/:id/settle', (req, res, next) => {
  try {
    const settlementService = require('../services/settlement_service');
    const { id, clientMutationId, client_mutation_id, fromMemberId, toMemberId, amountInPaise, paymentReference, recipientUpiId, status, note } = req.body;
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = settlementService.recordSettlement(
      req.user,
      req.params.id,
      { id, clientMutationId: effectiveClientMutationId, fromMemberId, toMemberId, amountInPaise, paymentReference, recipientUpiId, status, note },
      realtimeHub
    );
    res.status(result.idempotentReplay ? 200 : 201).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/settlements - Record a settlement transfer
router.post('/:id/settlements', (req, res, next) => {
  try {
    const settlementService = require('../services/settlement_service');
    const { id, clientMutationId, client_mutation_id, fromMemberId, toMemberId, amountInPaise, paymentReference, recipientUpiId, status, note } = req.body;
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = settlementService.recordSettlement(
      req.user,
      req.params.id,
      { id, clientMutationId: effectiveClientMutationId, fromMemberId, toMemberId, amountInPaise, paymentReference, recipientUpiId, status, note },
      realtimeHub
    );
    res.status(result.idempotentReplay ? 200 : 201).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/settlements/:settlementId/confirm - Confirm settlement payment received
router.post('/:id/settlements/:settlementId/confirm', (req, res, next) => {
  try {
    const settlementService = require('../services/settlement_service');
    const { clientMutationId, client_mutation_id } = req.body || {};
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = settlementService.confirmSettlement(
      req.user,
      req.params.id,
      req.params.settlementId,
      realtimeHub,
      { clientMutationId: effectiveClientMutationId }
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/settlements/:settlementId/dispute - Dispute settlement payment not received
router.post('/:id/settlements/:settlementId/dispute', (req, res, next) => {
  try {
    const settlementService = require('../services/settlement_service');
    const { reason, clientMutationId, client_mutation_id } = req.body || {};
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = settlementService.disputeSettlement(
      req.user,
      req.params.id,
      req.params.settlementId,
      { reason, clientMutationId: effectiveClientMutationId },
      realtimeHub
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/settlements/:settlementId/proof - Submit payment proof for disputed or pending settlement
router.post('/:id/settlements/:settlementId/proof', (req, res, next) => {
  try {
    const settlementService = require('../services/settlement_service');
    const { transactionRef, proofImageUrl, proofNote, clientMutationId, client_mutation_id } = req.body || {};
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = settlementService.submitPaymentProof(
      req.user,
      req.params.id,
      req.params.settlementId,
      { transactionRef, proofImageUrl, proofNote, clientMutationId: effectiveClientMutationId },
      realtimeHub
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/settlements/:settlementId/resend-alert - Payer manually resends confirmation alert after 10m cooldown
router.post('/:id/settlements/:settlementId/resend-alert', (req, res, next) => {
  try {
    const settlementService = require('../services/settlement_service');
    const result = settlementService.resendAlert(
      req.user,
      req.params.id,
      req.params.settlementId,
      realtimeHub
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id/settlements - Get all recorded settlements
router.get('/:id/settlements', (req, res, next) => {
  try {
    const settlementService = require('../services/settlement_service');
    const settlements = settlementService.getSettlementsForTrip(req.user, req.params.id);
    res.status(200).json({ data: settlements });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:id/activity - Get chronological activity logs with optional pagination
router.get('/:id/activity', (req, res, next) => {
  try {
    const { limit, offset } = req.query;
    const logs = tripService.getActivityLogs(req.params.id, req.user.id, { limit, offset });
    res.status(200).json({ data: logs });
  } catch (e) {
    next(e);
  }
});

// Journey Moments Endpoints
// GET /api/trips/:id/moments - Get chronological journey moments
router.get('/:id/moments', (req, res, next) => {
  try {
    const journeyService = require('../services/journey_service');
    const moments = journeyService.getTripMoments(req.user, req.params.id);
    res.status(200).json({ data: moments });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:id/moments - Create journey moment
router.post('/:id/moments', (req, res, next) => {
  try {
    const journeyService = require('../services/journey_service');
    const moment = journeyService.createMoment(req.user, req.params.id, req.body, realtimeHub);
    res.status(201).json({ data: moment });
  } catch (e) {
    next(e);
  }
});

// PUT /api/trips/:id/moments/:momentId - Update journey moment
router.put('/:id/moments/:momentId', (req, res, next) => {
  try {
    const journeyService = require('../services/journey_service');
    const moment = journeyService.updateMoment(req.user, req.params.id, req.params.momentId, req.body, realtimeHub);
    res.status(200).json({ data: moment });
  } catch (e) {
    next(e);
  }
});

// DELETE /api/trips/:id/moments/:momentId - Delete journey moment
router.delete('/:id/moments/:momentId', (req, res, next) => {
  try {
    const journeyService = require('../services/journey_service');
    const result = journeyService.deleteMoment(req.user, req.params.id, req.params.momentId, realtimeHub);
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// DELETE /api/trips/:id - Creator-only soft delete (bin) or permanent purge (?permanent=true)
router.delete('/:id', (req, res, next) => {
  try {
    const clientMutationId =
      (req.body && req.body.clientMutationId) ||
      req.headers['x-client-mutation-id'] ||
      null;
    const permanent =
      req.query.permanent === 'true' ||
      req.query.permanent === '1' ||
      Boolean(req.body && req.body.permanent === true);
    const result = tripService.deleteTrip(
      req.params.id,
      req.user.id,
      { clientMutationId, permanent },
      realtimeHub
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

module.exports = router;
