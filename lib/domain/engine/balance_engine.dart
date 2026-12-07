import '../models/balance_summary.dart';
import '../models/expense.dart';
import '../models/trip_member.dart';
import 'settlement_engine.dart';

/// Aggregates expenses and settlements to calculate real-time member net balances,
/// total trip spending, personal owed/owed-to breakdowns, and simplified settlements.
class BalanceEngine {
  BalanceEngine._();

  static BalanceSummary calculateBalances({
    required List<TripMember> members,
    required List<Expense> expenses,
    List<dynamic> settlements = const [],
    required String currentUserId,
  }) {
    if (members.isEmpty) {
      return BalanceSummary.empty();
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

    final netComputation = SettlementEngine.computeTripNetBalances(
      members: members,
      expenses: expenses,
      settlements: settlements,
    );
    final netBalances = netComputation.netBalances;

    // Find the current member id that matches the current user's userId
    final currentMember = members.where((m) => m.userId == currentUserId).firstOrNull;
    final currentMemberId = SettlementEngine.resolveCanonicalMemberId(
      members,
      idToCanonicalMemberMap,
      currentMember?.id ?? currentUserId,
    );
    final currentUserNet = netBalances[currentMemberId] ?? 0;

    // Run both pairwise person-by-person netting (default) and graph simplification (optional)
    final pairwiseSettlements = SettlementEngine.calculatePairwiseSettlements(
      members: members,
      expenses: expenses,
      settlements: settlements,
    );
    final simplifiedSettlements = SettlementEngine.simplifyDebts(netBalances);

    // Extract user-specific debts from the default pairwise mode
    final debtsToPay = <DebtTransfer>[];
    final debtsToReceive = <DebtTransfer>[];

    for (final s in pairwiseSettlements) {
      if (s.fromMemberId == currentMemberId) {
        debtsToPay.add(DebtTransfer(
          fromMemberId: s.fromMemberId,
          toMemberId: s.toMemberId,
          amountInPaise: s.amountInPaise,
        ));
      } else if (s.toMemberId == currentMemberId) {
        debtsToReceive.add(DebtTransfer(
          fromMemberId: s.fromMemberId,
          toMemberId: s.toMemberId,
          amountInPaise: s.amountInPaise,
        ));
      }
    }

    return BalanceSummary(
      totalTripSpentInPaise: netComputation.totalTripSpentInPaise,
      totalPaidInPaise: netComputation.totalPaidInPaise,
      totalRemainingLiabilityInPaise: netComputation.totalRemainingLiabilityInPaise,
      memberNetBalances: netBalances,
      currentUserNetBalanceInPaise: currentUserNet,
      debtsToPay: debtsToPay,
      debtsToReceive: debtsToReceive,
      simplifiedSettlements: simplifiedSettlements,
      pairwiseSettlements: pairwiseSettlements,
    );
  }
}
