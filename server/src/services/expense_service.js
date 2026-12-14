const crypto = require('crypto');
const { db } = require('../db/database');
const { dbManager } = require('../db/db_manager');
const { AppError } = require('../middleware/error_handler');
const settlementService = require('./settlement_service');

class ExpenseService {
  constructor(adapter = null) {
    this.adapter = adapter || dbManager.getAdapter();
  }

  /**
   * Reopens a completed/settled trip back to active when a financial mutation occurs.
   */
  _reopenIfCompleted(trip, now) {
    if (trip.isDeletedByCreator) {
      throw AppError.forbidden('This trip was deleted by the creator and is a read-only archive');
    }
    if (
      trip.lifecycleState === 'completed' ||
      trip.lifecycleState === 'completed_with_pending_changes' ||
      trip.lifecycleState === 'settled'
    ) {
      db.update('trips', trip.id, { lifecycleState: 'active', updatedAt: now });
      return true;
    }
    return false;
  }

  /**
   * Pure integer Hamilton (largest-remainder) proration guaranteeing exact paise sum equality
   * for partial/advance expense settlement computation.
   */
  prorateSplitsForPaidAmount(totalAmountInPaise, paidAmountInPaise, splits, priorityMemberId = null) {
    if (!Array.isArray(splits) || splits.length === 0) return [];
    if (paidAmountInPaise <= 0 || totalAmountInPaise <= 0) {
      return splits.map((s) => ({ ...s, amountInPaise: 0 }));
    }
    if (paidAmountInPaise >= totalAmountInPaise) {
      return splits;
    }

    const splitSum = splits.reduce((acc, s) => acc + (s.amountInPaise || 0), 0);
    const denominator = splitSum > 0 ? splitSum : totalAmountInPaise;

    const baseShares = [];
    const remainders = [];
    let allocatedTotal = 0;

    for (const split of splits) {
      const share = split.amountInPaise || 0;
      const numerator = share * paidAmountInPaise;
      const base = Math.floor(numerator / denominator);
      const rem = numerator % denominator;
      baseShares.push(base);
      remainders.push(rem);
      allocatedTotal += base;
    }

    const deficit = paidAmountInPaise - allocatedTotal;
    if (deficit > 0) {
      const indices = splits.map((_, i) => i);
      indices.sort((a, b) => {
        if (remainders[b] !== remainders[a]) {
          return remainders[b] - remainders[a];
        }
        if (priorityMemberId) {
          const aPri = splits[a].memberId === priorityMemberId;
          const bPri = splits[b].memberId === priorityMemberId;
          if (aPri !== bPri) return aPri ? -1 : 1;
        }
        return a - b;
      });
      for (let k = 0; k < deficit && k < indices.length; k++) {
        baseShares[indices[k]] += 1;
      }
    }

    return splits.map((s, i) => ({
      ...s,
      amountInPaise: baseShares[i],
    }));
  }

  _resolvePlaceholderDisplayName(tripId, memberId, preferredName = null) {
    const isSynthetic = (n) =>
      !n || !String(n).trim() || /^Member(\s+[a-zA-Z0-9_-]{4,})?(\s*\(fast\))?$/i.test(String(n).trim());
    if (!isSynthetic(preferredName)) return String(preferredName).trim();

    const user = memberId ? db.get('users', memberId) : null;
    if (user && !isSynthetic(user.displayName)) return user.displayName.trim();

    if (tripId && memberId) {
      const exp = db.findOne(
        'expenses',
        (e) => e.tripId === tripId && e.paidById === memberId && !isSynthetic(e.paidByName)
      );
      if (exp) return exp.paidByName.trim();

      const stlFrom = db.findOne(
        'settlements',
        (s) => s.tripId === tripId && s.fromMemberId === memberId && !isSynthetic(s.payerName)
      );
      if (stlFrom) return stlFrom.payerName.trim();

      const stlTo = db.findOne(
        'settlements',
        (s) => s.tripId === tripId && s.toMemberId === memberId && !isSynthetic(s.recipientName)
      );
      if (stlTo) return stlTo.recipientName.trim();
    }

    return 'Traveler';
  }

  derivePaymentStatus({ amountInPaise, paidAmountInPaise, isPartialPaymentEnabled }) {
    if (!isPartialPaymentEnabled) return 'paid_full';
    if (paidAmountInPaise <= 0) return 'unpaid';
    if (paidAmountInPaise >= amountInPaise) return 'paid_full';
    return 'partially_paid';
  }

  /**
   * Deterministic field-level 3-way merge parity with Flutter `ExpenseMerge.mergeExpenses()`.
   * Tombstone deletions strictly take precedence and can never be resurrected.
   */
  mergeExpenses({ local, remote, base = null }) {
    if (!local) return remote;
    if (!remote) return local;

    if (local.isDeleted || remote.isDeleted || (base && base.isDeleted)) {
      const localTs = new Date(local.updatedAt || local.createdAt || 0).getTime();
      const remoteTs = new Date(remote.updatedAt || remote.createdAt || 0).getTime();
      const winner = localTs >= remoteTs ? local : remote;
      return { ...winner, isDeleted: true };
    }

    const localTs = new Date(local.updatedAt || local.createdAt || 0).getTime();
    const remoteTs = new Date(remote.updatedAt || remote.createdAt || 0).getTime();
    const isRemoteNewer = remoteTs > localTs;

    const pickField = (localVal, remoteVal, baseVal) => {
      if (base) {
        const localChanged = JSON.stringify(localVal ?? null) !== JSON.stringify(baseVal ?? null);
        const remoteChanged = JSON.stringify(remoteVal ?? null) !== JSON.stringify(baseVal ?? null);
        if (remoteChanged && !localChanged) return remoteVal;
        if (localChanged && !remoteChanged) return localVal;
        if (remoteChanged && localChanged) return isRemoteNewer ? remoteVal : localVal;
        return baseVal;
      }
      if (localVal === remoteVal) return localVal;
      if ((localVal === null || localVal === undefined || localVal === '') && remoteVal) {
        return remoteVal;
      }
      if ((remoteVal === null || remoteVal === undefined || remoteVal === '') && localVal) {
        return localVal;
      }
      return isRemoteNewer ? remoteVal : localVal;
    };

    const title = (pickField(local.title, remote.title, base?.title) || local.title || 'Expense').toString().trim();
    const category = pickField(local.category, remote.category, base?.category) || 'general';
    const location = pickField(local.location ?? null, remote.location ?? null, base?.location ?? null);
    const receiptUrl = pickField(local.receiptUrl ?? null, remote.receiptUrl ?? null, base?.receiptUrl ?? null);
    const voiceTranscript = pickField(
      local.voiceTranscript ?? null,
      remote.voiceTranscript ?? null,
      base?.voiceTranscript ?? null
    );

    const finGroupChanged = (a, b) => {
      if (!a || !b) return true;
      return a.amountInPaise !== b.amountInPaise ||
        a.paidById !== b.paidById ||
        a.splitType !== b.splitType ||
        JSON.stringify(a.splits || []) !== JSON.stringify(b.splits || []) ||
        JSON.stringify(a.paidByMap || null) !== JSON.stringify(b.paidByMap || null);
    };

    let finSource;
    if (base) {
      const localFinChanged = finGroupChanged(local, base);
      const remoteFinChanged = finGroupChanged(remote, base);
      if (remoteFinChanged && !localFinChanged) finSource = remote;
      else if (localFinChanged && !remoteFinChanged) finSource = local;
      else if (localFinChanged && remoteFinChanged) finSource = isRemoteNewer ? remote : local;
      else finSource = local;
    } else {
      finSource = finGroupChanged(local, remote) && isRemoteNewer ? remote : local;
    }

    const partialMap = new Map();
    for (const p of (local.partialPayments || [])) {
      if (p && p.id) partialMap.set(p.id, p);
    }
    for (const p of (remote.partialPayments || [])) {
      if (p && p.id) partialMap.set(p.id, p);
    }
    const mergedPartialPayments = Array.from(partialMap.values())
      .sort((a, b) => new Date(a.paidAt || 0) - new Date(b.paidAt || 0));

    const amountInPaise = finSource.amountInPaise;
    const partialEnabled = Boolean(
      local.isPartialPaymentEnabled || remote.isPartialPaymentEnabled || mergedPartialPayments.length > 0
    );
    let paidAmountInPaise = amountInPaise;
    if (partialEnabled) {
      if (mergedPartialPayments.length > 0) {
        const sum = mergedPartialPayments.reduce((s, p) => s + (Number(p.amountInPaise) || 0), 0);
        paidAmountInPaise = Math.max(0, Math.min(amountInPaise, sum));
      } else {
        const candidatePaid = isRemoteNewer
          ? (remote.paidAmountInPaise ?? local.paidAmountInPaise ?? amountInPaise)
          : (local.paidAmountInPaise ?? remote.paidAmountInPaise ?? amountInPaise);
        paidAmountInPaise = Math.max(0, Math.min(amountInPaise, candidatePaid));
      }
    }
    const remainingAmountInPaise = partialEnabled
      ? Math.max(0, amountInPaise - paidAmountInPaise)
      : 0;
    const paymentStatus = this.derivePaymentStatus({
      amountInPaise,
      paidAmountInPaise,
      isPartialPaymentEnabled: partialEnabled,
    });

    return {
      ...local,
      title,
      category,
      location,
      receiptUrl,
      voiceTranscript,
      amountInPaise,
      paidById: finSource.paidById,
      paidByMap: finSource.paidByMap ?? null,
      splitType: finSource.splitType || 'equal',
      splits: finSource.splits || [],
      isDeleted: false,
      isPartialPaymentEnabled: partialEnabled,
      paidAmountInPaise,
      remainingAmountInPaise,
      paymentStatus,
      partialPayments: mergedPartialPayments,
    };
  }

  _buildUpdatedPaidByMapFromLedger(ledger, fallbackPayerId, paidAmountInPaise) {
    if (!Array.isArray(ledger) || ledger.length === 0) {
      return null;
    }
    const map = {};
    let sum = 0;
    for (const p of ledger) {
      if (p.paidByMemberId && p.amountInPaise > 0) {
        map[p.paidByMemberId] = (map[p.paidByMemberId] || 0) + p.amountInPaise;
        sum += p.amountInPaise;
      }
    }
    if (sum === paidAmountInPaise && Object.keys(map).length > 0) {
      return map;
    }
    return fallbackPayerId && paidAmountInPaise > 0 ? { [fallbackPayerId]: paidAmountInPaise } : null;
  }

  createExpense(user, tripId, {
    id = null,
    clientMutationId = null,
    title,
    amountInPaise,
    category = 'general',
    paidById,
    paidByMap = null,
    splitType = 'equal',
    splits = [],
    voiceTranscript = null,
    receiptUrl = null,
    isPartialPaymentEnabled = false,
    paidAmountInPaise = undefined,
    partialPayments = null,
    remainingCustodianMemberId = null,
  }, realtimeHub = null) {
    return db.runInTransaction(() => {
      const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
      if (cleanMutationId) {
        const processed = db.getProcessedMutation(cleanMutationId);
        if (processed) {
          const canonicalExpense = processed.entityId
            ? db.get('expenses', processed.entityId)
            : (id ? db.get('expenses', id) : null);
          if (canonicalExpense) {
            const balanceSummary = this.getBalanceSummary(tripId, user.id);
            return { expense: canonicalExpense, balanceSummary, idempotentReplay: true };
          }
          if (processed.result) {
            return { ...processed.result, idempotentReplay: true };
          }
        }
      }

      // Idempotency: return existing expense if already created with this ID (including soft-deleted tombstones — NEVER resurrect)
      if (id) {
        const existing = db.get('expenses', id);
        if (existing && existing.tripId === tripId) {
          if (cleanMutationId) {
            db.recordProcessedMutation({
              clientMutationId: cleanMutationId,
              tripId,
              entityId: existing.id,
              entityType: 'expense',
              operationType: 'addExpense',
              actorUserId: user.id,
              result: { expense: existing },
            });
          }
          const balanceSummary = this.getBalanceSummary(tripId, user.id);
          return { expense: existing, balanceSummary, idempotentReplay: true };
        }
      }
    if (!title || !title.trim()) {
      throw AppError.badRequest('Expense title is required');
    }

    if (!Number.isSafeInteger(amountInPaise) || amountInPaise <= 0) {
      throw AppError.badRequest('Amount must be a positive safe integer in smallest currency units (paise)');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    let authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    const now = new Date().toISOString();
    if (!authMember && trip.creatorId === user.id) {
      // Auto-heal missing creator membership
      authMember = {
        id: `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`,
        tripId,
        userId: user.id,
        displayName: user.displayName || 'Creator',
        role: 'creator',
        isVirtual: false,
        joinedAt: now,
      };
      db.insert('trip_members', authMember);
    }
    if (!authMember) throw AppError.forbidden('You are not a member of this trip');

    // Lifecycle check & late expense handling
    const isLateReconciled = this._reopenIfCompleted(trip, now);

    // Helper to resolve member across id, userId, mergedIntoMemberId, or display name
    const findMemberInTrip = (idOrUserId) => {
      if (!idOrUserId) return null;
      let found = db.findOne('trip_members', (m) =>
        m.tripId === tripId && (m.id === idOrUserId || m.userId === idOrUserId || m.mergedIntoMemberId === idOrUserId)
      );
      if (found) return found;

      if (typeof idOrUserId === 'string' && idOrUserId.trim().length > 0) {
        found = db.findOne('trip_members', (m) =>
          m.tripId === tripId && m.displayName && m.displayName.trim().toLowerCase() === idOrUserId.trim().toLowerCase()
        );
        if (found) return found;
      }
      return null;
    };

    // Verify payer member exists in trip or validate multi-payer allocation
    const partialEnabled = Boolean(isPartialPaymentEnabled);
    let effectivePaidPaise = amountInPaise;
    if (partialEnabled) {
      if (paidAmountInPaise !== undefined && paidAmountInPaise !== null) {
        if (!Number.isInteger(paidAmountInPaise) || paidAmountInPaise < 0) {
          throw AppError.badRequest('paidAmountInPaise must be a non-negative integer in paise');
        }
        if (paidAmountInPaise > amountInPaise) {
          throw AppError.badRequest(
            `Paid amount (${paidAmountInPaise}p) cannot exceed total expense amount (${amountInPaise}p)`
          );
        }
        effectivePaidPaise = paidAmountInPaise;
      } else if (Array.isArray(partialPayments)) {
        effectivePaidPaise = partialPayments.reduce((s, p) => s + (Number(p.amountInPaise) || 0), 0);
        if (effectivePaidPaise > amountInPaise) {
          throw AppError.badRequest(
            `Partial payments sum (${effectivePaidPaise}p) cannot exceed total expense amount (${amountInPaise}p)`
          );
        }
      }
    }
    const effectiveRemainingPaise = partialEnabled ? amountInPaise - effectivePaidPaise : 0;
    const paymentStatus = this.derivePaymentStatus({
      amountInPaise,
      paidAmountInPaise: effectivePaidPaise,
      isPartialPaymentEnabled: partialEnabled,
    });

    let validatedPaidByMap = null;
    let payerMember = null;

    if (paidByMap && typeof paidByMap === 'object' && Object.keys(paidByMap).length > 0) {
      let paidBySum = 0;
      validatedPaidByMap = {};
      for (const [pId, amt] of Object.entries(paidByMap)) {
        let member = findMemberInTrip(pId);
        if (!member) {
          member = {
            id: pId,
            tripId,
            displayName: this._resolvePlaceholderDisplayName(tripId, pId),
            role: 'member',
            isVirtual: true,
            claimToken: `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
            joinedAt: now,
          };
          db.insert('trip_members', member);
        }
        const numAmt = Number(amt);
        if (!Number.isInteger(numAmt) || numAmt < 0) {
          throw AppError.badRequest(`Amount for payer ${pId} must be a non-negative integer in paise`);
        }
        paidBySum += numAmt;
        validatedPaidByMap[member.id] = numAmt;
      }
      const expectedPayerSum = partialEnabled ? effectivePaidPaise : amountInPaise;
      if (paidBySum !== expectedPayerSum) {
        throw AppError.badRequest(
          `Paid sum mismatch: Expected ₹${(expectedPayerSum / 100).toFixed(2)} (${expectedPayerSum}p) but payers sum to ₹${(paidBySum / 100).toFixed(2)} (${paidBySum}p)`
        );
      }
      if (paidById) {
        payerMember = findMemberInTrip(paidById);
      }
      if (!payerMember && Object.keys(validatedPaidByMap).length > 0) {
        const firstPayerId = Object.keys(validatedPaidByMap)[0];
        payerMember = db.get('trip_members', firstPayerId);
      }
    } else {
      payerMember = findMemberInTrip(paidById);
    }

    if (!payerMember) {
      if (paidById) {
        payerMember = {
          id: paidById,
          tripId,
          displayName: this._resolvePlaceholderDisplayName(tripId, paidById),
          role: 'member',
          isVirtual: true,
          claimToken: `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
          joinedAt: now,
        };
        db.insert('trip_members', payerMember);
      } else {
        payerMember = authMember;
      }
    }

    if (!Array.isArray(splits) || splits.length === 0) {
      // Auto-generate equal splits among current trip members if splits omitted
      const tripMembers = db.find('trip_members', (m) => m.tripId === tripId && !m.isDeleted && m.status !== 'merged');
      const targetMembers = tripMembers.length > 0 ? tripMembers : [payerMember];
      const count = targetMembers.length;
      const baseShare = Math.floor(amountInPaise / count);
      let remainder = amountInPaise - (baseShare * count);
      splits = targetMembers.map((m, idx) => ({
        memberId: m.id,
        amountInPaise: baseShare + (idx === 0 ? remainder : 0),
      }));
    }

    // Server-Side Financial Validation: Sum of splits must strictly equal total amount
    let splitSum = 0;
    const validatedSplits = [];

    for (const split of splits) {
      if (!split.memberId) {
        throw AppError.badRequest('Each split must specify a valid memberId');
      }

      let member = findMemberInTrip(split.memberId);
      if (!member && split.displayName) {
        member = findMemberInTrip(split.displayName);
      }
      if (!member) {
        member = {
          id: split.memberId,
          tripId,
          displayName: this._resolvePlaceholderDisplayName(tripId, split.memberId, split.displayName),
          role: 'member',
          isVirtual: true,
          claimToken: `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
          joinedAt: now,
        };
        db.insert('trip_members', member);
      }

      if (!Number.isInteger(split.amountInPaise) || split.amountInPaise < 0) {
        throw AppError.badRequest('Each split amount must be a non-negative integer in paise');
      }

      splitSum += split.amountInPaise;
      validatedSplits.push({
        memberId: member.id,
        amountInPaise: split.amountInPaise,
        shares: typeof split.shares === 'number' ? split.shares : null,
        percentage: typeof split.percentage === 'number' ? split.percentage : null,
      });
    }

    if (splitSum !== amountInPaise) {
      throw AppError.badRequest(
        `Split sum mismatch: Total is ₹${(amountInPaise / 100).toFixed(2)} (${amountInPaise}p) but splits sum to ₹${(splitSum / 100).toFixed(2)} (${splitSum}p)`
      );
    }

    const newRevision = (trip.revision || 1) + 1;
    const expenseId = id || `exp_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`;
    const persistedPartialPayments = [];
    if (partialEnabled) {
      if (Array.isArray(partialPayments) && partialPayments.length > 0) {
        for (const rawP of partialPayments) {
          const pAmt = Number(rawP.amountInPaise);
          if (!Number.isInteger(pAmt) || pAmt <= 0) {
            throw AppError.badRequest('Each partial payment entry must have a positive integer amountInPaise');
          }
          const resolvedPayer = findMemberInTrip(rawP.paidByMemberId || payerMember.id) || payerMember;
          const rec = {
            id: rawP.id || `epp_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`,
            expenseId,
            tripId,
            paidByMemberId: resolvedPayer.id,
            amountInPaise: pAmt,
            note: rawP.note || 'Advance payment',
            paymentMethod: rawP.paymentMethod || 'direct',
            paidAt: rawP.paidAt || now,
            createdAt: rawP.createdAt || now,
          };
          db.insert('expense_partial_payments', rec);
          persistedPartialPayments.push(rec);
        }
      } else if (effectivePaidPaise > 0) {
        if (validatedPaidByMap && Object.keys(validatedPaidByMap).length > 0) {
          for (const [pId, pAmt] of Object.entries(validatedPaidByMap)) {
            if (pAmt <= 0) continue;
            const rec = {
              id: `epp_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`,
              expenseId,
              tripId,
              paidByMemberId: pId,
              amountInPaise: pAmt,
              note: 'Advance payment',
              paymentMethod: 'direct',
              paidAt: now,
              createdAt: now,
            };
            db.insert('expense_partial_payments', rec);
            persistedPartialPayments.push(rec);
          }
        } else {
          const rec = {
            id: `epp_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`,
            expenseId,
            tripId,
            paidByMemberId: payerMember.id,
            amountInPaise: effectivePaidPaise,
            note: 'Advance payment',
            paymentMethod: 'direct',
            paidAt: now,
            createdAt: now,
          };
          db.insert('expense_partial_payments', rec);
          persistedPartialPayments.push(rec);
        }
      }
    }

    const expense = {
      id: expenseId,
      tripId,
      clientMutationId: clientMutationId ? String(clientMutationId).trim() : null,
      title: title.trim(),
      amountInPaise,
      category,
      paidById: payerMember.id,
      paidByMap: validatedPaidByMap,
      splitType,
      splits: validatedSplits,
      voiceTranscript: voiceTranscript || null,
      receiptUrl: receiptUrl || null,
      isDeleted: false,
      isPartialPaymentEnabled: partialEnabled,
      paidAmountInPaise: effectivePaidPaise,
      remainingAmountInPaise: effectiveRemainingPaise,
      paymentStatus,
      remainingCustodianMemberId: partialEnabled
        ? (remainingCustodianMemberId || payerMember.id)
        : null,
      partialPayments: persistedPartialPayments,
      isLateReconciled,
      createdByUserId: user.id,
      createdAt: now,
      updatedAt: now,
    };

    db.insert('expenses', expense);
    db.update('trips', tripId, { updatedAt: now, revision: newRevision });
    // Update user's member lastSyncedRevision and lastSeenAt
    db.update('trip_members', authMember.id, { lastSyncedRevision: newRevision, lastSeenAt: now });

    if (clientMutationId && String(clientMutationId).trim()) {
      db.recordProcessedMutation({
        clientMutationId: String(clientMutationId).trim(),
        tripId,
        entityId: expense.id,
        entityType: 'expense',
        operationType: 'addExpense',
        actorUserId: user.id,
        result: { expense },
      });
    }

    // Automatic Journey / Memory Enrichment for Split + Journey trips
    if (trip.tripMode === 'split_and_journey') {
      try {
        const journeyService = require('./journey_service');
        const categoryEmojis = {
          food: '🍴',
          transport: '🚆',
          stay: '🏨',
          drinks: '☕',
          activities: '🎟️',
          shopping: '🛍️',
          groceries: '🛒',
          general: '📍',
        };
        const emoji = categoryEmojis[category] || '📍';

        journeyService.createMoment(user, tripId, {
          title: `${emoji} ${title.trim()}`,
          placeName: title.trim(),
          note: `Expense ₹${(amountInPaise / 100).toFixed(2)} paid by ${payerMember.displayName}`,
          expenseId: expense.id,
          occurredAt: now,
        }, realtimeHub);
      } catch (err) {
        // Non-blocking journey enrichment
      }
    }

    const tripService = require('./trip_service');
    tripService.logActivity(tripId, {
      type: 'expense_added',
      actorId: user.id,
      actorName: authMember.displayName,
      description: `${authMember.displayName} added "${title.trim()}" for ₹${(amountInPaise / 100).toFixed(2)}`,
      metadata: { expenseId: expense.id, amountInPaise },
    });

    const balanceSummary = this.getBalanceSummary(tripId, user.id);

    try {
      const notificationService = require('./notification_service');
      notificationService.notifyExpenseCreated({
        actor: user,
        trip,
        expense,
        authMember,
        realtimeHub,
      });
    } catch (err) {
      console.warn('[ExpenseService] notifyExpenseCreated notice:', err.message);
    }

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'expense_added', {
        tripId,
        expense,
        balanceSummary,
      });
    }

    return { expense, balanceSummary };
    });
  }

  updateExpense(user, tripId, expenseId, { clientMutationId = null, title, amountInPaise, amount, category = 'general', paidById, paidByMap = null, splitType = 'equal', splits = [], voiceTranscript, receiptUrl, updatedAt: clientUpdatedAt = null, baseExpense = null, isPartialPaymentEnabled = undefined, paidAmountInPaise = undefined, partialPayments = undefined, remainingCustodianMemberId = undefined }, realtimeHub = null) {
    return db.runInTransaction(() => {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const canonicalExpense = db.get('expenses', processed.entityId || expenseId);
        if (canonicalExpense) {
          const balanceSummary = this.getBalanceSummary(tripId, user.id);
          return { expense: canonicalExpense, balanceSummary, idempotentReplay: true };
        }
      }
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    let authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    const now = new Date().toISOString();
    if (!authMember && trip.creatorId === user.id) {
      authMember = {
        id: `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`,
        tripId,
        userId: user.id,
        displayName: user.displayName || 'Creator',
        role: 'creator',
        isVirtual: false,
        joinedAt: now,
      };
      db.insert('trip_members', authMember);
    }
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    this._reopenIfCompleted(trip, now);

    const existing = db.get('expenses', expenseId);
    // Strict Tombstone Rule: a deleted expense CANNOT be resurrected by stale updates
    if (existing && existing.tripId === tripId && existing.isDeleted) {
      if (cleanMutationId) {
        db.recordProcessedMutation({
          clientMutationId: cleanMutationId,
          tripId,
          entityId: existing.id,
          entityType: 'expense',
          operationType: 'updateExpense',
          actorUserId: user.id,
          result: { expense: existing },
        });
      }
      const balanceSummary = this.getBalanceSummary(tripId, user.id);
      return { expense: existing, balanceSummary, idempotentReplay: true, tombstoneRejected: true };
    }
    if (!existing || existing.tripId !== tripId) {
      // Graceful recovery: If the expense is not yet on the server, but client sent an expense creation/update payload
      // (as happens when local-only expenses were queued for sync or during out-of-order peer forward), auto-create with the original ID!
      let parsedAmount = amountInPaise !== undefined ? Number(amountInPaise) : undefined;
      if ((parsedAmount === undefined || isNaN(parsedAmount)) && amount !== undefined) {
        parsedAmount = Math.round(Number(amount) * 100);
      }
      if ((parsedAmount === undefined || isNaN(parsedAmount)) && baseExpense?.amountInPaise !== undefined) {
        parsedAmount = Number(baseExpense.amountInPaise);
      }
      if ((parsedAmount === undefined || isNaN(parsedAmount)) && baseExpense?.amount !== undefined) {
        parsedAmount = Math.round(Number(baseExpense.amount) * 100);
      }
      const effectiveTitle = (title && title.trim()) || baseExpense?.title || 'Expense';
      const effectiveCategory = category || baseExpense?.category || 'general';
      const effectivePaidById = paidById || baseExpense?.paidById || authMember.id;
      const effectivePaidByMap = paidByMap || baseExpense?.paidByMap || null;
      const effectiveSplitType = splitType || baseExpense?.splitType || 'equal';
      let effectiveSplits = splits && splits.length > 0 ? splits : (baseExpense?.splits || []);

      if (parsedAmount && !isNaN(parsedAmount) && parsedAmount > 0) {
        return this.createExpense(user, tripId, {
          id: expenseId,
          clientMutationId: cleanMutationId,
          title: effectiveTitle,
          amountInPaise: Math.round(parsedAmount),
          category: effectiveCategory,
          paidById: effectivePaidById,
          paidByMap: effectivePaidByMap,
          splitType: effectiveSplitType,
          splits: effectiveSplits,
          voiceTranscript,
          receiptUrl,
          isPartialPaymentEnabled: isPartialPaymentEnabled !== undefined ? isPartialPaymentEnabled : (baseExpense?.isPartialPaymentEnabled || false),
          paidAmountInPaise: paidAmountInPaise !== undefined ? paidAmountInPaise : baseExpense?.paidAmountInPaise,
          partialPayments: partialPayments !== undefined ? partialPayments : baseExpense?.partialPayments,
        }, realtimeHub);
      }
      throw AppError.notFound('Expense not found');
    }

    // 3-Way Merge for Concurrent Edits (ExpenseMerge.mergeExpenses parity):
    // When incoming client timestamp is older than server's current timestamp,
    // deterministically merge non-conflicting fields & partial installments while
    // preserving newer server edits on direct conflicts and never resurrecting tombstones.
    if (existing.updatedAt && clientUpdatedAt) {
      const clientTime = new Date(clientUpdatedAt).getTime();
      const serverTime = new Date(existing.updatedAt).getTime();
      if (!Number.isNaN(clientTime) && clientTime < serverTime) {
        const existingLedgerForMerge = db.find('expense_partial_payments', (p) => p.expenseId === expenseId);
        const existingWithLedger = {
          ...existing,
          partialPayments: existingLedgerForMerge.length > 0 ? existingLedgerForMerge : (existing.partialPayments || []),
        };
        const incomingCandidate = {
          ...existingWithLedger,
          title: title && title.trim() ? title.trim() : existing.title,
          category: category || existing.category,
          receiptUrl: receiptUrl !== undefined ? receiptUrl : existing.receiptUrl,
          voiceTranscript: voiceTranscript !== undefined ? voiceTranscript : existing.voiceTranscript,
          amountInPaise: amountInPaise !== undefined ? amountInPaise : existing.amountInPaise,
          paidById: paidById !== undefined ? paidById : existing.paidById,
          paidByMap: paidByMap !== undefined ? paidByMap : existing.paidByMap,
          splitType: splitType || existing.splitType,
          splits: Array.isArray(splits) && splits.length > 0 ? splits : existing.splits,
          isPartialPaymentEnabled: isPartialPaymentEnabled !== undefined
            ? Boolean(isPartialPaymentEnabled)
            : Boolean(existing.isPartialPaymentEnabled),
          paidAmountInPaise: paidAmountInPaise !== undefined ? paidAmountInPaise : existing.paidAmountInPaise,
          partialPayments: Array.isArray(partialPayments) ? partialPayments : existingWithLedger.partialPayments,
          updatedAt: clientUpdatedAt,
        };
        const merged = this.mergeExpenses({
          local: existingWithLedger,
          remote: incomingCandidate,
          base: baseExpense || null,
        });

        const changedVsExisting =
          merged.title !== existingWithLedger.title ||
          merged.category !== existingWithLedger.category ||
          merged.receiptUrl !== existingWithLedger.receiptUrl ||
          merged.voiceTranscript !== existingWithLedger.voiceTranscript ||
          merged.amountInPaise !== existingWithLedger.amountInPaise ||
          merged.paidById !== existingWithLedger.paidById ||
          JSON.stringify(merged.splits || []) !== JSON.stringify(existingWithLedger.splits || []) ||
          (merged.partialPayments || []).length !== (existingWithLedger.partialPayments || []).length;

        if (!changedVsExisting) {
          if (cleanMutationId) {
            db.recordProcessedMutation({
              clientMutationId: cleanMutationId,
              tripId,
              entityId: existing.id,
              entityType: 'expense',
              operationType: 'updateExpense',
              actorUserId: user.id,
              result: { expense: existing },
            });
          }
          const balanceSummary = this.getBalanceSummary(tripId, user.id);
          return { expense: existing, balanceSummary };
        }

        title = merged.title;
        category = merged.category;
        receiptUrl = merged.receiptUrl;
        voiceTranscript = merged.voiceTranscript;
        amountInPaise = merged.amountInPaise;
        paidById = merged.paidById;
        paidByMap = merged.paidByMap;
        splitType = merged.splitType;
        splits = merged.splits;
        isPartialPaymentEnabled = merged.isPartialPaymentEnabled;
        paidAmountInPaise = merged.paidAmountInPaise;
        partialPayments = merged.partialPayments;
      }
    }

    const isTripCreator = trip.creatorId === user.id || authMember.role === 'creator';
    const isExpenseCreator = existing.createdByUserId === user.id;
    const isPayer = existing.paidById === authMember.id;

    if (!isTripCreator && !isExpenseCreator && !isPayer) {
      throw AppError.forbidden('You do not have permission to edit this expense');
    }

    if (!title || !title.trim()) {
      throw AppError.badRequest('Expense title is required');
    }

    if (!Number.isInteger(amountInPaise) || amountInPaise <= 0) {
      throw AppError.badRequest('Amount must be a positive integer in paise');
    }

    // Verify partial payment state on update
    const nextPartialEnabled = isPartialPaymentEnabled !== undefined
      ? Boolean(isPartialPaymentEnabled)
      : Boolean(existing.isPartialPaymentEnabled);
    const existingLedger = db.find('expense_partial_payments', (p) => p.expenseId === expenseId);
    let nextPaidPaise = amountInPaise;
    let nextLedger = existingLedger;
    if (nextPartialEnabled) {
      if (Array.isArray(partialPayments)) {
        const incomingPaid = partialPayments.reduce((s, p) => s + (Number(p.amountInPaise) || 0), 0);
        if (incomingPaid > amountInPaise) {
          throw AppError.badRequest(
            `Partial payments (${incomingPaid}p) cannot exceed total expense amount (${amountInPaise}p)`
          );
        }
        nextPaidPaise = incomingPaid;
        for (const p of partialPayments) {
          if (p.id && !db.get('expense_partial_payments', p.id)) {
            db.insert('expense_partial_payments', {
              id: p.id,
              expenseId,
              tripId,
              paidByMemberId: p.paidByMemberId || paidById || existing.paidById,
              amountInPaise: Number(p.amountInPaise),
              note: p.note || null,
              paymentMethod: p.paymentMethod || 'direct',
              paidAt: p.paidAt || now,
              createdAt: p.createdAt || now,
            });
          }
        }
        nextLedger = db.find('expense_partial_payments', (p) => p.expenseId === expenseId);
      } else if (paidAmountInPaise !== undefined && paidAmountInPaise !== null) {
        if (!Number.isInteger(paidAmountInPaise) || paidAmountInPaise < 0 || paidAmountInPaise > amountInPaise) {
          throw AppError.badRequest('paidAmountInPaise must be between 0 and total amountInPaise');
        }
        nextPaidPaise = paidAmountInPaise;
      } else if (existingLedger.length > 0) {
        nextPaidPaise = existingLedger.reduce((s, p) => s + (Number(p.amountInPaise) || 0), 0);
        if (nextPaidPaise > amountInPaise) {
          throw AppError.badRequest(
            `Total expense amount (${amountInPaise}p) cannot be reduced below already paid amount (${nextPaidPaise}p)`
          );
        }
      } else {
        nextPaidPaise = existing.paidAmountInPaise !== undefined
          ? Math.min(existing.paidAmountInPaise, amountInPaise)
          : amountInPaise;
      }
    }
    const nextRemainingPaise = nextPartialEnabled ? amountInPaise - nextPaidPaise : 0;
    const nextStatus = this.derivePaymentStatus({
      amountInPaise,
      paidAmountInPaise: nextPaidPaise,
      isPartialPaymentEnabled: nextPartialEnabled,
    });

    // Verify payer member exists in trip or validate multi-payer allocation
    let validatedPaidByMap = null;
    let payerMember = null;

    if (paidByMap && typeof paidByMap === 'object' && Object.keys(paidByMap).length > 0) {
      let paidBySum = 0;
      validatedPaidByMap = {};
      for (const [pId, amt] of Object.entries(paidByMap)) {
        let member = db.findOne('trip_members', (m) => m.tripId === tripId && (m.id === pId || m.userId === pId));
        if (!member) {
          member = {
            id: pId,
            tripId,
            displayName: this._resolvePlaceholderDisplayName(tripId, pId),
            role: 'member',
            isVirtual: true,
            claimToken: `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
            joinedAt: now,
          };
          db.insert('trip_members', member);
        }
        const numAmt = Number(amt);
        if (!Number.isInteger(numAmt) || numAmt < 0) {
          throw AppError.badRequest(`Amount for payer ${pId} must be a non-negative integer in paise`);
        }
        paidBySum += numAmt;
        validatedPaidByMap[member.id] = numAmt;
      }
      const expectedPaidSum = nextPartialEnabled ? nextPaidPaise : amountInPaise;
      if (paidBySum !== expectedPaidSum) {
        throw AppError.badRequest(
          `Paid sum mismatch: Expected ₹${(expectedPaidSum / 100).toFixed(2)} (${expectedPaidSum}p) but payers sum to ₹${(paidBySum / 100).toFixed(2)} (${paidBySum}p)`
        );
      }
      if (paidById) {
        payerMember = db.findOne('trip_members', (m) => m.tripId === tripId && (m.id === paidById || m.userId === paidById));
      }
      if (!payerMember && Object.keys(validatedPaidByMap).length > 0) {
        const firstPayerId = Object.keys(validatedPaidByMap)[0];
        payerMember = db.get('trip_members', firstPayerId);
      }
    } else {
      payerMember = db.findOne('trip_members', (m) => m.tripId === tripId && (m.id === paidById || m.userId === paidById));
    }

    if (!payerMember) {
      if (paidById) {
        payerMember = {
          id: paidById,
          tripId,
          displayName: this._resolvePlaceholderDisplayName(tripId, paidById),
          role: 'member',
          isVirtual: true,
          claimToken: `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
          joinedAt: now,
        };
        db.insert('trip_members', payerMember);
      } else {
        payerMember = authMember;
      }
    }

    if (!Array.isArray(splits) || splits.length === 0) {
      // Auto-generate equal splits among current trip members if splits omitted
      const tripMembers = db.find('trip_members', (m) => m.tripId === tripId && !m.isDeleted && m.status !== 'merged');
      const targetMembers = tripMembers.length > 0 ? tripMembers : [payerMember];
      const count = targetMembers.length;
      const baseShare = Math.floor(amountInPaise / count);
      let remainder = amountInPaise - (baseShare * count);
      splits = targetMembers.map((m, idx) => ({
        memberId: m.id,
        amountInPaise: baseShare + (idx === 0 ? remainder : 0),
      }));
    }

    let splitSum = 0;
    const validatedSplits = [];
    for (const split of splits) {
      if (!split.memberId) throw AppError.badRequest('Each split must specify a valid memberId');
      let member = db.findOne('trip_members', (m) => m.tripId === tripId && (m.id === split.memberId || m.userId === split.memberId));
      if (!member) {
        member = {
          id: split.memberId,
          tripId,
          displayName: this._resolvePlaceholderDisplayName(tripId, split.memberId, split.displayName),
          role: 'member',
          isVirtual: true,
          claimToken: `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
          joinedAt: now,
        };
        db.insert('trip_members', member);
      }
      if (!Number.isInteger(split.amountInPaise) || split.amountInPaise < 0) {
        throw AppError.badRequest('Each split amount must be a non-negative integer in paise');
      }
      splitSum += split.amountInPaise;
      validatedSplits.push({
        memberId: member.id,
        amountInPaise: split.amountInPaise,
        shares: typeof split.shares === 'number' ? split.shares : null,
        percentage: typeof split.percentage === 'number' ? split.percentage : null,
      });
    }

    if (splitSum !== amountInPaise) {
      throw AppError.badRequest(
        `Split sum mismatch: Total is ₹${(amountInPaise / 100).toFixed(2)} but splits sum to ₹${(splitSum / 100).toFixed(2)}`
      );
    }

    const updated = {
      ...existing,
      title: title.trim(),
      amountInPaise,
      category,
      paidById: payerMember.id,
      paidByMap: validatedPaidByMap,
      splitType,
      splits: validatedSplits,
      voiceTranscript: voiceTranscript || existing.voiceTranscript || null,
      receiptUrl: receiptUrl || existing.receiptUrl || null,
      isPartialPaymentEnabled: nextPartialEnabled,
      paidAmountInPaise: nextPaidPaise,
      remainingAmountInPaise: nextRemainingPaise,
      paymentStatus: nextStatus,
      remainingCustodianMemberId:
        remainingCustodianMemberId !== undefined
          ? remainingCustodianMemberId
          : (existing.remainingCustodianMemberId || (nextPartialEnabled ? payerMember.id : null)),
      partialPayments: nextLedger.sort((a, b) => new Date(a.paidAt) - new Date(b.paidAt)),
      updatedAt: now,
    };

    db.update('expenses', expenseId, updated);
    db.update('trips', tripId, { updatedAt: now, revision: (trip.revision || 1) + 1 });
    db.update('trip_members', authMember.id, { lastSyncedRevision: (trip.revision || 1) + 1, lastSeenAt: now });

    const tripService = require('./trip_service');
    tripService.logActivity(tripId, {
      type: 'expense_updated',
      actorId: user.id,
      actorName: authMember.displayName,
      description: `${authMember.displayName} updated "${title.trim()}" (₹${(amountInPaise / 100).toFixed(2)})`,
      metadata: { expenseId, amountInPaise },
    });

    const balanceSummary = this.getBalanceSummary(tripId, user.id);

    try {
      const notificationService = require('./notification_service');
      notificationService.notifyExpenseUpdated({
        actor: user,
        trip,
        oldExpense: existing,
        newExpense: updated,
        authMember,
        realtimeHub,
      });
    } catch (err) {
      console.warn('[ExpenseService] notifyExpenseUpdated notice:', err.message);
    }

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'expense_updated', {
        tripId,
        expense: updated,
        balanceSummary,
      });
    }

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: updated.id,
        entityType: 'expense',
        operationType: 'updateExpense',
        actorUserId: user.id,
        result: { expense: updated },
      });
    }

    return { expense: updated, balanceSummary };
    });
  }

  getExpenses(tripId, userId) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === userId);
    if (!authMember) throw AppError.forbidden('Not authorized to view expenses for this trip');

    const expenses = db.find('expenses', (e) => e.tripId === tripId && !e.isDeleted);
    const enriched = expenses.map((e) => {
      const ledger = db.find('expense_partial_payments', (p) => p.expenseId === e.id)
        .sort((a, b) => new Date(a.paidAt) - new Date(b.paidAt));
      const isPartial = Boolean(e.isPartialPaymentEnabled);
      const paidPaise = isPartial
        ? (e.paidAmountInPaise !== undefined ? e.paidAmountInPaise : e.amountInPaise)
        : e.amountInPaise;
      const remainingPaise = isPartial ? Math.max(0, e.amountInPaise - paidPaise) : 0;
      const paymentStatus = e.paymentStatus || this.derivePaymentStatus({
        amountInPaise: e.amountInPaise,
        paidAmountInPaise: paidPaise,
        isPartialPaymentEnabled: isPartial,
      });
      return {
        ...e,
        isPartialPaymentEnabled: isPartial,
        paidAmountInPaise: paidPaise,
        remainingAmountInPaise: remainingPaise,
        paymentStatus,
        remainingCustodianMemberId:
          e.remainingCustodianMemberId || (isPartial ? e.paidById : null),
        partialPayments: ledger.length > 0 ? ledger : (e.partialPayments || []),
      };
    });
    return enriched.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
  }

  getPartialPayments(tripId, expenseId, userId) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');
    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === userId);
    if (!authMember) throw AppError.forbidden('Not authorized to view partial payments for this trip');

    const expense = db.get('expenses', expenseId);
    if (!expense || expense.tripId !== tripId || expense.isDeleted) {
      throw AppError.notFound('Expense not found');
    }

    return db.find('expense_partial_payments', (p) => p.expenseId === expenseId)
      .sort((a, b) => new Date(a.paidAt) - new Date(b.paidAt));
  }

  recordPartialPayment(user, tripId, expenseId, {
    id = null,
    clientMutationId = null,
    paidByMemberId = null,
    amountInPaise,
    note = null,
    paymentMethod = 'direct',
    paidAt = null,
  }, realtimeHub = null) {
    return db.runInTransaction(() => {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const refreshedExpense = db.get('expenses', expenseId);
        const existingPayment = processed.entityId ? db.get('expense_partial_payments', processed.entityId) : null;
        if (refreshedExpense && existingPayment) {
          const balanceSummary = this.getBalanceSummary(tripId, user.id);
          return { payment: existingPayment, expense: refreshedExpense, balanceSummary, idempotentReplay: true };
        }
      }
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    let authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === user.id);
    const now = new Date().toISOString();
    if (!authMember && trip.creatorId === user.id) {
      authMember = {
        id: `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`,
        tripId,
        userId: user.id,
        displayName: user.displayName || 'Creator',
        role: 'creator',
        isVirtual: false,
        joinedAt: now,
      };
      db.insert('trip_members', authMember);
    }
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    const expense = db.get('expenses', expenseId);
    if (!expense || expense.tripId !== tripId || expense.isDeleted) {
      throw AppError.notFound('Expense not found');
    }

    // Idempotency return if already applied
    if (id) {
      const existingPayment = db.get('expense_partial_payments', id);
      if (existingPayment && existingPayment.expenseId === expenseId) {
        if (cleanMutationId) {
          db.recordProcessedMutation({
            clientMutationId: cleanMutationId,
            tripId,
            entityId: existingPayment.id,
            entityType: 'expense_partial_payment',
            operationType: 'recordExpensePartialPayment',
            actorUserId: user.id,
            result: { paymentId: existingPayment.id, expenseId },
          });
        }
        const refreshedExpense = db.get('expenses', expenseId);
        const balanceSummary = this.getBalanceSummary(tripId, user.id);
        return { payment: existingPayment, expense: refreshedExpense, balanceSummary, idempotentReplay: true };
      }
    }

    if (!this._canManageRemainingCustody(expense, trip, authMember, user.id)) {
      throw AppError.forbidden(
        'Only the remaining payment custodian can record this installment',
        'CUSTODY_FORBIDDEN'
      );
    }

    if (!this._canManageRemainingCustody(expense, trip, authMember, user.id)) {
      throw AppError.forbidden(
        'Only the remaining payment custodian can record this installment',
        'CUSTODY_FORBIDDEN'
      );
    }

    if (!Number.isInteger(amountInPaise) || amountInPaise <= 0) {
      throw AppError.badRequest('Partial payment amount must be a positive integer in paise');
    }

    const currentPaid = expense.isPartialPaymentEnabled
      ? (expense.paidAmountInPaise !== undefined ? expense.paidAmountInPaise : expense.amountInPaise)
      : expense.amountInPaise;
    const currentRemaining = expense.isPartialPaymentEnabled
      ? Math.max(0, expense.amountInPaise - currentPaid)
      : 0;

    if (currentRemaining <= 0) {
      throw AppError.badRequest('This expense is already paid in full');
    }

    if (amountInPaise > currentRemaining) {
      throw AppError.badRequest(
        `Partial payment (${amountInPaise}p) exceeds remaining expense balance (${currentRemaining}p)`
      );
    }

    const payerMember = paidByMemberId
      ? db.findOne('trip_members', (m) => m.tripId === tripId && (m.id === paidByMemberId || m.userId === paidByMemberId))
      : authMember;
    if (!payerMember) {
      throw AppError.badRequest('Paying member is not part of this trip');
    }

    this._reopenIfCompleted(trip, now);

    const paymentId = id || `epp_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`;
    const payment = {
      id: paymentId,
      expenseId,
      tripId,
      paidByMemberId: payerMember.id,
      amountInPaise,
      note: note ? String(note).trim() : null,
      paymentMethod: paymentMethod || 'direct',
      paidAt: paidAt || now,
      createdAt: now,
    };

    db.insert('expense_partial_payments', payment);

    const nextPaid = currentPaid + amountInPaise;
    const nextRemaining = Math.max(0, expense.amountInPaise - nextPaid);
    const nextStatus = this.derivePaymentStatus({
      amountInPaise: expense.amountInPaise,
      paidAmountInPaise: nextPaid,
      isPartialPaymentEnabled: true,
    });

    const ledger = db.find('expense_partial_payments', (p) => p.expenseId === expenseId)
      .sort((a, b) => new Date(a.paidAt) - new Date(b.paidAt));

    const updatedPaidByMap = this._buildUpdatedPaidByMapFromLedger(
      ledger,
      payerMember.id,
      nextPaid
    ) || {
      ...(expense.paidByMap || (currentPaid > 0 ? { [expense.paidById]: currentPaid } : {})),
      [payerMember.id]: ((expense.paidByMap?.[payerMember.id] ?? (expense.paidById === payerMember.id ? currentPaid : 0)) + amountInPaise),
    };

    const updatedExpense = {
      ...expense,
      isPartialPaymentEnabled: true,
      paidAmountInPaise: nextPaid,
      remainingAmountInPaise: nextRemaining,
      paymentStatus: nextStatus,
      paidByMap: updatedPaidByMap,
      partialPayments: ledger,
      updatedAt: now,
    };

    db.update('expenses', expenseId, updatedExpense);
    const nextRevision = (trip.revision || 1) + 1;
    db.update('trips', tripId, { updatedAt: now, revision: nextRevision });
    db.update('trip_members', authMember.id, { lastSyncedRevision: nextRevision, lastSeenAt: now });

    const tripService = require('./trip_service');
    tripService.logActivity(tripId, {
      type: 'expense_partial_payment_recorded',
      actorId: user.id,
      actorName: authMember.displayName,
      description: `${payerMember.displayName} paid ₹${(amountInPaise / 100).toFixed(2)} toward "${expense.title}"`,
      metadata: {
        expenseId,
        paymentId,
        amountInPaise,
        paidAmountInPaise: nextPaid,
        remainingAmountInPaise: nextRemaining,
      },
    });

    const balanceSummary = this.getBalanceSummary(tripId, user.id);

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'expense_updated', {
        tripId,
        expense: updatedExpense,
        partialPayment: payment,
        balanceSummary,
      });
    }

    try {
      notificationService.notifyPartialPaymentRecorded({
        trip,
        expense: updatedExpense,
        payerMember,
        actor: user,
        amountInPaise,
        remainingAmountInPaise: nextRemaining,
      });
    } catch (err) {
      console.warn('[ExpenseService] notifyPartialPaymentRecorded notice:', err.message);
    }

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: payment.id,
        entityType: 'expense_partial_payment',
        operationType: 'recordExpensePartialPayment',
        actorUserId: user.id,
        result: { paymentId: payment.id, expenseId },
      });
    }

    return { payment, expense: updatedExpense, balanceSummary };
    });
  }

  _canManageRemainingCustody(expense, trip, authMember, userId) {
    const custodianId = expense.remainingCustodianMemberId || expense.paidById;
    const custodian = db.findOne(
      'trip_members',
      (m) =>
        m.tripId === trip.id &&
        !m.isMerged &&
        (m.id === custodianId || m.userId === custodianId)
    );
    if (!custodian || custodian.isVirtual === true || custodian.isVirtualMember === true) {
      return (
        trip.creatorId === userId ||
        authMember.role === 'creator' ||
        (authMember.isVirtual !== true && authMember.isVirtualMember !== true)
      );
    }
    return authMember.id === custodian.id;
  }

  transferRemainingCustody(
    user,
    tripId,
    expenseId,
    { newCustodianMemberId, targetMemberId, clientMutationId = null } = {},
    realtimeHub = null
  ) {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed && processed.tripId === tripId && processed.entityId === expenseId) {
        const existingExpense = db.get('expenses', expenseId);
        if (existingExpense) return existingExpense;
      }
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne(
      'trip_members',
      (m) => m.tripId === tripId && m.userId === user.id && !m.isMerged
    );
    if (!authMember) throw AppError.forbidden('Not authorized for this trip');

    const expense = db.get('expenses', expenseId);
    if (!expense || expense.tripId !== tripId || expense.isDeleted) {
      throw AppError.notFound('Expense not found');
    }

    if (!this._canManageRemainingCustody(expense, trip, authMember, user.id)) {
      throw AppError.forbidden(
        'Only the current custodian can transfer remaining payment custody',
        'CUSTODY_FORBIDDEN'
      );
    }

    const effectiveTargetId = targetMemberId || newCustodianMemberId;
    const targetMember = db.findOne(
      'trip_members',
      (m) =>
        m.tripId === tripId &&
        !m.isMerged &&
        (m.id === effectiveTargetId || m.userId === effectiveTargetId)
    );
    if (!targetMember) {
      throw AppError.badRequest('Target custodian member is not part of this trip');
    }

    const now = new Date().toISOString();
    const updatedExpense = db.update('expenses', expenseId, {
      ...expense,
      remainingCustodianMemberId: targetMember.id,
      updatedAt: now,
    });

    const newRevision = (trip.revision || 1) + 1;
    db.update('trips', tripId, { updatedAt: now, revision: newRevision });

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: expenseId,
        entityType: 'expense',
        operationType: 'transferCustody',
        actorUserId: user.id,
        result: { remainingCustodianMemberId: targetMember.id },
      });
    }

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'expense_updated', {
        tripId,
        expense: updatedExpense,
      });
      realtimeHub.broadcastToTrip(tripId, 'EXPENSE_CUSTODY_TRANSFERRED', {
        tripId,
        expenseId,
        expense: updatedExpense,
        remainingCustodianMemberId: targetMember.id,
      });
    }

    try {
      notificationService.notifyCustodyTransferred({
        trip,
        expense: updatedExpense,
        actor: user,
        targetMember,
        actorMember: authMember,
      });
    } catch (err) {
      console.warn('[ExpenseService] notifyCustodyTransferred notice:', err.message);
    }

    return updatedExpense;
  }

  deleteExpense(tripId, expenseId, user, realtimeHub = null, { clientMutationId = null } = {}) {
    return db.runInTransaction(() => {
    const userId = typeof user === 'string' ? user : (user?.id || user?.userId);
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const balanceSummary = this.getBalanceSummary(tripId, userId);
        return { success: true, alreadyDeleted: true, idempotentReplay: true, balanceSummary };
      }
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    let authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === userId);
    const now = new Date().toISOString();
    if (!authMember && trip.creatorId === userId) {
      authMember = {
        id: `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`,
        tripId,
        userId: userId,
        displayName: (typeof user === 'object' && user?.displayName) || 'Creator',
        role: 'creator',
        isVirtual: false,
        joinedAt: now,
      };
      db.insert('trip_members', authMember);
    }
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    this._reopenIfCompleted(trip, now);

    const expense = db.get('expenses', expenseId);
    if (!expense || expense.tripId !== tripId) {
      return { success: true, alreadyDeleted: true, balanceSummary: this.getBalanceSummary(tripId, userId) };
    }
    if (expense.isDeleted) {
      return { expense, balanceSummary: this.getBalanceSummary(tripId, userId), alreadyDeleted: true };
    }

    // Only creator of trip, creator of expense, or payer can delete
    const isTripCreator = trip.creatorId === userId || authMember.role === 'creator';
    const isExpenseCreator = expense.createdByUserId === userId;
    const isPayer = expense.paidById === authMember.id;

    if (!isTripCreator && !isExpenseCreator && !isPayer) {
      throw AppError.forbidden('You do not have permission to delete this expense');
    }

    db.update('expenses', expenseId, { isDeleted: true, updatedAt: now });
    db.update('trips', tripId, { updatedAt: now, revision: (trip.revision || 1) + 1 });
    db.update('trip_members', authMember.id, { lastSyncedRevision: (trip.revision || 1) + 1, lastSeenAt: now });

    const tripService = require('./trip_service');
    tripService.logActivity(tripId, {
      type: 'expense_deleted',
      actorId: userId,
      actorName: authMember.displayName,
      description: `${authMember.displayName} removed expense "${expense.title}"`,
      metadata: { expenseId },
    });

    const balanceSummary = this.getBalanceSummary(tripId, user.id);

    try {
      const notificationService = require('./notification_service');
      notificationService.notifyExpenseDeleted({
        actor: user,
        trip,
        expense,
        authMember,
        realtimeHub,
      });
    } catch (err) {
      console.warn('[ExpenseService] notifyExpenseDeleted notice:', err.message);
    }

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'expense_deleted', {
        tripId,
        expenseId,
        balanceSummary,
      });
    }

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: expenseId,
        entityType: 'expense',
        operationType: 'deleteExpense',
        actorUserId: userId,
        result: { expenseId, deleted: true },
      });
    }

    return { success: true, balanceSummary };
    });
  }

  getBalanceSummary(tripId, currentUserId) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const members = db.find('trip_members', (m) => m.tripId === tripId);
    const expenses = db.find('expenses', (e) => e.tripId === tripId && !e.isDeleted);

    const totalPaidByMember = {};
    const totalOwedByMember = {};
    const netBalances = {};

    for (const m of members) {
      totalPaidByMember[m.id] = 0;
      totalOwedByMember[m.id] = 0;
      netBalances[m.id] = 0;
    }

    let totalTripSpending = 0;
    let totalPaid = 0;
    let totalRemainingLiability = 0;

    for (const expense of expenses) {
      totalTripSpending += expense.amountInPaise;
      const isPartial = Boolean(expense.isPartialPaymentEnabled);
      const effectivePaid = isPartial
        ? Math.max(0, Math.min(expense.amountInPaise, expense.paidAmountInPaise !== undefined ? expense.paidAmountInPaise : expense.amountInPaise))
        : expense.amountInPaise;
      const effectiveRemaining = isPartial ? Math.max(0, expense.amountInPaise - effectivePaid) : 0;

      totalPaid += effectivePaid;
      totalRemainingLiability += effectiveRemaining;

      if (effectivePaid <= 0) {
        continue;
      }

      // Credit payer(s) strictly for actually paid portions
      const ledger = isPartial
        ? db.find('expense_partial_payments', (p) => p.expenseId === expense.id)
        : [];
      const ledgerSum = ledger.reduce((sum, p) => sum + (Number(p.amountInPaise) || 0), 0);

      if (isPartial && ledger.length > 0 && ledgerSum === effectivePaid) {
        for (const installment of ledger) {
          if (totalPaidByMember[installment.paidByMemberId] !== undefined) {
            totalPaidByMember[installment.paidByMemberId] += Number(installment.amountInPaise);
          }
        }
      } else if (expense.paidByMap && typeof expense.paidByMap === 'object' && Object.keys(expense.paidByMap).length > 0) {
        const mapSum = Object.values(expense.paidByMap).reduce((s, v) => s + Number(v), 0);
        if (mapSum === effectivePaid) {
          for (const [payerId, amt] of Object.entries(expense.paidByMap)) {
            if (totalPaidByMember[payerId] !== undefined) {
              totalPaidByMember[payerId] += Number(amt);
            }
          }
        } else if (totalPaidByMember[expense.paidById] !== undefined) {
          totalPaidByMember[expense.paidById] += effectivePaid;
        }
      } else if (totalPaidByMember[expense.paidById] !== undefined) {
        totalPaidByMember[expense.paidById] += effectivePaid;
      }

      // Debit participants proportionally up to actually paid amount
      const effectiveSplits = isPartial && effectivePaid < expense.amountInPaise
        ? this.prorateSplitsForPaidAmount(expense.amountInPaise, effectivePaid, expense.splits, expense.paidById)
        : expense.splits;

      for (const split of effectiveSplits) {
        if (totalOwedByMember[split.memberId] !== undefined) {
          totalOwedByMember[split.memberId] += split.amountInPaise;
        }
      }
    }

    // Calculate net balances: Paid - Owed
    for (const m of members) {
      netBalances[m.id] = totalPaidByMember[m.id] - totalOwedByMember[m.id];
    }

    const recordedSettlements = settlementService.getSettlementsForTrip(tripId);
    const adjustedBalances = { ...netBalances };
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
    const simplifiedSettlements = settlementService.simplifyDebts(netBalances, recordedSettlements);

    // Current user context
    const currentMember = members.find((m) => m.userId === currentUserId || m.id === currentUserId);
    let currentUserNetBalanceInPaise = 0;
    let currentUserOwedInPaise = 0;
    let currentUserReceivableInPaise = 0;

    if (currentMember) {
      currentUserNetBalanceInPaise = adjustedBalances[currentMember.id] || 0;
      if (currentUserNetBalanceInPaise < 0) {
        currentUserOwedInPaise = -currentUserNetBalanceInPaise;
      } else {
        currentUserReceivableInPaise = currentUserNetBalanceInPaise;
      }
    }

    return {
      tripId,
      totalTripSpendingInPaise: totalTripSpending,
      totalPaidInPaise: totalPaid,
      totalRemainingLiabilityInPaise: totalRemainingLiability,
      totalPaidByMemberInPaise: totalPaidByMember,
      totalOwedByMemberInPaise: totalOwedByMember,
      netBalancesInPaise: netBalances,
      adjustedBalancesInPaise: adjustedBalances,
      currentUserNetBalanceInPaise,
      currentUserOwedInPaise,
      currentUserReceivableInPaise,
      simplifiedSettlements,
      recordedSettlements,
    };
  }
}

module.exports = new ExpenseService();
