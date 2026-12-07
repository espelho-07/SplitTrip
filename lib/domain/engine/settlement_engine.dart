import '../models/expense.dart';
import '../models/settlement_transaction.dart';
import '../models/trip_member.dart';
import 'money_engine.dart';

/// Net financial snapshot derived strictly from actually paid amounts.
class TripNetBalanceResult {
  final int totalTripSpentInPaise;
  final int totalPaidInPaise;
  final int totalRemainingLiabilityInPaise;
  final Map<String, int> paidMap;
  final Map<String, int> shareMap;
  final Map<String, int> netBalances;

  const TripNetBalanceResult({
    required this.totalTripSpentInPaise,
    required this.totalPaidInPaise,
    required this.totalRemainingLiabilityInPaise,
    required this.paidMap,
    required this.shareMap,
    required this.netBalances,
  });
}

class _BalanceNode {
  final String memberId;
  int balance;

  _BalanceNode({required this.memberId, required this.balance});
}

/// Deterministic debt-simplification settlement engine.
/// Reduces complex O(N²) pairwise debt graphs into minimal O(N) direct payments
/// using an optimal greedy bipartite min-cash-flow algorithm.
class SettlementEngine {
  SettlementEngine._();

  /// Validates whether an incremental partial payment in integer paise may be applied to [expense].
  static void validatePartialPayment({
    required Expense expense,
    required int paymentAmountInPaise,
  }) {
    if (expense.isDeleted) {
      throw ArgumentError('Cannot record a partial payment on a deleted expense.');
    }
    if (paymentAmountInPaise <= 0) {
      throw ArgumentError('Partial payment amount must be a positive integer in paise.');
    }
    final remaining = expense.remainingAmountInPaise;
    if (remaining <= 0) {
      throw ArgumentError('This expense has already been paid in full.');
    }
    if (paymentAmountInPaise > remaining) {
      throw ArgumentError(
        'Partial payment ($paymentAmountInPaise paise) cannot exceed remaining balance ($remaining paise).',
      );
    }
  }

  /// Resolves a canonical member ID across merged aliases and user IDs.
  static String resolveCanonicalMemberId(
    List<TripMember> members,
    Map<String, String> idToCanonicalMemberMap,
    String rawId,
  ) {
    if (idToCanonicalMemberMap.containsKey(rawId)) {
      var target = idToCanonicalMemberMap[rawId]!;
      var depth = 0;
      while (idToCanonicalMemberMap.containsKey(target) &&
          idToCanonicalMemberMap[target] != target &&
          depth < 10) {
        target = idToCanonicalMemberMap[target]!;
        depth++;
      }
      return target;
    }
    final match = members.where((m) => m.id == rawId || m.userId == rawId).firstOrNull;
    if (match != null) {
      if (match.mergedIntoMemberId != null && match.mergedIntoMemberId!.isNotEmpty) {
        return match.mergedIntoMemberId!;
      }
      return match.id;
    }
    return rawId;
  }

  /// Computes net trip balances across [expenses] and [settlements] in integer paise.
  ///
  /// For partial/advance expenses (`isPartialPaymentEnabled == true`), payers are ONLY
  /// credited for the actually paid `paidAmountInPaise` (never unpaid future portions),
  /// while split shares are prorated deterministically over `paidAmountInPaise` so
  /// debt simplification remains strictly zero-sum.
  static TripNetBalanceResult computeTripNetBalances({
    required List<TripMember> members,
    required List<Expense> expenses,
    List<dynamic> settlements = const [],
  }) {
    if (members.isEmpty) {
      return const TripNetBalanceResult(
        totalTripSpentInPaise: 0,
        totalPaidInPaise: 0,
        totalRemainingLiabilityInPaise: 0,
        paidMap: {},
        shareMap: {},
        netBalances: {},
      );
    }

    final idToCanonicalMemberMap = <String, String>{};
    for (final member in members) {
      idToCanonicalMemberMap[member.id] = member.id;
      if (member.userId.isNotEmpty) {
        idToCanonicalMemberMap[member.userId] = member.id;
      }
      if (member.mergedIntoMemberId != null && member.mergedIntoMemberId!.isNotEmpty) {
        idToCanonicalMemberMap[member.id] = member.mergedIntoMemberId!;
      }
    }

    int totalSpent = 0;
    int totalPaid = 0;
    int totalRemaining = 0;
    final paidMap = <String, int>{};
    final shareMap = <String, int>{};

    for (final member in members) {
      if (member.isMerged) continue;
      paidMap[member.id] = 0;
      shareMap[member.id] = 0;
    }

    final activeExpenses = expenses.where((e) => !e.isDeleted);
    for (final expense in activeExpenses) {
      totalSpent += expense.amountInPaise;
      final effectivePaid = expense.isPartialPaymentEnabled
          ? expense.paidAmountInPaise
          : expense.amountInPaise;
      final effectiveRemaining = expense.isPartialPaymentEnabled
          ? expense.remainingAmountInPaise
          : 0;
      totalPaid += effectivePaid;
      totalRemaining += effectiveRemaining;

      if (effectivePaid > 0) {
        if (expense.isPartialPaymentEnabled && expense.partialPayments.isNotEmpty) {
          final ledgerSum = expense.partialPayments
              .fold<int>(0, (sum, p) => sum + p.amountInPaise);
          if (ledgerSum == effectivePaid) {
            for (final installment in expense.partialPayments) {
              if (installment.amountInPaise <= 0) continue;
              final targetPayerId = resolveCanonicalMemberId(
                members,
                idToCanonicalMemberMap,
                installment.paidByMemberId,
              );
              paidMap[targetPayerId] =
                  (paidMap[targetPayerId] ?? 0) + installment.amountInPaise;
            }
          } else {
            _creditStandardOrMapPayer(
              expense: expense,
              effectivePaid: effectivePaid,
              members: members,
              idToCanonicalMemberMap: idToCanonicalMemberMap,
              paidMap: paidMap,
            );
          }
        } else {
          _creditStandardOrMapPayer(
            expense: expense,
            effectivePaid: effectivePaid,
            members: members,
            idToCanonicalMemberMap: idToCanonicalMemberMap,
            paidMap: paidMap,
          );
        }

        // Debit each participant strictly up to what has actually been paid
        final effectiveSplits = (expense.isPartialPaymentEnabled &&
                effectivePaid < expense.amountInPaise)
            ? MoneyEngine.prorateSplitsForPaidAmount(
                totalAmountInPaise: expense.amountInPaise,
                paidAmountInPaise: effectivePaid,
                splits: expense.splits,
                priorityMemberId: resolveCanonicalMemberId(
                  members,
                  idToCanonicalMemberMap,
                  expense.paidById,
                ),
              )
            : expense.splits;

        for (final split in effectiveSplits) {
          final targetSplitMemberId = resolveCanonicalMemberId(
            members,
            idToCanonicalMemberMap,
            split.memberId,
          );
          shareMap[targetSplitMemberId] =
              (shareMap[targetSplitMemberId] ?? 0) + split.amountInPaise;
        }
      }
    }

    // Process direct debt clearance settlements
    for (final s in settlements) {
      String? fromId;
      String? toId;
      var amt = 0;
      var isPaid = false;

      if (s is Map<String, dynamic>) {
        fromId = s['fromMemberId'] as String?;
        toId = s['toMemberId'] as String?;
        amt = (s['amountInPaise'] as num?)?.toInt() ?? 0;
        final status = s['status'] as String?;
        final isSettled = s['isSettled'] as bool? ?? false;
        isPaid = isSettled ||
            status == 'paid' ||
            status == 'confirmed' ||
            status == 'manual_settled' ||
            status == 'completed';
      } else if (s != null) {
        try {
          fromId = (s as dynamic).fromMemberId as String?;
          toId = (s as dynamic).toMemberId as String?;
          amt = (s as dynamic).amountInPaise as int? ?? 0;
          final isSettled = (s as dynamic).isSettled as bool? ?? false;
          final status = (s as dynamic).status?.toString();
          isPaid = isSettled ||
              status == 'paid' ||
              status == 'confirmed' ||
              status == 'PaymentStatus.paid' ||
              status == 'PaymentStatus.confirmed' ||
              status == 'manual_settled' ||
              status == 'completed';
        } catch (_) {}
      }

      if (isPaid && fromId != null && toId != null && amt > 0) {
        final targetFromId =
            resolveCanonicalMemberId(members, idToCanonicalMemberMap, fromId);
        final targetToId =
            resolveCanonicalMemberId(members, idToCanonicalMemberMap, toId);
        paidMap[targetFromId] = (paidMap[targetFromId] ?? 0) + amt;
        shareMap[targetToId] = (shareMap[targetToId] ?? 0) + amt;
      }
    }

    final netBalances = <String, int>{};
    for (final member in members) {
      if (member.isMerged) continue;
      netBalances[member.id] = (paidMap[member.id] ?? 0) - (shareMap[member.id] ?? 0);
    }

    return TripNetBalanceResult(
      totalTripSpentInPaise: totalSpent,
      totalPaidInPaise: totalPaid,
      totalRemainingLiabilityInPaise: totalRemaining,
      paidMap: paidMap,
      shareMap: shareMap,
      netBalances: netBalances,
    );
  }

  static void _creditStandardOrMapPayer({
    required Expense expense,
    required int effectivePaid,
    required List<TripMember> members,
    required Map<String, String> idToCanonicalMemberMap,
    required Map<String, int> paidMap,
  }) {
    if (expense.paidByMap != null && expense.paidByMap!.isNotEmpty) {
      final mapSum = expense.paidByMap!.values.fold<int>(0, (s, v) => s + v);
      if (mapSum == effectivePaid) {
        expense.paidByMap!.forEach((payerId, paidPaise) {
          final targetPayerId =
              resolveCanonicalMemberId(members, idToCanonicalMemberMap, payerId);
          paidMap[targetPayerId] = (paidMap[targetPayerId] ?? 0) + paidPaise;
        });
        return;
      }
    }

    final targetPayerId = resolveCanonicalMemberId(
      members,
      idToCanonicalMemberMap,
      expense.paidById,
    );
    paidMap[targetPayerId] = (paidMap[targetPayerId] ?? 0) + effectivePaid;
  }

  /// Simplifies a map of net balances into minimal direct settlements.
  /// Positive balance = Creditor (should receive money).
  /// Negative balance = Debtor (needs to pay money).
  static List<SettlementTransaction> simplifyDebts(Map<String, int> netBalances) {
    final debtors = <_BalanceNode>[];
    final creditors = <_BalanceNode>[];

    netBalances.forEach((memberId, balance) {
      if (balance < 0) {
        debtors.add(_BalanceNode(memberId: memberId, balance: balance));
      } else if (balance > 0) {
        creditors.add(_BalanceNode(memberId: memberId, balance: balance));
      }
    });

    final settlements = <SettlementTransaction>[];

    while (debtors.isNotEmpty && creditors.isNotEmpty) {
      // Sort debtors ascending (most negative first)
      debtors.sort((a, b) => a.balance.compareTo(b.balance));
      // Sort creditors descending (most positive first)
      creditors.sort((a, b) => b.balance.compareTo(a.balance));

      final maxDebtor = debtors.first;
      final maxCreditor = creditors.first;

      final debitAmount = -maxDebtor.balance;
      final creditAmount = maxCreditor.balance;

      final transferAmount = debitAmount < creditAmount ? debitAmount : creditAmount;

      if (transferAmount > 0) {
        settlements.add(SettlementTransaction(
          fromMemberId: maxDebtor.memberId,
          toMemberId: maxCreditor.memberId,
          amountInPaise: transferAmount,
        ));
      }

      maxDebtor.balance += transferAmount;
      maxCreditor.balance -= transferAmount;

      if (maxDebtor.balance == 0) {
        debtors.removeAt(0);
      }
      if (maxCreditor.balance == 0) {
        creditors.removeAt(0);
      }
    }

    return settlements;
  }

  /// Calculates direct person-by-person (pairwise netted) settlements in integer
  /// paise across all active [expenses] and settled/confirmed [settlements].
  ///
  /// Unlike [simplifyDebts], this never introduces third-party transfers
  /// between members who did not share a direct expense or settlement.
  static List<SettlementTransaction> calculatePairwiseSettlements({
    required List<TripMember> members,
    required List<Expense> expenses,
    List<dynamic> settlements = const [],
  }) {
    if (members.isEmpty) return const [];

    final idToCanonicalMemberMap = <String, String>{};
    for (final member in members) {
      idToCanonicalMemberMap[member.id] = member.id;
      if (member.userId.isNotEmpty) {
        idToCanonicalMemberMap[member.userId] = member.id;
      }
      if (member.mergedIntoMemberId != null &&
          member.mergedIntoMemberId!.isNotEmpty) {
        idToCanonicalMemberMap[member.id] = member.mergedIntoMemberId!;
      }
    }

    // Keyed by "a\u0000b" where a < b; value > 0 means b owes a, value < 0 means a owes b.
    final pairNet = <String, int>{};

    void addPairObligation({
      required String debtorId,
      required String creditorId,
      required int amountInPaise,
    }) {
      if (amountInPaise <= 0 || debtorId == creditorId) return;
      if (creditorId.compareTo(debtorId) < 0) {
        final key = '$creditorId\u0000$debtorId';
        pairNet[key] = (pairNet[key] ?? 0) + amountInPaise;
      } else {
        final key = '$debtorId\u0000$creditorId';
        pairNet[key] = (pairNet[key] ?? 0) - amountInPaise;
      }
    }

    final activeExpenses = expenses.where((e) => !e.isDeleted);
    for (final expense in activeExpenses) {
      final effectivePaid = expense.isPartialPaymentEnabled
          ? expense.paidAmountInPaise
          : expense.amountInPaise;
      if (effectivePaid <= 0) continue;

      final expensePaidMap = <String, int>{};
      if (expense.isPartialPaymentEnabled &&
          expense.partialPayments.isNotEmpty) {
        final ledgerSum = expense.partialPayments
            .fold<int>(0, (sum, p) => sum + p.amountInPaise);
        if (ledgerSum == effectivePaid) {
          for (final installment in expense.partialPayments) {
            if (installment.amountInPaise <= 0) continue;
            final targetPayerId = resolveCanonicalMemberId(
              members,
              idToCanonicalMemberMap,
              installment.paidByMemberId,
            );
            expensePaidMap[targetPayerId] =
                (expensePaidMap[targetPayerId] ?? 0) +
                    installment.amountInPaise;
          }
        } else {
          _creditStandardOrMapPayer(
            expense: expense,
            effectivePaid: effectivePaid,
            members: members,
            idToCanonicalMemberMap: idToCanonicalMemberMap,
            paidMap: expensePaidMap,
          );
        }
      } else {
        _creditStandardOrMapPayer(
          expense: expense,
          effectivePaid: effectivePaid,
          members: members,
          idToCanonicalMemberMap: idToCanonicalMemberMap,
          paidMap: expensePaidMap,
        );
      }

      final effectiveSplits = (expense.isPartialPaymentEnabled &&
              effectivePaid < expense.amountInPaise)
          ? MoneyEngine.prorateSplitsForPaidAmount(
              totalAmountInPaise: expense.amountInPaise,
              paidAmountInPaise: effectivePaid,
              splits: expense.splits,
              priorityMemberId: resolveCanonicalMemberId(
                members,
                idToCanonicalMemberMap,
                expense.paidById,
              ),
            )
          : expense.splits;

      if (expensePaidMap.length == 1) {
        final payerId = expensePaidMap.keys.first;
        for (final split in effectiveSplits) {
          if (split.amountInPaise <= 0) continue;
          final targetMemberId = resolveCanonicalMemberId(
            members,
            idToCanonicalMemberMap,
            split.memberId,
          );
          addPairObligation(
            debtorId: targetMemberId,
            creditorId: payerId,
            amountInPaise: split.amountInPaise,
          );
        }
      } else {
        final expenseNet = Map<String, int>.from(expensePaidMap);
        for (final split in effectiveSplits) {
          if (split.amountInPaise <= 0) continue;
          final targetMemberId = resolveCanonicalMemberId(
            members,
            idToCanonicalMemberMap,
            split.memberId,
          );
          expenseNet[targetMemberId] =
              (expenseNet[targetMemberId] ?? 0) - split.amountInPaise;
        }
        final expenseEdges = simplifyDebts(expenseNet);
        for (final edge in expenseEdges) {
          addPairObligation(
            debtorId: edge.fromMemberId,
            creditorId: edge.toMemberId,
            amountInPaise: edge.amountInPaise,
          );
        }
      }
    }

    // Apply confirmed/paid settlements directly between the two members
    for (final s in settlements) {
      String? fromId;
      String? toId;
      var amt = 0;
      var isPaid = false;

      if (s is Map<String, dynamic>) {
        fromId = s['fromMemberId'] as String?;
        toId = s['toMemberId'] as String?;
        amt = (s['amountInPaise'] as num?)?.toInt() ?? 0;
        final status = s['status'] as String?;
        final isSettled = s['isSettled'] as bool? ?? false;
        isPaid = isSettled ||
            status == 'paid' ||
            status == 'confirmed' ||
            status == 'manual_settled' ||
            status == 'completed';
      } else if (s != null) {
        try {
          fromId = (s as dynamic).fromMemberId as String?;
          toId = (s as dynamic).toMemberId as String?;
          amt = (s as dynamic).amountInPaise as int? ?? 0;
          final isSettled = (s as dynamic).isSettled as bool? ?? false;
          final status = (s as dynamic).status?.toString();
          isPaid = isSettled ||
              status == 'paid' ||
              status == 'confirmed' ||
              status == 'PaymentStatus.paid' ||
              status == 'PaymentStatus.confirmed' ||
              status == 'manual_settled' ||
              status == 'completed';
        } catch (_) {}
      }

      if (isPaid && fromId != null && toId != null && amt > 0) {
        final targetFromId =
            resolveCanonicalMemberId(members, idToCanonicalMemberMap, fromId);
        final targetToId =
            resolveCanonicalMemberId(members, idToCanonicalMemberMap, toId);
        // fromId paid toId => reduces fromId's debt to toId (same as crediting fromId)
        addPairObligation(
          debtorId: targetToId,
          creditorId: targetFromId,
          amountInPaise: amt,
        );
      }
    }

    final result = <SettlementTransaction>[];
    pairNet.forEach((key, net) {
      if (net == 0) return;
      final parts = key.split('\u0000');
      final memberA = parts[0];
      final memberB = parts[1];
      if (net > 0) {
        result.add(SettlementTransaction(
          fromMemberId: memberB,
          toMemberId: memberA,
          amountInPaise: net,
        ));
      } else {
        result.add(SettlementTransaction(
          fromMemberId: memberA,
          toMemberId: memberB,
          amountInPaise: -net,
        ));
      }
    });

    result.sort((a, b) {
      final cmp = b.amountInPaise.compareTo(a.amountInPaise);
      if (cmp != 0) return cmp;
      final fromCmp = a.fromMemberId.compareTo(b.fromMemberId);
      if (fromCmp != 0) return fromCmp;
      return a.toMemberId.compareTo(b.toMemberId);
    });

    return result;
  }
}
