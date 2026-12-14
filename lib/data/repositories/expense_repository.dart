import 'dart:async';
import '../../core/config/feature_flags.dart';
import '../../core/events/app_event_bus.dart';
import '../../core/events/app_events.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_exceptions.dart';
import '../../core/network/realtime_client.dart';
import '../../core/services/connectivity_service.dart';
import '../../domain/engine/balance_engine.dart';
import '../../domain/engine/deterministic_ledger_reconciler.dart';
import '../../domain/engine/expense_merge.dart';
import '../../domain/engine/money_engine.dart';
import '../../domain/engine/settlement_engine.dart';
import '../../domain/models/balance_summary.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/expense_partial_payment.dart';
import '../../domain/models/trip.dart';
import '../services/local_storage_service.dart';
import '../services/sync_service.dart';
import 'package:uuid/uuid.dart';

class ExpenseRepository {
  final LocalStorageService storage;
  final SyncService syncService;
  final ApiClient apiClient;
  final RealtimeClient? realtimeClient;
  final AppEventBus? eventBus;
  final FeatureFlags? featureFlags;
  final ConnectivityService? connectivityService;

  ExpenseRepository({
    required this.storage,
    required this.syncService,
    required this.apiClient,
    this.realtimeClient,
    this.eventBus,
    this.featureFlags,
    this.connectivityService,
  }) {
    storage.addOnClearDataListener(clearLocalCache);
  }

  final Map<String, List<Expense>> _cachedExpensesInMemory = {};
  final Map<String, int> _cachedExpensesRevisions = {};

  /// Invalidates in-memory expense cache. If [tripId] is provided, only that trip's cache is invalidated.
  void invalidateCache([String? tripId]) {
    if (tripId != null) {
      _cachedExpensesInMemory.remove(tripId);
      _cachedExpensesRevisions.remove(tripId);
    } else {
      _cachedExpensesInMemory.clear();
      _cachedExpensesRevisions.clear();
    }
  }

  /// Explicitly purges all cached expenses in memory across account switches or deletion.
  void clearLocalCache() {
    _cachedExpensesInMemory.clear();
    _cachedExpensesRevisions.clear();
  }

  /// Sorts [expenses] in strict reverse-chronological stack order (newest first):
  /// `createdAt` DESC -> `updatedAt` DESC -> `id` DESC.
  static List<Expense> sortExpensesNewestFirst(Iterable<Expense> expenses) {
    final list = expenses.toList();
    list.sort((a, b) {
      final cmpCreated = b.createdAt.compareTo(a.createdAt);
      if (cmpCreated != 0) return cmpCreated;
      final cmpUpdated = b.updatedAt.compareTo(a.updatedAt);
      if (cmpUpdated != 0) return cmpUpdated;
      return b.id.compareTo(a.id);
    });
    return list;
  }

  /// Synchronously returns cached expenses for a trip without network latency.
  List<Expense> getCachedExpenses(String tripId) {
    final currentRevision = storage.getExpensesRevision(tripId);
    if (_cachedExpensesInMemory.containsKey(tripId) &&
        _cachedExpensesRevisions[tripId] == currentRevision) {
      return _cachedExpensesInMemory[tripId]!;
    }
    final raw = storage.getSavedExpenses(tripId);
    final logicalTimestamps = <String, int>{};
    final list = <Expense>[];
    for (final json in raw) {
      final exp = Expense.fromJson(json);
      list.add(exp);
      final key = DeterministicLedgerReconciler.keyForRawMap(json);
      if (key.logicalTimestamp != key.createdAtMs) {
        logicalTimestamps[exp.id] = key.logicalTimestamp;
      }
    }
    final sorted = DeterministicLedgerReconciler.sortExpenses(
      list,
      logicalTimestampsById: logicalTimestamps,
    );
    final newestFirst = sortExpensesNewestFirst(sorted);
    _setCachedExpenses(tripId, newestFirst);
    return newestFirst;
  }

  void _setCachedExpenses(String tripId, List<Expense> expenses) {
    _cachedExpensesInMemory[tripId] = expenses;
    _cachedExpensesRevisions[tripId] = storage.getExpensesRevision(tripId);
  }

  /// Loads all expenses recorded for a specific trip.
  /// Uses local-first two-way reconciliation with pending outbox mutation preservation:
  /// Local un-synced expenses and edits are never wiped by older server data,
  /// and locally deleted expenses are never resurrected.
  Future<List<Expense>> getExpenses(String tripId) async {
    final localExpenses = getCachedExpenses(tripId);
    try {
      final res = await apiClient.get('/trips/$tripId/expenses');
      if (res is List) {
        final serverExpenses = res.map((j) => Expense.fromJson(j as Map<String, dynamic>)).toList();

        final pendingMutations = syncService.getPendingMutationsForTrip(tripId);
        final pendingDeletedIds = pendingMutations
            .where((m) => m.type == MutationType.deleteExpense)
            .map((m) => (m.payload['id'] ?? m.payload['expenseId']).toString())
            .toSet();
        final pendingPartialIds = pendingMutations
            .where((m) => m.type == MutationType.recordExpensePartialPayment)
            .map((m) => (m.payload['expenseId'] ?? m.payload['expense_id'] ?? '').toString())
            .where((id) => id.isNotEmpty)
            .toSet();
        final pendingUpserts = <String, Expense>{};
        final pendingBaseExpenses = <String, Expense>{};
        for (final mutation in pendingMutations.where(
          (m) => m.type == MutationType.addExpense || m.type == MutationType.updateExpense,
        )) {
          final pendingExpense = Expense.fromJson(mutation.payload);
          final current = pendingUpserts[pendingExpense.id];
          if (current == null || pendingExpense.updatedAt.isAfter(current.updatedAt)) {
            pendingUpserts[pendingExpense.id] = pendingExpense;
            if (mutation.payload['baseExpense'] is Map<String, dynamic>) {
              try {
                pendingBaseExpenses[pendingExpense.id] = Expense.fromJson(
                  mutation.payload['baseExpense'] as Map<String, dynamic>,
                );
              } catch (_) {}
            }
          }
        }

        final tombstonedIds = storage
            .getDeletedExpenseTombstones(tripId)
            .keys
            .toSet();
        final outcome = mergeAuthoritativeExpenses(
          localExpenses: localExpenses,
          serverExpenses: serverExpenses,
          pendingDeletedIds: pendingDeletedIds,
          pendingUpserts: pendingUpserts,
          pendingBaseExpenses: pendingBaseExpenses,
          tombstonedIds: tombstonedIds,
        );

        await storage.saveExpenses(tripId, outcome.expenses.map((e) => e.toJson()).toList());
        if (outcome.financialConflicts.isNotEmpty) {
          final existingLogs = storage.getSavedActivityLogs(tripId);
          for (final conflict in outcome.financialConflicts) {
            existingLogs.insert(0, {
              'id': 'conflict_${conflict.expenseId}_${conflict.detectedAt.millisecondsSinceEpoch}',
              'tripId': tripId,
              'type': 'financial_conflict_resolved',
              'actorId': 'system',
              'actorName': 'Sync Engine',
              'description': conflict.resolutionDescription,
              'metadata': conflict.toJson(),
              'createdAt': conflict.detectedAt.toIso8601String(),
            });
          }
          await storage.saveActivityLogs(tripId, existingLogs);
        }
        for (final deletedId in outcome.remoteDeletedIds) {
          await storage.markExpenseTombstoned(tripId, deletedId);
        }
        for (final expenseId in outcome.localCreatedIds) {
          Expense? expense;
          for (final candidate in outcome.expenses) {
            if (candidate.id == expenseId) {
              expense = candidate;
              break;
            }
          }
          if (expense == null ||
              pendingUpserts.containsKey(expenseId) ||
              pendingPartialIds.contains(expenseId)) {
            continue;
          }
          await syncService.enqueueMutation(
            MutationType.addExpense,
            expense.toJson(),
            idempotencyKey: expense.id,
            backgroundApiClient: apiClient,
          );
        }
        for (final expenseId in outcome.localUpdatedIds) {
          Expense? expense;
          for (final candidate in outcome.expenses) {
            if (candidate.id == expenseId) {
              expense = candidate;
              break;
            }
          }
          if (expense == null ||
              pendingUpserts.containsKey(expenseId) ||
              pendingPartialIds.contains(expenseId)) {
            continue;
          }
          await syncService.enqueueMutation(
            MutationType.updateExpense,
            expense.toJson(),
            idempotencyKey: expense.id,
            backgroundApiClient: apiClient,
          );
        }
        final newestFirst = sortExpensesNewestFirst(outcome.expenses);
        _setCachedExpenses(tripId, newestFirst);
        return newestFirst;
      }
    } catch (_) {
      // Offline fallback: return durable local cache
    }

    return localExpenses;
  }

  void _validatePartialExpenseState(Expense expense) {
    if (!expense.isPartialPaymentEnabled) return;
    if (expense.paidAmountInPaise < 0 || expense.paidAmountInPaise > expense.amountInPaise) {
      throw ArgumentError(
        'Paid amount (${expense.paidAmountInPaise} paise) must be between 0 and total amount (${expense.amountInPaise} paise).',
      );
    }
    if (expense.partialPayments.isNotEmpty) {
      final sum = expense.partialPayments.fold<int>(0, (s, p) => s + p.amountInPaise);
      if (sum > expense.amountInPaise) {
        throw ArgumentError(
          'Recorded partial installments ($sum paise) exceed total expense amount (${expense.amountInPaise} paise).',
        );
      }
    }
  }

  /// Adds a new expense to the trip after verifying deterministic zero-sum split equality.
  Future<Expense> addExpense(Expense expense) async {
    _validatePartialExpenseState(expense);
    // Deterministic client-side validation
    final isValid = MoneyEngine.validateSplits(expense.amountInPaise, expense.splits);
    if (!isValid) {
      throw ArgumentError('The sum of expense splits must strictly equal the total expense amount');
    }

    final canonicalId =
        expense.id.trim().isEmpty ? const Uuid().v4() : expense.id.trim();
    final canonicalExpense =
        canonicalId == expense.id ? expense : expense.copyWith(id: canonicalId);

    // 1. FAST LOCAL HYDRATION & ATOMIC COMMIT:
    // Generate UUID v4 + deterministic SHA-256 client_mutation_id BEFORE inserting into SQLite.
    final now = DateTime.now();
    final mutationUuid = const Uuid().v4();
    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: canonicalExpense.tripId,
      entityId: canonicalExpense.id,
      operationType: MutationType.addExpense.name,
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );
    if (storage.isClientMutationProcessed(clientMutationId)) {
      return canonicalExpense;
    }

    final rawCache = getCachedExpenses(canonicalExpense.tripId).toList();
    rawCache.removeWhere((e) => e.id == canonicalExpense.id);
    rawCache.add(canonicalExpense);
    final currentExpenses = DeterministicLedgerReconciler.sortExpenses(rawCache);

    final queue = syncService.getAllMutations();
    final effectiveUserId = storage.getSavedUser()?['id'] as String? ??
        storage.getSavedUser()?['accountId'] as String?;
    final compositeKey =
        DeterministicLedgerReconciler.computeExpenseCompositeKeyForExpense(
          canonicalExpense,
        );
    final payload = Map<String, dynamic>.from(canonicalExpense.toJson())
      ..['clientMutationId'] = clientMutationId
      ..['client_mutation_id'] = clientMutationId
      ..['expenseCompositeKey'] = compositeKey;
    final mutation = SyncMutation(
      id: mutationUuid,
      clientMutationId: clientMutationId,
      idempotencyKey: canonicalExpense.id,
      userId: effectiveUserId,
      type: MutationType.addExpense,
      payload: payload,
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    final serializedExpenses = currentExpenses.map((e) {
      final json = e.toJson();
      json['expenseCompositeKey'] =
          DeterministicLedgerReconciler.computeExpenseCompositeKeyForExpense(e);
      if (e.id == canonicalExpense.id) {
        json['clientMutationId'] = clientMutationId;
        json['client_mutation_id'] = clientMutationId;
      }
      return json;
    }).toList();

    await storage.commitAtomicMutationBatch(
      updatedExpensesByTrip: {
        canonicalExpense.tripId: serializedExpenses,
      },
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );
    _setCachedExpenses(canonicalExpense.tripId, currentExpenses);
    eventBus?.emit(ExpenseCreatedEvent(tripId: canonicalExpense.tripId, expense: canonicalExpense));

    _logLocalActivity(
      tripId: canonicalExpense.tripId,
      type: 'expense_added',
      description: 'Added "${canonicalExpense.title}" for ₹${(canonicalExpense.amountInPaise / 100).toStringAsFixed(2)}',
      metadata: {'expenseId': canonicalExpense.id, 'amountInPaise': canonicalExpense.amountInPaise},
    );

    _triggerPostWriteSync(canonicalExpense.tripId);
    return canonicalExpense;
  }

  /// Updates an existing expense after verifying deterministic zero-sum split equality.
  Future<Expense> updateExpense(Expense expense) async {
    _validatePartialExpenseState(expense);
    final isValid = MoneyEngine.validateSplits(expense.amountInPaise, expense.splits);
    if (!isValid) {
      throw ArgumentError('The sum of expense splits must strictly equal the total expense amount');
    }

    // Generate deterministic SHA-256 client_mutation_id BEFORE updating SQLite & outbox atomically
    final now = DateTime.now();
    final rawCache = getCachedExpenses(expense.tripId).toList();
    final idx = rawCache.indexWhere((e) => e.id == expense.id);
    final Expense? baseExpense = idx != -1 ? rawCache[idx] : null;

    if (idx != -1) {
      rawCache[idx] = expense;
    } else {
      rawCache.add(expense);
    }
    final currentExpenses = DeterministicLedgerReconciler.sortExpenses(rawCache);

    final queue = syncService.getAllMutations();
    final effectiveUserId = storage.getSavedUser()?['id'] as String? ??
        storage.getSavedUser()?['accountId'] as String?;
    final mutationUuid = const Uuid().v4();
    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: expense.tripId,
      entityId: expense.id,
      operationType: MutationType.updateExpense.name,
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );
    if (storage.isClientMutationProcessed(clientMutationId)) {
      return expense;
    }
    final expensePayload = expense.toJson()
      ..['clientMutationId'] = clientMutationId
      ..['client_mutation_id'] = clientMutationId;
    if (baseExpense != null) {
      expensePayload['baseExpense'] = baseExpense.toJson();
    }
    final mutation = SyncMutation(
      id: mutationUuid,
      clientMutationId: clientMutationId,
      idempotencyKey: expense.id,
      userId: effectiveUserId,
      type: MutationType.updateExpense,
      payload: expensePayload,
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    final serializedExpenses = currentExpenses.map((e) {
      final json = e.toJson();
      if (e.id == expense.id) {
        json['clientMutationId'] = clientMutationId;
        json['client_mutation_id'] = clientMutationId;
      }
      return json;
    }).toList();

    await storage.commitAtomicMutationBatch(
      updatedExpensesByTrip: {
        expense.tripId: serializedExpenses,
      },
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );
    _setCachedExpenses(expense.tripId, currentExpenses);
    eventBus?.emit(ExpenseUpdatedEvent(tripId: expense.tripId, expense: expense));

    _logLocalActivity(
      tripId: expense.tripId,
      type: 'expense_updated',
      description: 'Updated "${expense.title}" for ₹${(expense.amountInPaise / 100).toStringAsFixed(2)}',
      metadata: {'expenseId': expense.id, 'amountInPaise': expense.amountInPaise},
    );

    _triggerPostWriteSync(expense.tripId);
    return expense;
  }


  /// Deletes an expense by ID and updates local cache.
  Future<void> deleteExpense({
    required String tripId,
    required String expenseId,
  }) async {

    final currentExpenses = getCachedExpenses(tripId);
    final index = currentExpenses.indexWhere((e) => e.id == expenseId);
    String deletedTitle = 'Expense';
    if (index != -1) {
      deletedTitle = currentExpenses[index].title;
      currentExpenses.removeAt(index);
    }

    final now = DateTime.now();
    final queue = syncService.getAllMutations();
    final effectiveUserId = storage.getSavedUser()?['id'] as String? ??
        storage.getSavedUser()?['accountId'] as String?;
    final mutationUuid = const Uuid().v4();
    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: expenseId,
      operationType: MutationType.deleteExpense.name,
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );
    final mutation = SyncMutation(
      id: mutationUuid,
      clientMutationId: clientMutationId,
      idempotencyKey: expenseId,
      userId: effectiveUserId,
      type: MutationType.deleteExpense,
      payload: {
        'tripId': tripId,
        'expenseId': expenseId,
        'clientMutationId': clientMutationId,
        'client_mutation_id': clientMutationId,
      },
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    await storage.commitAtomicMutationBatch(
      updatedExpensesByTrip: {
        tripId: currentExpenses.map((e) => e.toJson()).toList(),
      },
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
      tombstoneToAdd: {'tripId': tripId, 'expenseId': expenseId},
    );
    eventBus?.emit(ExpenseDeletedEvent(tripId: tripId, expenseId: expenseId));

    _logLocalActivity(
      tripId: tripId,
      type: 'expense_deleted',
      description: 'Deleted expense "$deletedTitle"',
      metadata: {'expenseId': expenseId},
    );

    _triggerPostWriteSync(tripId);
  }

  void _triggerPostWriteSync(String tripId) {
    if (connectivityService != null && !connectivityService!.isOnline) {
      return;
    }
    unawaited(
      syncService.syncTripAfterWrite(
        tripId,
        apiClient: apiClient,
        onPullTripDelta: (id) async {
          await getExpenses(id);
          await getSettlements(id);
          final uid = storage.getSavedUser()?['id']?.toString() ?? '';
          if (uid.isNotEmpty) {
            await syncPendingVerifications(uid);
          }
          final cachedTrip =
              storage.getSavedTrips().where((t) => t['id'] == id).firstOrNull;
          if (cachedTrip != null) {
            eventBus?.emit(TripUpdatedEvent(trip: Trip.fromJson(cachedTrip)));
          }
        },
      ),
    );
  }

  /// Records a partial/installment payment in integer paise against [expenseId].
  ///
  /// Strictly rejects payments `<= 0` or exceeding `remainingAmountInPaise`,
  /// updates local SQLite & outbox atomically, and broadcasts reactive balance updates.
  Future<Expense> recordPartialPayment({
    required String tripId,
    required String expenseId,
    required String paidByMemberId,
    required int amountInPaise,
    String? note,
    String paymentMethod = 'direct',
    String? paymentId,
    String? currentUserId,
  }) async {

    final currentExpenses = getCachedExpenses(tripId);
    final idx = currentExpenses.indexWhere((e) => e.id == expenseId);
    if (idx == -1) {
      throw StateError('Expense $expenseId not found in trip $tripId');
    }

    final existing = currentExpenses[idx];
    final effectiveActorId =
        currentUserId ?? storage.getSavedUser()?['id']?.toString() ?? '';
    if (effectiveActorId.isNotEmpty) {
      final tripJson = storage
          .getSavedTrips()
          .where((t) => t['id'] == tripId)
          .firstOrNull;
      if (tripJson != null) {
        final trip = Trip.fromJson(tripJson);
        if (!canManageRemainingCustody(
          expense: existing,
          trip: trip,
          currentUserId: effectiveActorId,
        )) {
          throw StateError(
            'Only the remaining payment custodian can record this installment.',
          );
        }
      }
    }
    SettlementEngine.validatePartialPayment(
      expense: existing,
      paymentAmountInPaise: amountInPaise,
    );

    final now = DateTime.now();
    final canonicalPaymentId =
        (paymentId != null && paymentId.trim().isNotEmpty)
            ? paymentId.trim()
            : const Uuid().v4();
    final mutationUuid = const Uuid().v4();
    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: canonicalPaymentId,
      operationType: MutationType.recordExpensePartialPayment.name,
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );
    final newPayment = ExpensePartialPayment(
      id: canonicalPaymentId,
      expenseId: expenseId,
      tripId: tripId,
      paidByMemberId: paidByMemberId,
      amountInPaise: amountInPaise,
      note: (note != null && note.trim().isNotEmpty) ? note.trim() : null,
      paymentMethod: paymentMethod,
      clientMutationId: clientMutationId,
      paidAt: now,
      createdAt: now,
    );

    // Seed an implicit initial payment entry if partial tracking existed without ledger rows
    final basePayments = List<ExpensePartialPayment>.from(existing.partialPayments);
    if (basePayments.isEmpty && existing.paidAmountInPaise > 0) {
      if (existing.paidByMap != null && existing.paidByMap!.isNotEmpty) {
        existing.paidByMap!.forEach((mId, amt) {
          if (amt > 0) {
            basePayments.add(ExpensePartialPayment(
              id: 'epp_init_${existing.id}_$mId',
              expenseId: expenseId,
              tripId: tripId,
              paidByMemberId: mId,
              amountInPaise: amt,
              note: 'Advance payment',
              paymentMethod: 'direct',
              paidAt: existing.createdAt,
              createdAt: existing.createdAt,
            ));
          }
        });
      } else {
        basePayments.add(ExpensePartialPayment(
          id: 'epp_init_${existing.id}',
          expenseId: expenseId,
          tripId: tripId,
          paidByMemberId: existing.paidById,
          amountInPaise: existing.paidAmountInPaise,
          note: 'Advance payment',
          paymentMethod: 'direct',
          paidAt: existing.createdAt,
          createdAt: existing.createdAt,
        ));
      }
    }

    final nextPayments = DeterministicLedgerReconciler.sortPartialPayments([
      ...basePayments,
      newPayment,
    ]);
    final nextPaidPaise = existing.paidAmountInPaise + amountInPaise;
    final nextRemainingPaise = (existing.amountInPaise - nextPaidPaise).clamp(0, existing.amountInPaise);
    final nextStatus = ExpensePaymentStatus.derive(
      amountInPaise: existing.amountInPaise,
      paidAmountInPaise: nextPaidPaise,
      isPartialPaymentEnabled: true,
    );

    final nextPaidByMap = <String, int>{};
    for (final p in nextPayments) {
      nextPaidByMap[p.paidByMemberId] = (nextPaidByMap[p.paidByMemberId] ?? 0) + p.amountInPaise;
    }

    final updatedExpense = existing.copyWith(
      isPartialPaymentEnabled: true,
      paidAmountInPaise: nextPaidPaise,
      remainingAmountInPaise: nextRemainingPaise,
      paymentStatus: nextStatus,
      paidByMap: nextPaidByMap,
      partialPayments: nextPayments,
      updatedAt: now,
    );

    currentExpenses[idx] = updatedExpense;
    final sortedExpenses = DeterministicLedgerReconciler.sortExpenses(currentExpenses);

    final queue = syncService.getAllMutations();
    final effectiveUserId = storage.getSavedUser()?['id'] as String? ??
        storage.getSavedUser()?['accountId'] as String?;
    final mutation = SyncMutation(
      id: mutationUuid,
      clientMutationId: clientMutationId,
      idempotencyKey: clientMutationId,
      userId: effectiveUserId,
      type: MutationType.recordExpensePartialPayment,
      payload: {
        ...newPayment.toJson(),
        'clientMutationId': clientMutationId,
        'client_mutation_id': clientMutationId,
        'expenseUpdated': updatedExpense.toJson(),
      },
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    final serializedExpenses = sortedExpenses.map((e) {
      final json = e.toJson();
      if (e.id == expenseId) {
        json['clientMutationId'] = clientMutationId;
        json['client_mutation_id'] = clientMutationId;
      }
      return json;
    }).toList();

    await storage.commitAtomicMutationBatch(
      updatedExpensesByTrip: {
        tripId: serializedExpenses,
      },
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );
    _setCachedExpenses(tripId, sortedExpenses);
    eventBus?.emit(ExpenseUpdatedEvent(tripId: tripId, expense: updatedExpense));

    _logLocalActivity(
      tripId: tripId,
      type: 'expense_partial_payment_recorded',
      description: 'Recorded payment of ₹${(amountInPaise / 100).toStringAsFixed(2)} toward "${existing.title}"',
      metadata: {
        'expenseId': expenseId,
        'paymentId': newPayment.id,
        'amountInPaise': amountInPaise,
        'paidAmountInPaise': nextPaidPaise,
        'remainingAmountInPaise': nextRemainingPaise,
      },
    );

    unawaited(syncService.flushQueue(apiClient));
    return updatedExpense;
  }

  /// Returns whether [currentUserId] is allowed to pay or transfer the
  /// remaining balance on [expense].
  ///
  /// Only [Expense.effectiveRemainingCustodianId] can manage it, unless that
  /// custodian converted to `isVirtual == true` (departed/deleted), in which
  /// case the trip creator / active real members automatically unlock access.
  static bool canManageRemainingCustody({
    required Expense expense,
    required Trip trip,
    required String currentUserId,
  }) {
    if (currentUserId.isEmpty) return false;
    final currentMember = trip.members
        .where(
          (m) =>
              !m.isMerged &&
              (m.userId == currentUserId || m.id == currentUserId),
        )
        .firstOrNull;

    final custodianId = expense.effectiveRemainingCustodianId;
    final custodianMember = trip.members
        .where(
          (m) =>
              !m.isMerged &&
              (m.id == custodianId || m.userId == custodianId),
        )
        .firstOrNull;

    if (custodianMember == null || custodianMember.isVirtual) {
      final isCreator = trip.creatorId == currentUserId ||
          (currentMember?.isCreator ?? false);
      return isCreator || (currentMember != null && !currentMember.isVirtual);
    }

    return currentMember != null && currentMember.id == custodianMember.id;
  }

  /// Transfers custody of the remaining unpaid balance on [expenseId] to
  /// [newCustodianMemberId] locally (SQLite + outbox) and syncs to backend.
  Future<Expense> transferRemainingCustody({
    required String tripId,
    required String expenseId,
    required String newCustodianMemberId,
    required String currentUserId,
  }) async {
    final currentExpenses = getCachedExpenses(tripId);
    final idx = currentExpenses.indexWhere((e) => e.id == expenseId);
    if (idx == -1) {
      throw StateError('Expense $expenseId not found in trip $tripId');
    }

    final existing = currentExpenses[idx];
    final tripJson = storage
        .getSavedTrips()
        .where((t) => t['id'] == tripId)
        .firstOrNull;
    if (tripJson != null) {
      final trip = Trip.fromJson(tripJson);
      if (!canManageRemainingCustody(
        expense: existing,
        trip: trip,
        currentUserId: currentUserId,
      )) {
        throw StateError(
          'Only the current custodian can transfer remaining payment custody.',
        );
      }
      final targetExists = trip.members.any(
        (m) => !m.isMerged && m.id == newCustodianMemberId,
      );
      if (!targetExists) {
        throw ArgumentError('Target member not found in trip.');
      }
    }

    final now = DateTime.now();
    final updatedExpense = existing.copyWith(
      remainingCustodianMemberId: newCustodianMemberId,
      updatedAt: now,
    );

    currentExpenses[idx] = updatedExpense;
    final sortedExpenses =
        DeterministicLedgerReconciler.sortExpenses(currentExpenses);

    final clientMutationId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: expenseId,
      operationType: 'transferCustody',
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );
    final mutation = SyncMutation(
      id: const Uuid().v4(),
      clientMutationId: clientMutationId,
      idempotencyKey: clientMutationId,
      userId: currentUserId,
      type: MutationType.transferExpenseCustody,
      payload: {
        ...updatedExpense.toJson(),
        'expenseId': expenseId,
        'tripId': tripId,
        'targetMemberId': newCustodianMemberId,
        'newCustodianMemberId': newCustodianMemberId,
        'clientMutationId': clientMutationId,
        'client_mutation_id': clientMutationId,
      },
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );

    final queue = syncService.getAllMutations()..add(mutation);
    await storage.commitAtomicMutationBatch(
      updatedExpensesByTrip: {
        tripId: sortedExpenses.map((e) => e.toJson()).toList(),
      },
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );
    _setCachedExpenses(tripId, sortedExpenses);
    eventBus?.emit(ExpenseUpdatedEvent(tripId: tripId, expense: updatedExpense));

    try {
      await apiClient.patch(
        '/trips/$tripId/expenses/$expenseId/custody',
        body: {
          'targetMemberId': newCustodianMemberId,
          'newCustodianMemberId': newCustodianMemberId,
          'clientMutationId': clientMutationId,
          'client_mutation_id': clientMutationId,
        },
      );
      await syncService.markMutationAcked(mutation);
    } catch (_) {
      // Offline fallback remains queued in outbox
      syncService.flushOutbox();
    }

    return updatedExpense;
  }

  /// Computes the live balance summary for a trip.
  /// Always derives balances from local canonical expenses and settlements
  /// to guarantee 100% deterministic agreement with the displayed expense list.
  Future<BalanceSummary> getBalanceSummary({
    required Trip trip,
    required String currentUserId,
  }) async {
    final savedSettlements = storage.getSavedTripSettlements(trip.id);
    final expenses = getCachedExpenses(trip.id);

    return BalanceEngine.calculateBalances(
      members: trip.members,
      expenses: expenses,
      settlements: savedSettlements,
      currentUserId: currentUserId,
    );
  }

  /// Returns cached settlements for a trip.
  List<Map<String, dynamic>> getCachedSettlements(String tripId) {
    return storage.getSavedTripSettlements(tripId);
  }

  /// Fetches authoritative settlements for a trip from the server and updates local cache.
  Future<List<Map<String, dynamic>>> getSettlements(String tripId) async {
    final cached = storage.getSavedTripSettlements(tripId);
    try {
      final res = await apiClient.get('/trips/$tripId/settlements');
      if (res is List) {
        final serverList = res.map((e) => Map<String, dynamic>.from(e as Map)).toList();

        // Inspect pending settlement mutations to avoid dropping offline recorded settlements
        final pendingMutations = syncService.getPendingMutationsForTrip(tripId);
        final pendingSettlementIds = pendingMutations
            .where((m) => m.type == MutationType.recordTripSettlement)
            .map((m) => (m.payload['id'] ?? m.payload['settlementId']).toString())
            .toSet();

        final mergedMap = <String, Map<String, dynamic>>{};
        for (final c in cached) {
          final id = c['id']?.toString() ?? '';
          if (id.isNotEmpty) mergedMap[id] = c;
        }
        for (final s in serverList) {
          final id = s['id']?.toString() ?? '';
          if (id.isNotEmpty) {
            // Keep local version if pending unpushed update
            if (pendingSettlementIds.contains(id) && mergedMap.containsKey(id)) {
              continue;
            }
            mergedMap[id] = s;
          }
        }

        final mergedList = DeterministicLedgerReconciler.sortSettlementMaps(
          mergedMap.values,
        );
        await storage.saveTripSettlements(tripId, mergedList);
        return mergedList;
      }
    } catch (_) {
      // Offline fallback to cached settlements
    }
    return cached;
  }

  /// Fetches pending settlement verifications across all user trips from the server.
  Future<void> syncPendingVerifications(String currentUserId) async {
    if (currentUserId.isEmpty) return;
    try {
      final res = await apiClient.get('/settlements/pending');
      if (res is Map<String, dynamic>) {
        final pendingList = (res['pending'] as List?) ?? [];
        for (final p in pendingList) {
          if (p is Map) {
            final pMap = Map<String, dynamic>.from(p);
            await storage.addPaymentVerification(pMap);
          }
        }
        final disputedList = (res['disputed'] as List?) ?? [];
        for (final d in disputedList) {
          if (d is Map) {
            final dMap = Map<String, dynamic>.from(d);
            await storage.addPaymentVerification(dMap);
          }
        }
      }
    } catch (_) {
      // Background sync non-blocking
    }
  }

  /// Records a direct settlement payment between two members.
  Future<void> recordSettlement({
    required String tripId,
    required String fromMemberId,
    required String toMemberId,
    required int amountInPaise,
    String? settlementId,
    String? paymentReference,
    String? recipientUpiId,
    String? fromName,
    String? toName,
    String? note,
    String paymentStatus = 'marked_paid',
    String? tripName,
    String? fromUserId,
    String? toUserId,
  }) async {
    // Generate canonical UUID v4 + deterministic SHA-256 client_mutation_id BEFORE inserting into SQLite
    final now = DateTime.now();
    final id = (settlementId != null && settlementId.trim().isNotEmpty)
        ? settlementId.trim()
        : const Uuid().v4();
    final stlClientMutationId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: id,
      operationType: MutationType.recordTripSettlement.name,
      logicalTimestampMs: now.millisecondsSinceEpoch,
    );
    if (storage.isClientMutationProcessed(stlClientMutationId)) {
      return;
    }

    final isActuallyPaid = paymentStatus == 'confirmed' || paymentStatus == 'paid' || paymentStatus == 'completed' || paymentStatus == 'manual_settled';
    final nowIso = now.toIso8601String();
    final payload = {
      'id': id,
      'tripId': tripId,
      'clientMutationId': stlClientMutationId,
      'client_mutation_id': stlClientMutationId,
      'fromMemberId': fromMemberId,
      'toMemberId': toMemberId,
      'amountInPaise': amountInPaise,
      'paymentReference': paymentReference,
      'recipientUpiId': recipientUpiId,
      'fromName': fromName,
      'toName': toName,
      'note': note,
      'status': paymentStatus,
      'isSettled': isActuallyPaid,
      'markedPaidAt': nowIso,
      'createdAt': nowIso,
    };

    // Save locally + enqueue outbox atomically inside one SQLite transaction
    final saved = storage.getSavedTripSettlements(tripId);
    saved.removeWhere((s) => s['id'] == id);
    saved.add(payload);
    final sortedSettlements = DeterministicLedgerReconciler.sortSettlementMaps(
      saved,
    );

    final queue = syncService.getAllMutations();
    final effectiveUserId = storage.getSavedUser()?['id'] as String? ??
        storage.getSavedUser()?['accountId'] as String?;
    final mutation = SyncMutation(
      id: const Uuid().v4(),
      clientMutationId: stlClientMutationId,
      idempotencyKey: stlClientMutationId,
      userId: effectiveUserId,
      type: MutationType.recordTripSettlement,
      payload: payload,
      createdAt: now,
      syncState: SyncState.localPending,
      outboxStatus: OutboxStatus.pending,
      originDeviceId: storage.getDeviceId(),
    );
    queue.add(mutation);

    await storage.commitAtomicMutationBatch(
      updatedSettlementsByTrip: {tripId: sortedSettlements},
      updatedOutbox: queue.map((m) => m.toJson()).toList(),
    );

    final payerDisplay = fromName ?? 'Member';
    final receiverDisplay = toName ?? 'Member';
    final formattedAmt = (amountInPaise / 100).toStringAsFixed(2);

    // Only save verification request locally if current user is the Receiver (Payee)
    final savedUser = storage.getSavedUser();
    final currentUserId = savedUser != null ? savedUser['id'] as String? : null;
    if (currentUserId != null && toUserId != null && currentUserId == toUserId) {
      final verificationPayload = {
        'id': 'pvr_$id',
        'settlementId': id,
        'tripId': tripId,
        'tripName': tripName ?? 'Trip',
        'payerMemberId': fromMemberId,
        'payerUserId': fromUserId,
        'payerName': payerDisplay,
        'receiverMemberId': toMemberId,
        'receiverUserId': toUserId,
        'receiverName': receiverDisplay,
        'amountInPaise': amountInPaise,
        'paymentMethod': recipientUpiId != null && recipientUpiId.contains('@') ? 'UPI' : 'Direct',
        'paymentReference': paymentReference,
        'recipientUpiId': recipientUpiId,
        'note': note,
        'status': isActuallyPaid ? 'confirmed' : 'pending_verification',
        'markedAt': nowIso,
      };
      await storage.addPaymentVerification(verificationPayload);
    }

    _logLocalActivity(
      tripId: tripId,
      type: 'settlement_recorded',
      description: isActuallyPaid
          ? '$payerDisplay paid ₹$formattedAmt to $receiverDisplay'
          : '$payerDisplay marked ₹$formattedAmt as paid to $receiverDisplay (Pending confirmation)',
      metadata: {
        'settlementId': id,
        'fromMemberId': fromMemberId,
        'toMemberId': toMemberId,
        'amountInPaise': amountInPaise,
        'paymentReference': paymentReference,
        'recipientUpiId': recipientUpiId,
        'status': paymentStatus,
      },
    );

    eventBus?.emit(SettlementRecordedEvent(tripId: tripId));
    _triggerPostWriteSync(tripId);
  }

  bool _isFinalVerificationStatus(String? status) {
    final s = status?.toLowerCase().trim() ?? '';
    return s == 'confirmed' ||
        s == 'confirmed_received' ||
        s == 'settled' ||
        s == 'paid' ||
        s == 'disputed' ||
        s == 'not_received' ||
        s == 'not_received_disputed' ||
        s == 'rejected';
  }

  /// Confirm payment receipt by Receiver (Payee Handshake)
  Future<void> confirmSettlementVerification({
    required String tripId,
    required String verificationId,
    required String settlementId,
    String? receiverName,
    String? payerName,
    int? amountInPaise,
  }) async {
    final settlements = storage.getSavedTripSettlements(tripId);
    final verifs = storage.getSavedPaymentVerifications();
    final v = verifs
        .where(
          (x) =>
              x['id'] == verificationId ||
              x['id'] == settlementId ||
              x['settlementId'] == settlementId ||
              x['settlementId'] == verificationId,
        )
        .firstOrNull;

    final payerMemId = v?['payerMemberId'] as String?;
    final receiverMemId = v?['receiverMemberId'] as String?;
    final payerUsrId = v?['payerUserId'] as String?;
    final receiverUsrId = v?['receiverUserId'] as String?;

    int idx = settlements.indexWhere((s) => s['id'] == settlementId || s['id'] == verificationId);
    if (idx == -1 && payerMemId != null && receiverMemId != null) {
      idx = settlements.indexWhere((s) => s['fromMemberId'] == payerMemId && s['toMemberId'] == receiverMemId);
    }

    final existingStatus = idx != -1
        ? settlements[idx]['status']?.toString()
        : v?['status']?.toString();
    final existingSettled = idx != -1 && settlements[idx]['isSettled'] == true;
    if (existingSettled ||
        _isFinalVerificationStatus(existingStatus) ||
        _isFinalVerificationStatus(v?['status']?.toString())) {
      throw const ConflictException(
        message: 'You already marked this payment. Once verified, this status cannot be changed.',
      );
    }

    // 1. Update all matching verification request records
    await storage.updatePaymentVerificationStatus(verificationId, 'confirmed');
    if (settlementId != verificationId) {
      await storage.updatePaymentVerificationStatus(settlementId, 'confirmed');
    }

    final nowStr = DateTime.now().toIso8601String();
    if (idx != -1) {
      settlements[idx]['status'] = 'confirmed';
      settlements[idx]['isSettled'] = true;
      settlements[idx]['confirmedAt'] = nowStr;
    } else {
      settlements.insert(0, {
        'id': settlementId,
        'tripId': tripId,
        'fromMemberId': payerMemId,
        'toMemberId': receiverMemId,
        'fromUserId': payerUsrId,
        'toUserId': receiverUsrId,
        'fromName': payerName ?? v?['payerName'],
        'toName': receiverName ?? v?['receiverName'],
        'amountInPaise': amountInPaise ?? v?['amountInPaise'] ?? 0,
        'status': 'confirmed',
        'isSettled': true,
        'confirmedAt': nowStr,
        'createdAt': nowStr,
      });
    }
    await storage.saveTripSettlements(tripId, settlements);

    final rName = receiverName ?? 'Receiver';
    final pName = payerName ?? 'Payer';
    final amtStr = amountInPaise != null ? '₹${(amountInPaise / 100).toStringAsFixed(2)}' : 'payment';

    _logLocalActivity(
      tripId: tripId,
      type: 'settlement_confirmed',
      description: '$rName confirmed receiving $amtStr from $pName ✓',
      metadata: {
        'verificationId': verificationId,
        'settlementId': settlementId,
        'status': 'confirmed',
      },
    );

    final confirmMutId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: settlementId,
      operationType: MutationType.confirmTripSettlement.name,
      logicalTimestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    await syncService.enqueueMutation(
      MutationType.confirmTripSettlement,
      {
        'settlementId': settlementId,
        'tripId': tripId,
        'status': 'confirmed',
        'isSettled': true,
        'verificationId': verificationId,
        'clientMutationId': confirmMutId,
        'client_mutation_id': confirmMutId,
      },
      clientMutationId: confirmMutId,
      idempotencyKey: confirmMutId,
      backgroundApiClient: apiClient,
    );

    eventBus?.emit(SettlementRecordedEvent(tripId: tripId));
    // Drain background sync immediately
    _triggerPostWriteSync(tripId);
  }

  /// Dispute payment receipt by Receiver (Payee Handshake)
  Future<void> disputeSettlementVerification({
    required String tripId,
    required String verificationId,
    required String settlementId,
    String? receiverName,
    String? payerName,
    int? amountInPaise,
    String? reason,
  }) async {
    final settlements = storage.getSavedTripSettlements(tripId);
    final verifs = storage.getSavedPaymentVerifications();
    final v = verifs
        .where(
          (x) =>
              x['id'] == verificationId ||
              x['id'] == settlementId ||
              x['settlementId'] == settlementId ||
              x['settlementId'] == verificationId,
        )
        .firstOrNull;

    final idx = settlements.indexWhere(
      (s) => s['id'] == settlementId || s['id'] == verificationId,
    );
    final existingStatus = idx != -1
        ? settlements[idx]['status']?.toString()
        : v?['status']?.toString();
    final existingSettled = idx != -1 && settlements[idx]['isSettled'] == true;
    if (existingSettled ||
        _isFinalVerificationStatus(existingStatus) ||
        _isFinalVerificationStatus(v?['status']?.toString())) {
      throw const ConflictException(
        message: 'You already marked this payment. Once verified, this status cannot be changed.',
      );
    }

    // 1. Update all matching verification request records
    final effectiveReason = reason ?? 'Marked not received by payee';
    await storage.updatePaymentVerificationStatus(
      verificationId,
      'disputed',
      reason: effectiveReason,
    );
    if (settlementId != verificationId) {
      await storage.updatePaymentVerificationStatus(
        settlementId,
        'disputed',
        reason: effectiveReason,
      );
    }

    // 2. Update or insert canonical settlement in local trip storage
    final nowStr = DateTime.now().toIso8601String();
    if (idx != -1) {
      settlements[idx]['status'] = 'disputed';
      settlements[idx]['isSettled'] = false;
      settlements[idx]['disputedAt'] = nowStr;
      settlements[idx]['disputeReason'] = effectiveReason;
    } else {
      settlements.insert(0, {
        'id': settlementId,
        'tripId': tripId,
        'fromMemberId': v?['payerMemberId'],
        'toMemberId': v?['receiverMemberId'],
        'fromUserId': v?['payerUserId'],
        'toUserId': v?['receiverUserId'],
        'fromName': payerName ?? v?['payerName'],
        'toName': receiverName ?? v?['receiverName'],
        'amountInPaise': amountInPaise ?? v?['amountInPaise'] ?? 0,
        'status': 'disputed',
        'isSettled': false,
        'disputedAt': nowStr,
        'disputeReason': effectiveReason,
        'createdAt': nowStr,
      });
    }
    await storage.saveTripSettlements(tripId, settlements);

    final rName = receiverName ?? 'Receiver';
    final pName = payerName ?? 'Payer';
    final amtStr = amountInPaise != null ? '₹${(amountInPaise / 100).toStringAsFixed(2)}' : 'payment';

    _logLocalActivity(
      tripId: tripId,
      type: 'settlement_disputed',
      description: '$rName reported that $amtStr was NOT received from $pName',
      metadata: {
        'verificationId': verificationId,
        'settlementId': settlementId,
        'status': 'disputed',
        'reason': effectiveReason,
      },
    );

    final disputeMutId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: settlementId,
      operationType: MutationType.disputeTripSettlement.name,
      logicalTimestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    await syncService.enqueueMutation(
      MutationType.disputeTripSettlement,
      {
        'settlementId': settlementId,
        'tripId': tripId,
        'reason': effectiveReason,
        'verificationId': verificationId,
        'clientMutationId': disputeMutId,
        'client_mutation_id': disputeMutId,
      },
      clientMutationId: disputeMutId,
      idempotencyKey: disputeMutId,
      backgroundApiClient: apiClient,
    );

    eventBus?.emit(SettlementRecordedEvent(tripId: tripId));
    _triggerPostWriteSync(tripId);
  }

  /// Submit payment proof for disputed or pending settlement (by Payer)
  Future<void> submitSettlementProof({
    required String tripId,
    required String verificationId,
    required String settlementId,
    String? receiverName,
    String? payerName,
    int? amountInPaise,
    String? transactionRef,
    String? proofImageUrl,
    String? proofNote,
  }) async {
    // 1. Update verification request status & proof in local storage
    await storage.updatePaymentVerificationStatus(
      verificationId,
      'proof_submitted',
      transactionRef: transactionRef,
      proofImageUrl: proofImageUrl,
      proofNote: proofNote,
    );

    // 2. Update settlement in local trip storage
    final settlements = storage.getSavedTripSettlements(tripId);
    final idx = settlements.indexWhere((s) => s['id'] == settlementId);
    if (idx != -1) {
      settlements[idx]['status'] = 'proof_submitted';
      settlements[idx]['isSettled'] = false;
      settlements[idx]['transactionRef'] = transactionRef;
      settlements[idx]['proofImageUrl'] = proofImageUrl;
      settlements[idx]['proofNote'] = proofNote;
      settlements[idx]['proofSubmittedAt'] = DateTime.now().toIso8601String();
      await storage.saveTripSettlements(tripId, settlements);
    }

    final rName = receiverName ?? 'Receiver';
    final pName = payerName ?? 'Payer';
    final amtStr = amountInPaise != null ? '₹${(amountInPaise / 100).toStringAsFixed(2)}' : 'payment';

    _logLocalActivity(
      tripId: tripId,
      type: 'payment_proof_submitted',
      description: '$pName submitted payment proof for $amtStr to $rName',
      metadata: {
        'verificationId': verificationId,
        'settlementId': settlementId,
        'transactionRef': transactionRef,
        'status': 'proof_submitted',
      },
    );

    final proofMutId = SyncMutation.computeClientMutationId(
      tripId: tripId,
      entityId: settlementId,
      operationType: MutationType.submitSettlementProof.name,
      logicalTimestampMs: DateTime.now().millisecondsSinceEpoch,
    );
    await syncService.enqueueMutation(
      MutationType.submitSettlementProof,
      {
        'settlementId': settlementId,
        'tripId': tripId,
        'transactionRef': transactionRef,
        'proofImageUrl': proofImageUrl,
        'proofNote': proofNote,
        'verificationId': verificationId,
        'clientMutationId': proofMutId,
        'client_mutation_id': proofMutId,
      },
      clientMutationId: proofMutId,
      idempotencyKey: proofMutId,
      backgroundApiClient: apiClient,
    );
    _triggerPostWriteSync(tripId);
  }

  /// Payer manually resends a confirmation reminder for a PENDING_CONFIRMATION settlement
  /// after the 10-minute cooldown has elapsed.
  Future<void> resendSettlementAlert({
    required String tripId,
    required String settlementId,
  }) async {
    final now = DateTime.now();
    final settlements = storage.getSavedTripSettlements(tripId);
    final idx = settlements.indexWhere((s) => s['id'] == settlementId);
    if (idx != -1) {
      settlements[idx]['lastAlertSentAt'] = now.toIso8601String();
      await storage.saveTripSettlements(tripId, settlements);
    }

    try {
      await apiClient.post(
        '/trips/$tripId/settlements/$settlementId/resend-alert',
        body: {'lastAlertSentAt': now.toIso8601String()},
      );
    } catch (_) {
      // Non-fatal in offline mode; local cooldown still updates cleanly
    }
  }


  void _logLocalActivity({
    required String tripId,
    required String type,
    required String description,
    required Map<String, dynamic> metadata,
  }) {
    final raw = storage.getSavedActivityLogs(tripId);
    final now = DateTime.now();
    final log = {
      'id': 'act_loc_${now.millisecondsSinceEpoch}',
      'tripId': tripId,
      'type': type,
      'actorId': metadata['actorId'] ?? '',
      'actorName': metadata['actorName'] ?? 'You',
      'description': description,
      'metadata': metadata,
      'createdAt': now.toIso8601String(),
    };
    raw.insert(0, log);
    storage.saveActivityLogs(tripId, raw);
  }
}
