import '../models/expense_split.dart';

/// Pure deterministic financial calculation engine.
/// Operates strictly in integer smallest currency units (paise/cents).
/// Zero floating-point arithmetic errors and zero-sum remainder allocation.
class MoneyEngine {
  MoneyEngine._();

  /// Calculates equal splits across participants.
  /// If total amount is not cleanly divisible (e.g. ₹100.00 / 3 = 3333 paise each + 1 paise remainder),
  /// remainder paise is distributed deterministically 1-by-1 to avoid penny leaks.
  static List<ExpenseSplit> calculateEqualSplits({
    required int totalPaise,
    required List<String> participantMemberIds,
    String? priorityMemberId,
  }) {
    if (participantMemberIds.isEmpty || totalPaise <= 0) {
      return [];
    }

    final count = participantMemberIds.length;
    final baseAmount = totalPaise ~/ count;
    int remainder = totalPaise % count;

    // Order participants such that priority member (e.g. payer) receives the extra remainder paise first
    final orderedIds = List<String>.from(participantMemberIds);
    if (priorityMemberId != null && orderedIds.contains(priorityMemberId)) {
      orderedIds.remove(priorityMemberId);
      orderedIds.insert(0, priorityMemberId);
    }

    final splits = <ExpenseSplit>[];
    for (int i = 0; i < orderedIds.length; i++) {
      final allocatedAmount = baseAmount + (remainder > 0 ? 1 : 0);
      if (remainder > 0) remainder--;

      splits.add(ExpenseSplit(
        memberId: orderedIds[i],
        amountInPaise: allocatedAmount,
        percentage: (100.0 / count),
        shares: 1,
      ));
    }

    return splits;
  }

  /// Calculates exact percentage splits.
  /// Reconciles rounding remainders to ensure exact sum matches totalPaise.
  static List<ExpenseSplit> calculatePercentageSplits({
    required int totalPaise,
    required Map<String, double> percentages,
  }) {
    if (percentages.isEmpty || totalPaise <= 0) {
      return [];
    }

    final totalPct = percentages.values.fold<double>(0.0, (a, b) => a + b);
    if (percentages.values.any((p) => p < 0) || (totalPct - 100.0).abs() > 0.005) {
      throw ArgumentError(
        'Percentages must be non-negative and sum to 100.0 (got $totalPct)',
      );
    }

    int accumulatedPaise = 0;
    final splits = <ExpenseSplit>[];
    final entries = percentages.entries.toList();

    for (int i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final memberId = entry.key;
      final percent = entry.value;

      int allocated;
      if (i == entries.length - 1) {
        // Last member gets the exact difference to guarantee sum equality
        allocated = totalPaise - accumulatedPaise;
      } else {
        allocated = ((totalPaise * percent) / 100.0).round();
        accumulatedPaise += allocated;
      }

      splits.add(ExpenseSplit(
        memberId: memberId,
        amountInPaise: allocated,
        percentage: percent,
      ));
    }

    return splits;
  }

  /// Calculates share-based splits (e.g. Member A = 2 shares, Member B = 1 share).
  static List<ExpenseSplit> calculateSharesSplits({
    required int totalPaise,
    required Map<String, int> shares,
  }) {
    if (shares.isEmpty || totalPaise <= 0) {
      return [];
    }

    final totalShares = shares.values.fold(0, (sum, val) => sum + val);
    if (totalShares <= 0) return [];

    int accumulatedPaise = 0;
    final splits = <ExpenseSplit>[];
    final entries = shares.entries.toList();

    for (int i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final memberId = entry.key;
      final shareCount = entry.value;

      int allocated;
      if (i == entries.length - 1) {
        // Last member reconciles rounding discrepancy
        allocated = totalPaise - accumulatedPaise;
      } else {
        allocated = ((totalPaise * shareCount) / totalShares).round();
        accumulatedPaise += allocated;
      }

      splits.add(ExpenseSplit(
        memberId: memberId,
        amountInPaise: allocated,
        shares: shareCount,
        percentage: (shareCount / totalShares) * 100.0,
      ));
    }

    return splits;
  }

  /// Verifies if a list of splits sum up strictly to the expected total.
  static bool validateSplits(int totalPaise, List<ExpenseSplit> splits) {
    if (splits.isEmpty) return false;
    final sum = splits.fold(0, (prev, s) => prev + s.amountInPaise);
    return sum == totalPaise;
  }

  /// Proportionally allocates [paidAmountInPaise] across [splits] using pure
  /// 64-bit integer largest-remainder (Hamilton) math with zero floating-point
  /// arithmetic and exact sum conservation (`sum == paidAmountInPaise`).
  static List<ExpenseSplit> prorateSplitsForPaidAmount({
    required int totalAmountInPaise,
    required int paidAmountInPaise,
    required List<ExpenseSplit> splits,
    String? priorityMemberId,
  }) {
    if (splits.isEmpty) return const [];
    if (paidAmountInPaise <= 0 || totalAmountInPaise <= 0) {
      return splits
          .map((s) => ExpenseSplit(
                memberId: s.memberId,
                amountInPaise: 0,
                percentage: s.percentage,
                shares: s.shares,
              ))
          .toList();
    }
    if (paidAmountInPaise >= totalAmountInPaise) {
      return splits;
    }

    final splitSum = splits.fold<int>(0, (prev, s) => prev + s.amountInPaise);
    final denominator = splitSum > 0 ? splitSum : totalAmountInPaise;

    final baseShares = <int>[];
    final remainders = <int>[];
    var allocatedTotal = 0;

    for (final split in splits) {
      final numerator = split.amountInPaise * paidAmountInPaise;
      final base = numerator ~/ denominator;
      final rem = numerator % denominator;
      baseShares.add(base);
      remainders.add(rem);
      allocatedTotal += base;
    }

    final deficit = paidAmountInPaise - allocatedTotal;
    if (deficit > 0) {
      final indices = List<int>.generate(splits.length, (i) => i);
      indices.sort((a, b) {
        final remCmp = remainders[b].compareTo(remainders[a]);
        if (remCmp != 0) return remCmp;
        if (priorityMemberId != null) {
          final aIsPriority = splits[a].memberId == priorityMemberId;
          final bIsPriority = splits[b].memberId == priorityMemberId;
          if (aIsPriority != bIsPriority) return aIsPriority ? -1 : 1;
        }
        return a.compareTo(b);
      });
      for (var k = 0; k < deficit && k < indices.length; k++) {
        baseShares[indices[k]] += 1;
      }
    }

    return List<ExpenseSplit>.generate(
      splits.length,
      (i) => ExpenseSplit(
        memberId: splits[i].memberId,
        amountInPaise: baseShares[i],
        percentage: splits[i].percentage,
        shares: splits[i].shares,
      ),
    );
  }
}
