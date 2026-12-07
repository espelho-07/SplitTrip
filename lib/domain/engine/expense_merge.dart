import '../enums/expense_category.dart';
import '../enums/split_type.dart';
import '../models/expense.dart';
import '../models/expense_partial_payment.dart';
import '../models/expense_split.dart';
import 'deterministic_ledger_reconciler.dart';

/// Entity tracking a resolved concurrent financial modification between two devices/users.
/// Preserves complete historical context and audit trail so financial edits are never silently lost.
class FinancialConflictRecord {
  final String expenseId;
  final String tripId;
  final int localAmountInPaise;
  final String localPaidById;
  final List<ExpenseSplit> localSplits;
  final int remoteAmountInPaise;
  final String remotePaidById;
  final List<ExpenseSplit> remoteSplits;
  final DateTime detectedAt;
  final int resolvedAmountInPaise;
  final String resolutionDescription;

  const FinancialConflictRecord({
    required this.expenseId,
    required this.tripId,
    required this.localAmountInPaise,
    required this.localPaidById,
    required this.localSplits,
    required this.remoteAmountInPaise,
    required this.remotePaidById,
    required this.remoteSplits,
    required this.detectedAt,
    required this.resolvedAmountInPaise,
    required this.resolutionDescription,
  });

  Map<String, dynamic> toJson() => {
    'expenseId': expenseId,
    'tripId': tripId,
    'localAmountInPaise': localAmountInPaise,
    'localPaidById': localPaidById,
    'localSplits': localSplits.map((s) => s.toJson()).toList(),
    'remoteAmountInPaise': remoteAmountInPaise,
    'remotePaidById': remotePaidById,
    'remoteSplits': remoteSplits.map((s) => s.toJson()).toList(),
    'detectedAt': detectedAt.toIso8601String(),
    'resolvedAmountInPaise': resolvedAmountInPaise,
    'resolutionDescription': resolutionDescription,
  };
}

/// Engine responsible for deterministic 3-way and field-level merging of concurrent expense edits.
class ExpenseMergeEngine {
  /// Merges non-conflicting field edits across concurrent versions of an expense.
  ///
  /// When [base] is provided, a true 3-way merge is performed:
  /// - If only [local] changed a field relative to [base], [local]'s change is preserved.
  /// - If only [remote] changed a field relative to [base], [remote]'s change is preserved.
  /// - If both changed the field to identical values, that value is preserved.
  /// - If both changed the field to conflicting values, the conflict is resolved
  ///   using Last-Write-Wins (preferring the newer [updatedAt]).
  ///
  /// When [base] is null, a field-level reconciliation between [local] and [remote]
  /// is performed, combining distinct non-default/newer attributes.
  static Expense merge3Way({
    required Expense local,
    required Expense remote,
    Expense? base,
    void Function(FinancialConflictRecord)? onConflict,
  }) {
    // 1. Tombstone / Deletion Invariant: Deletion strictly takes precedence
    if (local.isDeleted || remote.isDeleted || (base != null && base.isDeleted)) {
      final newer = local.updatedAt.isAfter(remote.updatedAt) ? local : remote;
      return newer.copyWith(isDeleted: true);
    }

    // If identical, return local directly
    if (_areExpensesIdentical(local, remote)) {
      return local;
    }

    final isLocalNewer = local.updatedAt.isAfter(remote.updatedAt);

    // 2. Field: Title
    String title;
    if (base != null) {
      final localChanged = local.title != base.title;
      final remoteChanged = remote.title != base.title;
      if (localChanged && !remoteChanged) {
        title = local.title;
      } else if (remoteChanged && !localChanged) {
        title = remote.title;
      } else if (localChanged && remoteChanged) {
        if (local.title == remote.title) {
          title = local.title;
        } else if (local.title.trim().isEmpty) {
          title = remote.title;
        } else if (remote.title.trim().isEmpty) {
          title = local.title;
        } else {
          title = isLocalNewer ? local.title : remote.title;
        }
      } else {
        title = base.title;
      }
    } else {
      if (local.title == remote.title) {
        title = local.title;
      } else if (local.title.trim().isEmpty) {
        title = remote.title;
      } else if (remote.title.trim().isEmpty) {
        title = local.title;
      } else {
        title = isLocalNewer ? local.title : remote.title;
      }
    }

    // 3. Field: Category
    ExpenseCategory category;
    if (base != null) {
      final localChanged = local.category != base.category;
      final remoteChanged = remote.category != base.category;
      if (localChanged && !remoteChanged) {
        category = local.category;
      } else if (remoteChanged && !localChanged) {
        category = remote.category;
      } else if (localChanged && remoteChanged) {
        if (local.category == remote.category) {
          category = local.category;
        } else {
          category = isLocalNewer ? local.category : remote.category;
        }
      } else {
        category = base.category;
      }
    } else {
      if (local.category == remote.category) {
        category = local.category;
      } else if (local.category == ExpenseCategory.general &&
          remote.category != ExpenseCategory.general) {
        category = remote.category;
      } else if (remote.category == ExpenseCategory.general &&
          local.category != ExpenseCategory.general) {
        category = local.category;
      } else {
        category = isLocalNewer ? local.category : remote.category;
      }
    }

    // 4. Field: Location
    String? location;
    if (base != null) {
      final localChanged = local.location != base.location;
      final remoteChanged = remote.location != base.location;
      if (localChanged && !remoteChanged) {
        location = local.location;
      } else if (remoteChanged && !localChanged) {
        location = remote.location;
      } else if (localChanged && remoteChanged) {
        location = isLocalNewer ? local.location : remote.location;
      } else {
        location = base.location;
      }
    } else {
      if (local.location == remote.location) {
        location = local.location;
      } else if (local.location == null || local.location!.isEmpty) {
        location = remote.location;
        if (remote.location != null && remote.location!.isNotEmpty) {
          }
      } else if (remote.location == null || remote.location!.isEmpty) {
        location = local.location;
      } else {
        location = isLocalNewer ? local.location : remote.location;
      }
    }

    // 5. Field: Receipt URL
    String? receiptUrl;
    if (base != null) {
      final localChanged = local.receiptUrl != base.receiptUrl;
      final remoteChanged = remote.receiptUrl != base.receiptUrl;
      if (localChanged && !remoteChanged) {
        receiptUrl = local.receiptUrl;
      } else if (remoteChanged && !localChanged) {
        receiptUrl = remote.receiptUrl;
      } else if (localChanged && remoteChanged) {
        receiptUrl = isLocalNewer ? local.receiptUrl : remote.receiptUrl;
      } else {
        receiptUrl = base.receiptUrl;
      }
    } else {
      if (local.receiptUrl == remote.receiptUrl) {
        receiptUrl = local.receiptUrl;
      } else if (local.receiptUrl == null || local.receiptUrl!.isEmpty) {
        receiptUrl = remote.receiptUrl;
        if (remote.receiptUrl != null && remote.receiptUrl!.isNotEmpty) {
          }
      } else if (remote.receiptUrl == null || remote.receiptUrl!.isEmpty) {
        receiptUrl = local.receiptUrl;
      } else {
        receiptUrl = isLocalNewer ? local.receiptUrl : remote.receiptUrl;
      }
    }

    // 6. Field: Voice Transcript
    String? voiceTranscript;
    if (base != null) {
      final localChanged = local.voiceTranscript != base.voiceTranscript;
      final remoteChanged = remote.voiceTranscript != base.voiceTranscript;
      if (localChanged && !remoteChanged) {
        voiceTranscript = local.voiceTranscript;
      } else if (remoteChanged && !localChanged) {
        voiceTranscript = remote.voiceTranscript;
      } else {
        voiceTranscript = isLocalNewer
            ? local.voiceTranscript
            : remote.voiceTranscript;
      }
    } else {
      if (local.voiceTranscript == remote.voiceTranscript) {
        voiceTranscript = local.voiceTranscript;
      } else if (local.voiceTranscript == null ||
          local.voiceTranscript!.isEmpty) {
        voiceTranscript = remote.voiceTranscript;
      } else if (remote.voiceTranscript == null ||
          remote.voiceTranscript!.isEmpty) {
        voiceTranscript = local.voiceTranscript;
      } else {
        voiceTranscript = isLocalNewer
            ? local.voiceTranscript
            : remote.voiceTranscript;
      }
    }

    // 7. Financial Bundle (amountInPaise, paidById, paidByMap, splitType, splits)
    // Financial fields must remain mathematically coupled to satisfy zero-sum split equality.
    final int amountInPaise;
    final String paidById;
    final Map<String, int>? paidByMap;
    final SplitType splitType;
    final List<ExpenseSplit> splits;

    if (base != null) {
      final localFinChanged = _isFinancialGroupChanged(local, base);
      final remoteFinChanged = _isFinancialGroupChanged(remote, base);

      if (localFinChanged && !remoteFinChanged) {
        amountInPaise = local.amountInPaise;
        paidById = local.paidById;
        paidByMap = local.paidByMap;
        splitType = local.splitType;
        splits = local.splits;
      } else if (remoteFinChanged && !localFinChanged) {
        amountInPaise = remote.amountInPaise;
        paidById = remote.paidById;
        paidByMap = remote.paidByMap;
        splitType = remote.splitType;
        splits = remote.splits;
      } else if (localFinChanged && remoteFinChanged) {
        // Both sides concurrently edited financial math: resolve by newer timestamp
        final finWinner = isLocalNewer ? local : remote;
        final finLoser = isLocalNewer ? remote : local;
        amountInPaise = finWinner.amountInPaise;
        paidById = finWinner.paidById;
        paidByMap = finWinner.paidByMap;
        splitType = finWinner.splitType;
        splits = finWinner.splits;
        if (local.amountInPaise != remote.amountInPaise ||
            local.paidById != remote.paidById ||
            !_splitsEqual(local.splits, remote.splits)) {
          onConflict?.call(FinancialConflictRecord(
            expenseId: local.id,
            tripId: local.tripId,
            localAmountInPaise: local.amountInPaise,
            localPaidById: local.paidById,
            localSplits: local.splits,
            remoteAmountInPaise: remote.amountInPaise,
            remotePaidById: remote.paidById,
            remoteSplits: remote.splits,
            detectedAt: DateTime.now(),
            resolvedAmountInPaise: finWinner.amountInPaise,
            resolutionDescription:
                'Resolved concurrent financial modification. Winner: ${isLocalNewer ? "local newer edit" : "server newer edit"} (Amount: ${finWinner.amountInPaise / 100}). Conflicting version preserved in audit history (Amount: ${finLoser.amountInPaise / 100}).',
          ));
        }
      } else {
        amountInPaise = base.amountInPaise;
        paidById = base.paidById;
        paidByMap = base.paidByMap;
        splitType = base.splitType;
        splits = base.splits;
      }
    } else {
      if (!_isFinancialGroupChanged(local, remote)) {
        amountInPaise = local.amountInPaise;
        paidById = local.paidById;
        paidByMap = local.paidByMap;
        splitType = local.splitType;
        splits = local.splits;
      } else {
        final finWinner = isLocalNewer ? local : remote;
        final finLoser = isLocalNewer ? remote : local;
        amountInPaise = finWinner.amountInPaise;
        paidById = finWinner.paidById;
        paidByMap = finWinner.paidByMap;
        splitType = finWinner.splitType;
        splits = finWinner.splits;
        if (local.amountInPaise != remote.amountInPaise ||
            local.paidById != remote.paidById ||
            !_splitsEqual(local.splits, remote.splits)) {
          onConflict?.call(FinancialConflictRecord(
            expenseId: local.id,
            tripId: local.tripId,
            localAmountInPaise: local.amountInPaise,
            localPaidById: local.paidById,
            localSplits: local.splits,
            remoteAmountInPaise: remote.amountInPaise,
            remotePaidById: remote.paidById,
            remoteSplits: remote.splits,
            detectedAt: DateTime.now(),
            resolvedAmountInPaise: finWinner.amountInPaise,
            resolutionDescription:
                'Resolved concurrent financial modification. Winner: ${isLocalNewer ? "local newer edit" : "server newer edit"} (Amount: ${finWinner.amountInPaise / 100}). Conflicting version preserved in audit history (Amount: ${finLoser.amountInPaise / 100}).',
          ));
        }
      }
    }

    // 8. Partial Payment Ledger Union-by-ID & Status Reconciliation
    final mergedPartialMap = <String, ExpensePartialPayment>{};
    for (final p in remote.partialPayments) {
      if (p.id.isNotEmpty) mergedPartialMap[p.id] = p;
    }
    for (final p in local.partialPayments) {
      if (p.id.isNotEmpty) mergedPartialMap[p.id] = p;
    }
    final mergedPartialList = mergedPartialMap.values.toList()
      ..sort((a, b) => a.paidAt.compareTo(b.paidAt));

    final bool mergedPartialEnabled;
    final int mergedPaidPaise;
    final Expense finWinnerOverride = base != null
        ? (_isFinancialGroupChanged(local, base) && !_isFinancialGroupChanged(remote, base)
            ? local
            : (!_isFinancialGroupChanged(local, base) && _isFinancialGroupChanged(remote, base)
                ? remote
                : (isLocalNewer ? local : remote)))
        : (isLocalNewer ? local : remote);
    mergedPartialEnabled = finWinnerOverride.isPartialPaymentEnabled ||
        mergedPartialList.isNotEmpty;

    if (!mergedPartialEnabled) {
      mergedPaidPaise = amountInPaise;
    } else if (mergedPartialList.isNotEmpty) {
      final ledgerSum = mergedPartialList.fold<int>(0, (s, p) => s + p.amountInPaise);
      mergedPaidPaise = ledgerSum.clamp(0, amountInPaise);
      if (mergedPartialList.length != remote.partialPayments.length ||
          mergedPartialList.length != local.partialPayments.length) {
      }
    } else {
      mergedPaidPaise = finWinnerOverride.paidAmountInPaise
          .clamp(0, amountInPaise);
    }

    final String? mergedCustodianId;
    if (base != null) {
      final localChanged =
          local.remainingCustodianMemberId != base.remainingCustodianMemberId;
      final remoteChanged =
          remote.remainingCustodianMemberId != base.remainingCustodianMemberId;
      if (localChanged && !remoteChanged) {
        mergedCustodianId = local.remainingCustodianMemberId;
      } else if (remoteChanged && !localChanged) {
        mergedCustodianId = remote.remainingCustodianMemberId;
      } else {
        mergedCustodianId = isLocalNewer
            ? (local.remainingCustodianMemberId ??
                remote.remainingCustodianMemberId)
            : (remote.remainingCustodianMemberId ??
                local.remainingCustodianMemberId);
      }
    } else {
      mergedCustodianId = isLocalNewer
          ? (local.remainingCustodianMemberId ??
              remote.remainingCustodianMemberId)
          : (remote.remainingCustodianMemberId ??
              local.remainingCustodianMemberId);
    }

    // 9. Timestamps (commutative & associative: never synthesize +1ms drift on one device)
    final latestUpdate = isLocalNewer ? local.updatedAt : remote.updatedAt;
    final DateTime effectiveUpdatedAt = latestUpdate;

    final effectiveCreatedAt = local.createdAt.isBefore(remote.createdAt)
        ? local.createdAt
        : remote.createdAt;

    return Expense(
      id: local.id,
      tripId: local.tripId,
      title: title,
      amountInPaise: amountInPaise,
      category: category,
      paidById: paidById,
      paidByMap: paidByMap,
      splits: splits,
      splitType: splitType,
      location: location,
      receiptUrl: receiptUrl,
      voiceTranscript: voiceTranscript,
      createdAt: effectiveCreatedAt,
      updatedAt: effectiveUpdatedAt,
      isDeleted: false,
      isPartialPaymentEnabled: mergedPartialEnabled,
      paidAmountInPaise: mergedPaidPaise,
      remainingAmountInPaise:
          mergedPartialEnabled ? (amountInPaise - mergedPaidPaise).clamp(0, amountInPaise) : 0,
      paymentStatus: ExpensePaymentStatus.derive(
        amountInPaise: amountInPaise,
        paidAmountInPaise: mergedPaidPaise,
        isPartialPaymentEnabled: mergedPartialEnabled,
      ),
      remainingCustodianMemberId: mergedCustodianId,
      partialPayments: mergedPartialList,
    );
  }

  static bool _isFinancialGroupChanged(Expense a, Expense b) {
    if (a.amountInPaise != b.amountInPaise) return true;
    if (a.paidById != b.paidById) return true;
    if (a.splitType != b.splitType) return true;
    if (a.isPartialPaymentEnabled != b.isPartialPaymentEnabled) return true;
    if (a.paidAmountInPaise != b.paidAmountInPaise) return true;
    if (a.remainingCustodianMemberId != b.remainingCustodianMemberId) return true;
    if (!_splitsEqual(a.splits, b.splits)) return true;
    if (!_mapsEqual(a.paidByMap, b.paidByMap)) return true;
    if (!_partialPaymentsEqual(a.partialPayments, b.partialPayments)) return true;
    return false;
  }

  static bool _partialPaymentsEqual(
    List<ExpensePartialPayment> a,
    List<ExpensePartialPayment> b,
  ) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].paidByMemberId != b[i].paidByMemberId ||
          a[i].amountInPaise != b[i].amountInPaise) {
        return false;
      }
    }
    return true;
  }

  static bool _splitsEqual(List<ExpenseSplit> a, List<ExpenseSplit> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].memberId != b[i].memberId ||
          a[i].amountInPaise != b[i].amountInPaise ||
          a[i].percentage != b[i].percentage ||
          a[i].shares != b[i].shares) {
        return false;
      }
    }
    return true;
  }

  static bool _mapsEqual(Map<String, int>? a, Map<String, int>? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  static bool areExpensesIdentical(Expense a, Expense b) {
    return a.id == b.id &&
        a.title == b.title &&
        a.amountInPaise == b.amountInPaise &&
        a.category == b.category &&
        a.paidById == b.paidById &&
        a.splitType == b.splitType &&
        a.location == b.location &&
        a.receiptUrl == b.receiptUrl &&
        a.voiceTranscript == b.voiceTranscript &&
        a.isDeleted == b.isDeleted &&
        a.isPartialPaymentEnabled == b.isPartialPaymentEnabled &&
        a.paidAmountInPaise == b.paidAmountInPaise &&
        a.remainingAmountInPaise == b.remainingAmountInPaise &&
        a.paymentStatus == b.paymentStatus &&
        a.remainingCustodianMemberId == b.remainingCustodianMemberId &&
        _partialPaymentsEqual(a.partialPayments, b.partialPayments) &&
        _splitsEqual(a.splits, b.splits) &&
        _mapsEqual(a.paidByMap, b.paidByMap);
  }

  static bool _areExpensesIdentical(Expense a, Expense b) => areExpensesIdentical(a, b);
}

/// Canonical facade exposing [mergeExpenses] for conflict-free offline & P2P reconciliation.
class ExpenseMerge {
  const ExpenseMerge._();

  /// Deterministically merges [local] and [remote] (optionally against common [base]),
  /// unioning unique partial payment entries and respecting soft-delete tombstones.
  static Expense mergeExpenses({
    required Expense local,
    required Expense remote,
    Expense? base,
    void Function(FinancialConflictRecord)? onConflict,
  }) {
    return ExpenseMergeEngine.merge3Way(
      local: local,
      remote: remote,
      base: base,
      onConflict: onConflict,
    );
  }
}

/// Result of merging a local expense list with a successful server snapshot.
class ExpenseMergeOutcome {
  final List<Expense> expenses;

  /// Local expenses the server no longer returns and that are not pending upload.
  final Set<String> remoteDeletedIds;

  /// Local expenses that exist locally but NOT on the server (need addExpense / POST).
  final Set<String> localCreatedIds;

  /// Local expenses that exist on the server but have newer local edits (need updateExpense / PUT).
  final Set<String> localUpdatedIds;

  /// Financial conflict records capturing concurrent amount/split modifications.
  final List<FinancialConflictRecord> financialConflicts;

  /// Backward-compatible combined set of local expenses needing synchronization.
  Set<String> get localNewerIds => {...localCreatedIds, ...localUpdatedIds};

  const ExpenseMergeOutcome({
    required this.expenses,
    required this.remoteDeletedIds,
    this.localCreatedIds = const {},
    this.localUpdatedIds = const {},
    this.financialConflicts = const [],
    Set<String>? localNewerIds,
  });
}

/// Merges expenses without letting an omitted server row resurrect a delete,
/// while performing field-level 3-way merge on concurrent edits.
ExpenseMergeOutcome mergeAuthoritativeExpenses({
  required List<Expense> localExpenses,
  required List<Expense> serverExpenses,
  required Set<String> pendingDeletedIds,
  required Map<String, Expense> pendingUpserts,
  required Set<String> tombstonedIds,
  Map<String, Expense>? pendingBaseExpenses,
}) {
  final localById = <String, Expense>{
    for (final expense in localExpenses) expense.id: expense,
  };
  final localByCompositeKey = <String, Expense>{
    for (final expense in localExpenses)
      if (!expense.isDeleted &&
          !pendingDeletedIds.contains(expense.id) &&
          !tombstonedIds.contains(expense.id))
        DeterministicLedgerReconciler.computeExpenseCompositeKeyForExpense(
          expense,
        ): expense,
  };
  final serverIds = serverExpenses.map((expense) => expense.id).toSet();
  final merged = <String, Expense>{};
  final canonicalIdByCompositeKey = <String, String>{};
  final remoteDeletedIds = <String>{};
  final localCreatedIds = <String>{};
  final localUpdatedIds = <String>{};
  final financialConflicts = <FinancialConflictRecord>[];

  bool isBlocked(String id) =>
      pendingDeletedIds.contains(id) || tombstonedIds.contains(id);

  String canonicalPairId(String a, String b) => a.compareTo(b) <= 0 ? a : b;

  Expense retargetExpenseId(Expense expense, String canonicalId) {
    if (expense.id == canonicalId) return expense;
    final updatedPayments = expense.partialPayments
        .map((p) => p.copyWith(expenseId: canonicalId))
        .toList();
    return expense.copyWith(
      id: canonicalId,
      partialPayments: updatedPayments,
    );
  }

  for (final server in serverExpenses) {
    if (server.isDeleted || isBlocked(server.id)) {
      remoteDeletedIds.add(server.id);
      continue;
    }

    final compositeKey =
        DeterministicLedgerReconciler.computeExpenseCompositeKeyForExpense(
          server,
        );
    final pending = pendingUpserts[server.id];
    final local = localById[server.id];
    final alreadyMergedId = canonicalIdByCompositeKey[compositeKey];
    final compositeLocal = localByCompositeKey[compositeKey];

    if (pending != null) {
      // Determine the true base ancestor for 3-way merge.
      // 1. Prefer explicit baseExpense recorded when the mutation was enqueued.
      // 2. If absent and local snapshot differs from pending, local is the pre-mutation base.
      // 3. Otherwise, if local is just the optimistic cache identical to pending, base is null.
      Expense? base = pendingBaseExpenses?[server.id];
      if (base == null && local != null) {
        final isLocalOptimisticCopyOfPending =
            local.updatedAt == pending.updatedAt &&
            local.amountInPaise == pending.amountInPaise &&
            local.title == pending.title;
        if (!isLocalOptimisticCopyOfPending) {
          base = local;
        }
      }

      // 3-way merge between local pending edit, incoming server version, and base snapshot
      final mergedExpense = ExpenseMergeEngine.merge3Way(
        local: pending,
        remote: server,
        base: base,
        onConflict: (c) => financialConflicts.add(c),
      );
      merged[server.id] = mergedExpense;
      canonicalIdByCompositeKey[compositeKey] = server.id;
      final bool hasRealChange = !ExpenseMergeEngine.areExpensesIdentical(mergedExpense, server);
      if (hasRealChange && mergedExpense.updatedAt.isAfter(server.updatedAt)) {
        localUpdatedIds.add(server.id);
      }
      continue;
    }

    if (local != null && !local.isDeleted) {
      // 3-way field-level reconciliation between local version and server version
      final mergedExpense = ExpenseMergeEngine.merge3Way(
        local: local,
        remote: server,
        onConflict: (c) => financialConflicts.add(c),
      );
      merged[server.id] = mergedExpense;
      canonicalIdByCompositeKey[compositeKey] = server.id;
      final bool hasRealChange = !ExpenseMergeEngine.areExpensesIdentical(mergedExpense, server);
      if (hasRealChange && mergedExpense.updatedAt.isAfter(server.updatedAt)) {
        localUpdatedIds.add(server.id);
      }
      continue;
    }

    if (alreadyMergedId != null && merged.containsKey(alreadyMergedId)) {
      final existingMerged = merged.remove(alreadyMergedId)!;
      final mergedComposite = ExpenseMergeEngine.merge3Way(
        local: existingMerged,
        remote: server,
        onConflict: (c) => financialConflicts.add(c),
      );
      final targetId = canonicalPairId(alreadyMergedId, server.id);
      merged[targetId] = retargetExpenseId(mergedComposite, targetId);
      canonicalIdByCompositeKey[compositeKey] = targetId;
      continue;
    }

    if (compositeLocal != null && !compositeLocal.isDeleted) {
      final mergedComposite = ExpenseMergeEngine.merge3Way(
        local: compositeLocal,
        remote: server,
        onConflict: (c) => financialConflicts.add(c),
      );
      final targetId = canonicalPairId(compositeLocal.id, server.id);
      merged[targetId] = retargetExpenseId(mergedComposite, targetId);
      canonicalIdByCompositeKey[compositeKey] = targetId;
      continue;
    }

    merged[server.id] = server;
    canonicalIdByCompositeKey[compositeKey] = server.id;
  }

  for (final local in localExpenses) {
    if (local.isDeleted || isBlocked(local.id)) {
      remoteDeletedIds.add(local.id);
      continue;
    }
    if (merged.containsKey(local.id)) continue;

    final compositeKey =
        DeterministicLedgerReconciler.computeExpenseCompositeKeyForExpense(
          local,
        );
    final existingCompositeTarget = canonicalIdByCompositeKey[compositeKey];
    if (existingCompositeTarget != null &&
        merged.containsKey(existingCompositeTarget)) {
      final existing = merged.remove(existingCompositeTarget)!;
      final pending = pendingUpserts[local.id];
      final localToMerge = pending ?? local;
      final mergedComposite = ExpenseMergeEngine.merge3Way(
        local: localToMerge,
        remote: existing,
        onConflict: (c) => financialConflicts.add(c),
      );
      final targetId = canonicalPairId(localToMerge.id, existing.id);
      merged[targetId] = retargetExpenseId(mergedComposite, targetId);
      canonicalIdByCompositeKey[compositeKey] = targetId;
      continue;
    }

    final pending = pendingUpserts[local.id];
    if (pending != null) {
      merged[local.id] = pending;
      canonicalIdByCompositeKey[compositeKey] = local.id;
      continue;
    }

    // In an offline-first mesh architecture, an unacknowledged local or P2P expense
    // omitted from the server snapshot must NEVER be silently deleted.
    // Preserve it locally and schedule it to be synced/uploaded to the server.
    if (!serverIds.contains(local.id)) {
      merged[local.id] = local;
      canonicalIdByCompositeKey[compositeKey] = local.id;
      localCreatedIds.add(local.id);
    }
  }

  final expenses = DeterministicLedgerReconciler.sortExpenses(merged.values);

  return ExpenseMergeOutcome(
    expenses: expenses,
    remoteDeletedIds: remoteDeletedIds,
    localCreatedIds: localCreatedIds,
    localUpdatedIds: localUpdatedIds,
    financialConflicts: financialConflicts,
  );
}
