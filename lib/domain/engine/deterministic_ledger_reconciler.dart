import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../core/payment/payment_models.dart';
import '../models/expense.dart';
import '../models/expense_partial_payment.dart';
import '../models/settlement_transaction.dart';
import '../models/trip_member.dart';
import 'money_engine.dart';
import 'settlement_engine.dart';

/// Canonical sort key `(logicalTimestamp ASC, createdAtMs ASC, id ASC)` shared
/// across expenses, partial payments, and settlements so independent devices
/// converge to an identical line-by-line ledger order.
class LedgerCanonicalKey implements Comparable<LedgerCanonicalKey> {
  final int logicalTimestamp;
  final int createdAtMs;
  final String id;

  const LedgerCanonicalKey({
    required this.logicalTimestamp,
    required this.createdAtMs,
    required this.id,
  });

  @override
  int compareTo(LedgerCanonicalKey other) {
    final cmpLogical = logicalTimestamp.compareTo(other.logicalTimestamp);
    if (cmpLogical != 0) return cmpLogical;
    final cmpCreated = createdAtMs.compareTo(other.createdAtMs);
    if (cmpCreated != 0) return cmpCreated;
    return id.compareTo(other.id);
  }
}

/// Canonical representation of an active ledger record included in the
/// deterministic `LEDGER-XXXXXX` verification fingerprint.
class LedgerCanonicalTuple {
  final String kind; // 'expense', 'partial_payment', or 'settlement'
  final String id;
  final int amountInPaise;
  final int paidAmountInPaise;
  final bool isDeleted;
  final String versionVector;
  final LedgerCanonicalKey sortKey;
  final String stateDigest;

  const LedgerCanonicalTuple({
    required this.kind,
    required this.id,
    required this.amountInPaise,
    required this.paidAmountInPaise,
    required this.isDeleted,
    required this.versionVector,
    required this.sortKey,
    required this.stateDigest,
  });

  String toCanonicalLine() =>
      '$kind|$id|$amountInPaise|$paidAmountInPaise|$isDeleted|$versionVector|$stateDigest';
}

/// Output of full ledger reconciliation & balance verification for a trip.
class LedgerReconciliationSnapshot {
  final List<Expense> sortedExpenses;
  final List<ExpensePartialPayment> sortedPartialPayments;
  final List<SettlementTransaction> sortedSettlements;
  final Map<String, int> netBalancesInPaise;
  final List<LedgerCanonicalTuple> activeTuples;
  final String fingerprint;
  final String canonicalDigestInput;

  const LedgerReconciliationSnapshot({
    required this.sortedExpenses,
    required this.sortedPartialPayments,
    required this.sortedSettlements,
    required this.netBalancesInPaise,
    required this.activeTuples,
    required this.fingerprint,
    required this.canonicalDigestInput,
  });

  /// Returns true when both devices report the exact same `LEDGER-XXXXXX` code.
  bool matchesFingerprint(String otherFingerprint) {
    return DeterministicLedgerReconciler.normalizeFingerprint(fingerprint) ==
        DeterministicLedgerReconciler.normalizeFingerprint(otherFingerprint);
  }
}

/// Deterministic ledger ordering and SHA-256 verification engine.
///
/// Guarantees that any two offline devices holding the same merged set of
/// expenses, partial payments, and settlements:
/// 1. Order every list strictly by `(logicalTimestamp ASC, createdAtMs ASC, id ASC)`.
/// 2. Compute identical integer-paise net balances via [SettlementEngine] & [MoneyEngine].
/// 3. Produce the exact same 6-hex verification fingerprint (`LEDGER-XXXXXX`).
class DeterministicLedgerReconciler {
  DeterministicLedgerReconciler._();

  static const String fingerprintPrefix = 'LEDGER-';

  /// Derives the deterministic **Trip-Scoped Expense Deduplication Key**:
  /// `SHA-256(tripId + ':' + normalizedExpenseTitle + ':' + amountInPaise + ':' + paidByMemberId + ':' + expenseDateBucket)`.
  ///
  /// Uses UTC `YYYY-MM-DD` as `expenseDateBucket` and collapses inner whitespace
  /// on trimmed lowercase titles so independent offline devices logging or
  /// scanning the same expense converge to the exact same composite key.
  static String computeExpenseCompositeKey({
    required String tripId,
    required String title,
    required int amountInPaise,
    required String paidByMemberId,
    required DateTime createdAt,
  }) {
    final normTrip = tripId.trim();
    final normTitle = title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final normPayer = paidByMemberId.trim();
    final utc = createdAt.toUtc();
    final dateBucket =
        '${utc.year.toString().padLeft(4, '0')}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')}';
    final preimage = '$normTrip:$normTitle:$amountInPaise:$normPayer:$dateBucket';
    return sha256.convert(utf8.encode(preimage)).toString();
  }

  /// Derives the trip-scoped composite deduplication key from an [Expense] model.
  static String computeExpenseCompositeKeyForExpense(Expense expense) =>
      computeExpenseCompositeKey(
        tripId: expense.tripId,
        title: expense.title,
        amountInPaise: expense.amountInPaise,
        paidByMemberId: expense.paidById,
        createdAt: expense.createdAt,
      );

  /// Derives the trip-scoped composite deduplication key from a raw JSON map.
  static String computeExpenseCompositeKeyFromMap(
    String fallbackTripId,
    Map<String, dynamic> exp,
  ) {
    final resolvedTripId = (exp['tripId'] ?? exp['trip_id'] ?? fallbackTripId)
        .toString()
        .trim();
    final title = (exp['title'] ?? 'Expense').toString();
    final totalPaise =
        (exp['amountInPaise'] as num?)?.toInt() ??
        (exp['amount_in_paise'] as num?)?.toInt() ??
        (((exp['amount'] as num?)?.toDouble() ?? 0.0) * 100).round();
    final paidBy =
        (exp['paidById'] ??
                exp['paidByMemberId'] ??
                exp['paid_by_id'] ??
                exp['paid_by_member_id'] ??
                '')
            .toString();
    final createdAtRaw = (exp['createdAt'] ?? exp['created_at'] ?? '').toString();
    final parsedCreated =
        DateTime.tryParse(createdAtRaw) ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return computeExpenseCompositeKey(
      tripId: resolvedTripId,
      title: title,
      amountInPaise: totalPaise,
      paidByMemberId: paidBy,
      createdAt: parsedCreated,
    );
  }

  /// Normalizes a fingerprint for safe case-insensitive comparison.
  static String normalizeFingerprint(String fingerprint) {
    final trimmed = fingerprint.trim().toUpperCase();
    if (trimmed.startsWith(fingerprintPrefix)) return trimmed;
    return '$fingerprintPrefix$trimmed';
  }

  /// Strictly compares two canonical keys:
  /// `(logicalTimestamp ASC, createdAtMs ASC, id ASC)`.
  static int compareKeys(LedgerCanonicalKey a, LedgerCanonicalKey b) =>
      a.compareTo(b);

  /// Extracts a canonical key from an [Expense] model.
  static LedgerCanonicalKey keyForExpense(
    Expense expense, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final createdAtMs = expense.createdAt.toUtc().millisecondsSinceEpoch;
    final logicalTimestamp =
        logicalTimestampsById?[expense.id] ?? createdAtMs;
    return LedgerCanonicalKey(
      logicalTimestamp: logicalTimestamp,
      createdAtMs: createdAtMs,
      id: expense.id,
    );
  }

  /// Extracts a canonical key from an [ExpensePartialPayment] model.
  static LedgerCanonicalKey keyForPartialPayment(
    ExpensePartialPayment payment, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final createdAtMs = payment.createdAt.toUtc().millisecondsSinceEpoch;
    final logicalTimestamp =
        logicalTimestampsById?[payment.id] ?? createdAtMs;
    return LedgerCanonicalKey(
      logicalTimestamp: logicalTimestamp,
      createdAtMs: createdAtMs,
      id: payment.id,
    );
  }

  /// Canonical non-null ID helper for [SettlementTransaction].
  static String settlementId(SettlementTransaction settlement) {
    final raw = settlement.id?.trim() ?? '';
    if (raw.isNotEmpty) return raw;
    return '${settlement.fromMemberId}_${settlement.toMemberId}_${settlement.amountInPaise}';
  }

  /// Extracts a canonical key from a [SettlementTransaction] model.
  static LedgerCanonicalKey keyForSettlement(
    SettlementTransaction settlement, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final ts = _extractSettlementCreatedAtMs(settlement);
    final sId = settlementId(settlement);
    final logicalTimestamp =
        logicalTimestampsById?[sId] ?? ts;
    return LedgerCanonicalKey(
      logicalTimestamp: logicalTimestamp,
      createdAtMs: ts,
      id: sId,
    );
  }

  /// Extracts a canonical key from a raw JSON record (expense, partial payment, or settlement).
  static LedgerCanonicalKey keyForRawMap(
    Map<String, dynamic> raw, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final id = (raw['id'] ?? raw['expenseId'] ?? raw['settlementId'] ?? '').toString();
    final createdAtMs = _extractCreatedAtMsFromMap(raw);
    final explicitLogical = _extractInt(
      raw['logicalTimestamp'] ??
          raw['logicalTimestampMs'] ??
          raw['logical_timestamp'] ??
          raw['logical_timestamp_ms'],
    );
    final logicalTimestamp =
        logicalTimestampsById?[id] ?? explicitLogical ?? createdAtMs;
    return LedgerCanonicalKey(
      logicalTimestamp: logicalTimestamp,
      createdAtMs: createdAtMs,
      id: id,
    );
  }

  /// Comparator for [Expense] items.
  static int compareExpenses(
    Expense a,
    Expense b, {
    Map<String, int>? logicalTimestampsById,
  }) {
    return compareKeys(
      keyForExpense(a, logicalTimestampsById: logicalTimestampsById),
      keyForExpense(b, logicalTimestampsById: logicalTimestampsById),
    );
  }

  /// Comparator for [ExpensePartialPayment] items.
  static int comparePartialPayments(
    ExpensePartialPayment a,
    ExpensePartialPayment b, {
    Map<String, int>? logicalTimestampsById,
  }) {
    return compareKeys(
      keyForPartialPayment(a, logicalTimestampsById: logicalTimestampsById),
      keyForPartialPayment(b, logicalTimestampsById: logicalTimestampsById),
    );
  }

  /// Comparator for [SettlementTransaction] items.
  static int compareSettlements(
    SettlementTransaction a,
    SettlementTransaction b, {
    Map<String, int>? logicalTimestampsById,
  }) {
    return compareKeys(
      keyForSettlement(a, logicalTimestampsById: logicalTimestampsById),
      keyForSettlement(b, logicalTimestampsById: logicalTimestampsById),
    );
  }

  /// Returns a newly sorted list of [Expense] records (and sorts each expense's
  /// nested [Expense.partialPayments] deterministically).
  static List<Expense> sortExpenses(
    Iterable<Expense> expenses, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final list = expenses.map((expense) {
      if (expense.partialPayments.length <= 1) return expense;
      final sortedPayments = sortPartialPayments(
        expense.partialPayments,
        logicalTimestampsById: logicalTimestampsById,
      );
      return expense.copyWith(partialPayments: sortedPayments);
    }).toList();

    list.sort(
      (a, b) => compareExpenses(
        a,
        b,
        logicalTimestampsById: logicalTimestampsById,
      ),
    );
    return list;
  }

  /// Returns a newly sorted list of [ExpensePartialPayment] records.
  static List<ExpensePartialPayment> sortPartialPayments(
    Iterable<ExpensePartialPayment> payments, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final list = payments.toList()
      ..sort(
        (a, b) => comparePartialPayments(
          a,
          b,
          logicalTimestampsById: logicalTimestampsById,
        ),
      );
    return list;
  }

  /// Returns a newly sorted list of [SettlementTransaction] records.
  static List<SettlementTransaction> sortSettlements(
    Iterable<SettlementTransaction> settlements, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final list = settlements.toList()
      ..sort(
        (a, b) => compareSettlements(
          a,
          b,
          logicalTimestampsById: logicalTimestampsById,
        ),
      );
    return list;
  }

  /// Canonically sorts raw JSON expense maps (including nested `partialPayments`).
  static List<Map<String, dynamic>> sortExpenseMaps(
    Iterable<Map<String, dynamic>> rawExpenses, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final list = rawExpenses.map((raw) {
      final copy = Map<String, dynamic>.from(raw);
      final rawPayments = copy['partialPayments'] ?? copy['partial_payments'];
      if (rawPayments is List && rawPayments.length > 1) {
        final paymentMaps = rawPayments
            .whereType<Map>()
            .map((p) => Map<String, dynamic>.from(p))
            .toList()
          ..sort(
            (a, b) => compareKeys(
              keyForRawMap(a, logicalTimestampsById: logicalTimestampsById),
              keyForRawMap(b, logicalTimestampsById: logicalTimestampsById),
            ),
          );
        copy['partialPayments'] = paymentMaps;
      }
      return copy;
    }).toList();

    list.sort(
      (a, b) => compareKeys(
        keyForRawMap(a, logicalTimestampsById: logicalTimestampsById),
        keyForRawMap(b, logicalTimestampsById: logicalTimestampsById),
      ),
    );
    return list;
  }

  /// Canonically sorts raw JSON settlement maps.
  static List<Map<String, dynamic>> sortSettlementMaps(
    Iterable<Map<String, dynamic>> rawSettlements, {
    Map<String, int>? logicalTimestampsById,
  }) {
    final list = rawSettlements.map((s) => Map<String, dynamic>.from(s)).toList()
      ..sort(
        (a, b) => compareKeys(
          keyForRawMap(a, logicalTimestampsById: logicalTimestampsById),
          keyForRawMap(b, logicalTimestampsById: logicalTimestampsById),
        ),
      );
    return list;
  }

  /// Reconciles all trip ledger entities, sorts them strictly by
  /// `(logicalTimestamp ASC, createdAtMs ASC, id ASC)`, computes integer-paise
  /// net balances via [SettlementEngine] / [MoneyEngine], and calculates the
  /// deterministic `LEDGER-XXXXXX` fingerprint.
  static LedgerReconciliationSnapshot reconcile({
    required List<TripMember> members,
    required List<Expense> expenses,
    List<dynamic> settlements = const [],
    List<ExpensePartialPayment>? additionalPartialPayments,
    Map<String, int>? logicalTimestampsById,
    Map<String, Map<String, int>>? versionVectorsById,
  }) {
    final sortedExpenses = sortExpenses(
      expenses,
      logicalTimestampsById: logicalTimestampsById,
    );

    // Flatten partial payments from expenses plus any standalone partial payment
    // list passed explicitly, deduplicating by ID and sorting canonically.
    final paymentsById = <String, ExpensePartialPayment>{};
    for (final expense in sortedExpenses) {
      for (final payment in expense.partialPayments) {
        paymentsById[payment.id] = payment;
      }
    }
    if (additionalPartialPayments != null) {
      for (final payment in additionalPartialPayments) {
        paymentsById[payment.id] = payment;
      }
    }
    final sortedPayments = sortPartialPayments(
      paymentsById.values,
      logicalTimestampsById: logicalTimestampsById,
    );

    // Normalize settlements (accepts SettlementTransaction or raw JSON map) and
    // merge any explicit logical timestamps/version vectors present on maps.
    final resolvedLogicalTimestamps = <String, int>{
      ...?logicalTimestampsById,
    };
    final resolvedVersionVectors = <String, Map<String, int>>{
      if (versionVectorsById != null)
        for (final entry in versionVectorsById.entries)
          entry.key: Map<String, int>.from(entry.value),
    };

    final parsedSettlements = <SettlementTransaction>[];
    for (final raw in settlements) {
      if (raw is SettlementTransaction) {
        parsedSettlements.add(raw);
      } else if (raw is Map) {
        final map = Map<String, dynamic>.from(raw);
        final stl = _settlementFromMap(map);
        final sId = settlementId(stl);
        parsedSettlements.add(stl);
        final explicitLogical = _extractInt(
          map['logicalTimestamp'] ??
              map['logicalTimestampMs'] ??
              map['logical_timestamp'] ??
              map['logical_timestamp_ms'],
        );
        if (explicitLogical != null) {
          resolvedLogicalTimestamps.putIfAbsent(sId, () => explicitLogical);
        }
        final explicitVector = _extractVersionVectorMap(
          map['versionVector'] ?? map['version_vector'],
        );
        if (explicitVector.isNotEmpty) {
          resolvedVersionVectors.putIfAbsent(sId, () => explicitVector);
        }
      }
    }

    final sortedSettlements = sortSettlements(
      parsedSettlements,
      logicalTimestampsById: resolvedLogicalTimestamps,
    );

    // Compute canonical integer-paise net balances via SettlementEngine (built
    // directly on MoneyEngine integer arithmetic and exact residual tracking).
    final balanceResult = SettlementEngine.computeTripNetBalances(
      members: members,
      expenses: sortedExpenses,
      settlements: sortedSettlements,
    );

    final sortedMemberIds = <String>{
      for (final m in members)
        SettlementEngine.resolveCanonicalMemberId(
          members,
          const {},
          m.id,
        ),
      ...balanceResult.netBalances.keys,
    }.toList()
      ..sort();

    final canonicalBalances = <String, int>{
      for (final memberId in sortedMemberIds)
        memberId: balanceResult.netBalances[memberId] ?? 0,
    };

    // Build canonical ordered active tuple list:
    // `(id, amountInPaise, paidAmountInPaise, isDeleted, versionVector)`
    final activeTuples = <LedgerCanonicalTuple>[];

    for (final expense in sortedExpenses) {
      if (!MoneyEngine.validateSplits(expense.amountInPaise, expense.splits) &&
          expense.splits.isNotEmpty &&
          !expense.isDeleted) {
        // Record split integrity in digest even if non-standard so divergence
        // between devices is immediately captured by the fingerprint.
      }
      final key = keyForExpense(
        expense,
        logicalTimestampsById: resolvedLogicalTimestamps,
      );
      final vector = _formatExpenseVersionVector(
        expense,
        explicitVector: resolvedVersionVectors[expense.id],
      );
      final effectivePaidInPaise = expense.isPartialPaymentEnabled
          ? expense.paidAmountInPaise
          : (expense.isDeleted ? 0 : expense.amountInPaise);

      activeTuples.add(
        LedgerCanonicalTuple(
          kind: 'expense',
          id: expense.id,
          amountInPaise: expense.amountInPaise,
          paidAmountInPaise: effectivePaidInPaise,
          isDeleted: expense.isDeleted,
          versionVector: vector,
          sortKey: key,
          stateDigest: _expenseStateDigest(expense),
        ),
      );
    }

    for (final payment in sortedPayments) {
      final key = keyForPartialPayment(
        payment,
        logicalTimestampsById: resolvedLogicalTimestamps,
      );
      final vector = _formatPartialPaymentVersionVector(
        payment,
        explicitVector: resolvedVersionVectors[payment.id],
      );
      activeTuples.add(
        LedgerCanonicalTuple(
          kind: 'partial_payment',
          id: payment.id,
          amountInPaise: payment.amountInPaise,
          paidAmountInPaise: payment.amountInPaise,
          isDeleted: false,
          versionVector: vector,
          sortKey: key,
          stateDigest:
              '${payment.expenseId}:${payment.paidByMemberId}:${payment.paymentMethod}',
        ),
      );
    }

    for (final settlement in sortedSettlements) {
      final sId = settlementId(settlement);
      final isDeleted =
          settlement.status == PaymentStatus.disputed ||
          settlement.status == PaymentStatus.cancelled ||
          settlement.status == PaymentStatus.failed;
      final isEffectivelySettled =
          settlement.isSettled ||
          settlement.status == PaymentStatus.paid ||
          settlement.status == PaymentStatus.confirmed;
      final paidPaise = isEffectivelySettled ? settlement.amountInPaise : 0;
      final key = keyForSettlement(
        settlement,
        logicalTimestampsById: resolvedLogicalTimestamps,
      );
      final vector = _formatSettlementVersionVector(
        settlement,
        explicitVector: resolvedVersionVectors[sId],
      );
      activeTuples.add(
        LedgerCanonicalTuple(
          kind: 'settlement',
          id: sId,
          amountInPaise: settlement.amountInPaise,
          paidAmountInPaise: paidPaise,
          isDeleted: isDeleted,
          versionVector: vector,
          sortKey: key,
          stateDigest:
              '${settlement.fromMemberId}->${settlement.toMemberId}:${settlement.status.name}:${settlement.isSettled}',
        ),
      );
    }

    final canonicalTupleLines = activeTuples.map((t) => t.toCanonicalLine()).toList();
    final canonicalBalanceLines = [
      for (final entry in canonicalBalances.entries)
        '${entry.key}:${entry.value}',
    ];

    final digestInput = jsonEncode({
      'tuples': canonicalTupleLines,
      'balances': canonicalBalanceLines,
    });
    final hashHex = sha256
        .convert(utf8.encode(digestInput))
        .toString()
        .substring(0, 6)
        .toUpperCase();

    return LedgerReconciliationSnapshot(
      sortedExpenses: sortedExpenses,
      sortedPartialPayments: sortedPayments,
      sortedSettlements: sortedSettlements,
      netBalancesInPaise: canonicalBalances,
      activeTuples: activeTuples,
      fingerprint: '$fingerprintPrefix$hashHex',
      canonicalDigestInput: digestInput,
    );
  }

  /// Convenience helper matching [reconcile] for raw storage JSON maps.
  static LedgerReconciliationSnapshot reconcileRawMaps({
    required List<TripMember> members,
    required List<Map<String, dynamic>> rawExpenses,
    List<dynamic> rawSettlements = const [],
  }) {
    final logicalTimestamps = <String, int>{};
    final versionVectors = <String, Map<String, int>>{};
    final expenses = <Expense>[];

    for (final raw in rawExpenses) {
      final expense = Expense.fromJson(raw);
      expenses.add(expense);
      final explicitLogical = _extractInt(
        raw['logicalTimestamp'] ??
            raw['logicalTimestampMs'] ??
            raw['logical_timestamp'] ??
            raw['logical_timestamp_ms'],
      );
      if (explicitLogical != null) {
        logicalTimestamps[expense.id] = explicitLogical;
      }
      final explicitVector = _extractVersionVectorMap(
        raw['versionVector'] ?? raw['version_vector'],
      );
      if (explicitVector.isNotEmpty) {
        versionVectors[expense.id] = explicitVector;
      }
    }

    return reconcile(
      members: members,
      expenses: expenses,
      settlements: rawSettlements,
      logicalTimestampsById: logicalTimestamps,
      versionVectorsById: versionVectors,
    );
  }

  static int _extractSettlementCreatedAtMs(SettlementTransaction s) {
    final candidates = <DateTime?>[
      s.settledAt,
      s.markedPaidAt,
      s.confirmedAt,
      s.proofSubmittedAt,
      s.disputedAt,
    ];
    for (final dt in candidates) {
      if (dt != null) return dt.toUtc().millisecondsSinceEpoch;
    }
    return 0;
  }

  static int _extractCreatedAtMsFromMap(Map<String, dynamic> raw) {
    for (final key in const [
      'createdAt',
      'created_at',
      'paidAt',
      'paid_at',
      'settledAt',
      'settled_at',
      'markedPaidAt',
      'marked_paid_at',
      'confirmedAt',
      'confirmed_at',
      'updatedAt',
      'updated_at',
    ]) {
      final value = raw[key];
      if (value is int) return value;
      if (value is num) return value.toInt();
      if (value is String && value.isNotEmpty) {
        final parsed = DateTime.tryParse(value);
        if (parsed != null) return parsed.toUtc().millisecondsSinceEpoch;
        final numeric = int.tryParse(value);
        if (numeric != null) return numeric;
      }
    }
    return 0;
  }

  static int? _extractInt(dynamic raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static Map<String, int> _extractVersionVectorMap(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, int>{};
    for (final entry in raw.entries) {
      final val = _extractInt(entry.value);
      if (val != null) {
        out[entry.key.toString()] = val;
      }
    }
    return out;
  }

  static SettlementTransaction _settlementFromMap(Map<String, dynamic> map) {
    final normalized = Map<String, dynamic>.from(map);
    normalized['id'] = (normalized['id'] ?? normalized['settlementId'] ?? '').toString();
    normalized['fromMemberId'] =
        (normalized['fromMemberId'] ?? normalized['from_member_id'] ?? normalized['payerMemberId'] ?? '')
            .toString();
    normalized['toMemberId'] =
        (normalized['toMemberId'] ?? normalized['to_member_id'] ?? normalized['receiverMemberId'] ?? '')
            .toString();
    normalized['amountInPaise'] =
        _extractInt(normalized['amountInPaise'] ?? normalized['amount_in_paise']) ?? 0;
    return SettlementTransaction.fromJson(normalized);
  }

  static String _formatExplicitVector(Map<String, int> vector) {
    final keys = vector.keys.toList()..sort();
    return keys.map((k) => '$k:${vector[k]}').join(',');
  }

  static String _formatExpenseVersionVector(
    Expense expense, {
    Map<String, int>? explicitVector,
  }) {
    if (explicitVector != null && explicitVector.isNotEmpty) {
      return _formatExplicitVector(explicitVector);
    }
    final partialIds = expense.partialPayments.map((p) => p.id).toList()..sort();
    return 'u:${expense.updatedAt.toUtc().millisecondsSinceEpoch}'
        '|p:${expense.isPartialPaymentEnabled ? 1 : 0}'
        '|st:${expense.paymentStatus.name}'
        '|pp:${partialIds.join(",")}';
  }

  static String _formatPartialPaymentVersionVector(
    ExpensePartialPayment payment, {
    Map<String, int>? explicitVector,
  }) {
    if (explicitVector != null && explicitVector.isNotEmpty) {
      return _formatExplicitVector(explicitVector);
    }
    return 't:${payment.paidAt.toUtc().millisecondsSinceEpoch}|c:${payment.createdAt.toUtc().millisecondsSinceEpoch}';
  }

  static String _formatSettlementVersionVector(
    SettlementTransaction settlement, {
    Map<String, int>? explicitVector,
  }) {
    if (explicitVector != null && explicitVector.isNotEmpty) {
      return _formatExplicitVector(explicitVector);
    }
    return 'st:${settlement.status.name}|set:${settlement.isSettled ? 1 : 0}|ts:${_extractSettlementCreatedAtMs(settlement)}';
  }

  static String _expenseStateDigest(Expense expense) {
    final rawPaidMap = expense.paidByMap;
    final effectivePayers = (rawPaidMap != null && rawPaidMap.isNotEmpty)
        ? rawPaidMap
        : (!expense.isDeleted && expense.paidById.isNotEmpty
            ? {
                expense.paidById: expense.isPartialPaymentEnabled
                    ? expense.paidAmountInPaise
                    : expense.amountInPaise,
              }
            : const <String, int>{});
    final payerEntries = effectivePayers.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final splitEntries = expense.splits.toList()
      ..sort((a, b) => a.memberId.compareTo(b.memberId));
    final payersStr = payerEntries.map((e) => '${e.key}:${e.value}').join(',');
    final splitsStr =
        splitEntries.map((s) => '${s.memberId}:${s.amountInPaise}').join(',');
    return '${expense.title}|${expense.paidById}|$payersStr|$splitsStr';
  }
}
