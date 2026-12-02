import '../models/expense.dart';
import '../models/expense_partial_payment.dart';
import 'money_engine.dart';

/// Single recorded partial/advance payment line item shown in Detailed Hisab.
class HisabPartialPaymentLine {
  final String expenseId;
  final String expenseTitle;
  final String paidByMemberId;
  final int amountInPaise;
  final String note;
  final DateTime paidAt;

  const HisabPartialPaymentLine({
    required this.expenseId,
    required this.expenseTitle,
    required this.paidByMemberId,
    required this.amountInPaise,
    required this.note,
    required this.paidAt,
  });
}

/// Exact integer-paise reconciliation summary between two trip members
/// for the Detailed Hisab sheet.
class HisabReconciliationResult {
  final int totalAPaidForBInPaise;
  final int totalBPaidForAInPaise;
  final int totalPartialExpenseBillInPaise;
  final int totalPartialPaidInPaise;
  final int totalPartialRemainingInPaise;
  final int totalDirectSettledInPaise;
  final List<HisabPartialPaymentLine> partialPaymentLines;

  const HisabReconciliationResult({
    required this.totalAPaidForBInPaise,
    required this.totalBPaidForAInPaise,
    required this.totalPartialExpenseBillInPaise,
    required this.totalPartialPaidInPaise,
    required this.totalPartialRemainingInPaise,
    required this.totalDirectSettledInPaise,
    required this.partialPaymentLines,
  });

  bool get hasPartialPayments =>
      totalPartialPaidInPaise > 0 || partialPaymentLines.isNotEmpty;
}

/// Computes exact integer-paise Detailed Hisab & Summary Reconciliation totals
/// using [MoneyEngine] proration so full, advance, and multi-installment
/// payments reconcile to the exact paisa.
HisabReconciliationResult computeHisabReconciliation({
  required String fromMemberId,
  required String toMemberId,
  required List<Expense> expenses,
  List<Map<String, dynamic>> settledDirectTransfers = const [],
}) {
  int totalAPaidForB = 0;
  int totalBPaidForA = 0;
  int totalPartialBill = 0;
  int totalPartialPaid = 0;
  int totalPartialRemaining = 0;
  final partialLines = <HisabPartialPaymentLine>[];

  for (final exp in expenses) {
    if (exp.isDeleted) continue;

    final effectivePaid = exp.isPartialPaymentEnabled
        ? exp.paidAmountInPaise.clamp(0, exp.amountInPaise)
        : exp.amountInPaise;
    final effectiveRemaining = exp.isPartialPaymentEnabled
        ? (exp.amountInPaise - effectivePaid).clamp(0, exp.amountInPaise)
        : 0;

    final effectiveSplits = (exp.isPartialPaymentEnabled &&
            effectivePaid < exp.amountInPaise)
        ? MoneyEngine.prorateSplitsForPaidAmount(
            totalAmountInPaise: exp.amountInPaise,
            paidAmountInPaise: effectivePaid,
            splits: exp.splits,
            priorityMemberId: exp.paidById,
          )
        : exp.splits;

    final aSplit =
        effectiveSplits.where((s) => s.memberId == fromMemberId).firstOrNull;
    final bSplit =
        effectiveSplits.where((s) => s.memberId == toMemberId).firstOrNull;

    final involvesPair = (exp.paidById == fromMemberId && bSplit != null) ||
        (exp.paidById == toMemberId && aSplit != null) ||
        (aSplit != null && bSplit != null);

    if (exp.paidById == fromMemberId && bSplit != null) {
      totalAPaidForB += bSplit.amountInPaise;
    } else if (exp.paidById == toMemberId && aSplit != null) {
      totalBPaidForA += aSplit.amountInPaise;
    }

    if (involvesPair && exp.isPartialPaymentEnabled) {
      totalPartialBill += exp.amountInPaise;
      totalPartialPaid += effectivePaid;
      totalPartialRemaining += effectiveRemaining;

      if (exp.partialPayments.isNotEmpty) {
        for (final ExpensePartialPayment p in exp.partialPayments) {
          if (p.amountInPaise <= 0) continue;
          partialLines.add(
            HisabPartialPaymentLine(
              expenseId: exp.id,
              expenseTitle: exp.title,
              paidByMemberId: p.paidByMemberId,
              amountInPaise: p.amountInPaise,
              note: (p.note != null && p.note!.trim().isNotEmpty)
                  ? p.note!.trim()
                  : 'Advance / Partial',
              paidAt: p.paidAt,
            ),
          );
        }
      } else if (effectivePaid > 0) {
        partialLines.add(
          HisabPartialPaymentLine(
            expenseId: exp.id,
            expenseTitle: exp.title,
            paidByMemberId: exp.paidById,
            amountInPaise: effectivePaid,
            note: 'Advance Paid',
            paidAt: exp.createdAt,
          ),
        );
      }
    }
  }

  int directSettled = 0;
  for (final cs in settledDirectTransfers) {
    final amt = (cs['amountInPaise'] as num?)?.toInt() ??
        (((cs['amount'] as num?)?.toDouble() ?? 0.0) * 100).round();
    if (amt <= 0) continue;
    if (cs['fromMemberId'] == fromMemberId && cs['toMemberId'] == toMemberId) {
      directSettled += amt;
    } else if (cs['fromMemberId'] == toMemberId &&
        cs['toMemberId'] == fromMemberId) {
      directSettled -= amt;
    }
  }

  return HisabReconciliationResult(
    totalAPaidForBInPaise: totalAPaidForB,
    totalBPaidForAInPaise: totalBPaidForA,
    totalPartialExpenseBillInPaise: totalPartialBill,
    totalPartialPaidInPaise: totalPartialPaid,
    totalPartialRemainingInPaise: totalPartialRemaining,
    totalDirectSettledInPaise: directSettled,
    partialPaymentLines: partialLines,
  );
}
