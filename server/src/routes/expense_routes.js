const express = require('express');
const expenseService = require('../services/expense_service');
const { authMiddleware } = require('../middleware/auth');
const { realtimeHub } = require('../realtime/websocket_hub');

const router = express.Router({ mergeParams: true });

router.use(authMiddleware);

// GET /api/trips/:tripId/expenses
router.get('/', (req, res, next) => {
  try {
    const expenses = expenseService.getExpenses(req.params.tripId, req.user.id);
    res.status(200).json({ data: expenses });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:tripId/expenses/balance/summary
// Must be registered BEFORE /:expenseId to prevent Express from matching
// "balance" as an expenseId param.
router.get('/balance/summary', (req, res, next) => {
  try {
    const summary = expenseService.getBalanceSummary(req.params.tripId, req.user.id);
    res.status(200).json({ data: summary });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:tripId/expenses
router.post('/', (req, res, next) => {
  try {
    const {
      id,
      clientMutationId,
      client_mutation_id,
      title,
      amountInPaise,
      category,
      paidById,
      paidByMap,
      splitType,
      splits,
      voiceTranscript,
      receiptUrl,
      isPartialPaymentEnabled,
      paidAmountInPaise,
      remainingAmountInPaise,
      paymentStatus,
      partialPayments,
      remainingCustodianMemberId,
    } = req.body;
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;

    const result = expenseService.createExpense(
      req.user,
      req.params.tripId,
      {
        id,
        clientMutationId: effectiveClientMutationId,
        title,
        amountInPaise,
        category,
        paidById,
        paidByMap,
        splitType,
        splits,
        voiceTranscript,
        receiptUrl,
        isPartialPaymentEnabled,
        paidAmountInPaise,
        remainingAmountInPaise,
        paymentStatus,
        partialPayments,
        remainingCustodianMemberId,
      },
      realtimeHub
    );

    res.status(result.idempotentReplay ? 200 : 201).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// PUT /api/trips/:tripId/expenses/:expenseId
router.put('/:expenseId', (req, res, next) => {
  try {
    const {
      clientMutationId,
      client_mutation_id,
      title,
      amountInPaise,
      amount,
      category,
      paidById,
      paidByMap,
      splitType,
      splits,
      voiceTranscript,
      receiptUrl,
      updatedAt,
      baseExpense,
      isPartialPaymentEnabled,
      paidAmountInPaise,
      remainingAmountInPaise,
      paymentStatus,
      partialPayments,
      remainingCustodianMemberId,
    } = req.body;
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const effectiveAmountInPaise = amountInPaise !== undefined
      ? amountInPaise
      : (amount !== undefined && !isNaN(Number(amount)) ? Math.round(Number(amount) * 100) : undefined);
    const result = expenseService.updateExpense(
      req.user,
      req.params.tripId,
      req.params.expenseId,
      {
        clientMutationId: effectiveClientMutationId,
        title,
        amountInPaise: effectiveAmountInPaise,
        amount,
        category,
        paidById,
        paidByMap,
        splitType,
        splits,
        voiceTranscript,
        receiptUrl,
        updatedAt,
        baseExpense,
        isPartialPaymentEnabled,
        paidAmountInPaise,
        remainingAmountInPaise,
        paymentStatus,
        partialPayments,
        remainingCustodianMemberId,
      },
      realtimeHub
    );

    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// GET /api/trips/:tripId/expenses/:expenseId/partial-payments
router.get('/:expenseId/partial-payments', (req, res, next) => {
  try {
    const payments = expenseService.getPartialPayments(req.params.tripId, req.params.expenseId, req.user.id);
    res.status(200).json({ data: payments });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:tripId/expenses/:expenseId/partial-payments
router.post('/:expenseId/partial-payments', (req, res, next) => {
  try {
    const { id, clientMutationId, client_mutation_id, paidByMemberId, amountInPaise, note, paymentMethod, paidAt } = req.body;
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = expenseService.recordPartialPayment(
      req.user,
      req.params.tripId,
      req.params.expenseId,
      { id, clientMutationId: effectiveClientMutationId, paidByMemberId, amountInPaise, note, paymentMethod, paidAt },
      realtimeHub
    );
    res.status(result.idempotentReplay ? 200 : 201).json({ data: result });
  } catch (e) {
    next(e);
  }
});

function handleTransferCustody(req, res, next) {
  try {
    const {
      newCustodianMemberId,
      targetMemberId,
      clientMutationId,
      client_mutation_id,
    } = req.body || {};
    const effectiveClientMutationId =
      clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = expenseService.transferRemainingCustody(
      req.user,
      req.params.tripId,
      req.params.expenseId,
      {
        newCustodianMemberId: targetMemberId || newCustodianMemberId,
        targetMemberId,
        clientMutationId: effectiveClientMutationId,
      },
      realtimeHub
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
}

// POST /api/trips/:tripId/expenses/:expenseId/transfer-custody
router.post('/:expenseId/transfer-custody', handleTransferCustody);

// PATCH /api/trips/:tripId/expenses/:expenseId/custody
router.patch('/:expenseId/custody', handleTransferCustody);

// DELETE /api/trips/:tripId/expenses/:expenseId
router.delete('/:expenseId', (req, res, next) => {
  try {
    const body = req.body || {};
    const effectiveClientMutationId = body.clientMutationId || body.client_mutation_id || req.headers['x-idempotency-key'] || null;
    const result = expenseService.deleteExpense(
      req.params.tripId,
      req.params.expenseId,
      req.user,
      realtimeHub,
      { clientMutationId: effectiveClientMutationId }
    );
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// POST /api/trips/:tripId/expenses/settle
router.post('/settle', (req, res, next) => {
  try {
    const { id, clientMutationId, client_mutation_id, fromMemberId, toMemberId, amountInPaise, paymentReference, note } = req.body;
    const effectiveClientMutationId = clientMutationId || client_mutation_id || req.headers['x-idempotency-key'] || null;
    const settlementService = require('../services/settlement_service');
    const result = settlementService.recordSettlement(
      req.user,
      req.params.tripId,
      {
        id,
        clientMutationId: effectiveClientMutationId,
        fromMemberId,
        toMemberId,
        amountInPaise,
        paymentReference,
        note,
      },
      realtimeHub
    );
    res.status(result.idempotentReplay ? 200 : 201).json({ data: result });
  } catch (e) {
    next(e);
  }
});

module.exports = router;
