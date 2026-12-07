import 'package:flutter/material.dart';

import '../../../../core/payment/payment_models.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/date_formatter.dart';
import '../../../../domain/models/expense.dart';
import '../../../../domain/models/expense_partial_payment.dart';
import '../../../../domain/models/settlement_transaction.dart';
import '../../../../domain/models/trip.dart';
import '../../../../domain/models/trip_member.dart';
import 'trip_payments_tab.dart';

/// Chronological archive of confirmed settlements and partial/advance payments.
class TripHistoryTab extends StatelessWidget {
  final Trip trip;
  final List<SettlementTransaction> settlements;
  final List<Expense> expenses;
  final void Function(String fromMemberId, String toMemberId)? onViewDetailedHisab;
  final void Function(Expense expense)? onTapExpense;

  const TripHistoryTab({
    super.key,
    required this.trip,
    required this.settlements,
    required this.expenses,
    this.onViewDetailedHisab,
    this.onTapExpense,
  });

  TripMember? _findMember(String memberId) {
    return trip.members.where((m) => m.id == memberId).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final entries = <_HistoryEntry>[];

    for (final s in settlements) {
      final isDone =
          s.isSettled ||
          s.status == PaymentStatus.confirmed ||
          s.status == PaymentStatus.paid ||
          s.status == PaymentStatus.disputed;
      if (!isDone) continue;
      final ts = s.disputedAt ?? s.confirmedAt ?? s.settledAt ?? s.markedPaidAt ?? trip.updatedAt;
      entries.add(_HistoryEntry.settlement(settlement: s, timestamp: ts));
    }

    for (final exp in expenses) {
      if (exp.isDeleted) continue;
      for (final pp in exp.partialPayments) {
        entries.add(
          _HistoryEntry.partialPayment(
            expense: exp,
            partialPayment: pp,
            timestamp: pp.paidAt,
          ),
        );
      }
    }

    entries.sort((a, b) {
      final cmp = b.timestamp.compareTo(a.timestamp);
      if (cmp != 0) return cmp;
      final aId = a.settlement?.id ?? a.partialPayment?.id ?? '';
      final bId = b.settlement?.id ?? b.partialPayment?.id ?? '';
      return bId.compareTo(aId);
    });

    if (entries.isEmpty) {
      return Container(
        key: const ValueKey('history_empty_card'),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: const Column(
          children: [
            Icon(Icons.history_rounded, color: Color(0xFF64748B), size: 32),
            SizedBox(height: 10),
            Text(
              'No completed payments yet',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Confirmed settlements and advance payments will appear here with proof & Hisab.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: entries.map((entry) {
        if (entry.settlement != null) {
          return _buildSettlementHistoryCard(context, entry.settlement!, entry.timestamp);
        }
        return _buildPartialPaymentCard(
          context,
          entry.expense!,
          entry.partialPayment!,
        );
      }).toList(),
    );
  }

  Widget _buildSettlementHistoryCard(
    BuildContext context,
    SettlementTransaction s,
    DateTime timestamp,
  ) {
    final payerName =
        s.payerName ?? _findMember(s.fromMemberId)?.displayName ?? 'Member';
    final receiverName =
        s.recipientName ?? _findMember(s.toMemberId)?.displayName ?? 'Member';
    final formatted = CurrencyFormatter.formatPaise(
      s.amountInPaise,
      currencyCode: trip.currencyCode,
    );
    final hasProof = s.proofImageUrl != null && s.proofImageUrl!.isNotEmpty;
    final isDisputed = s.status == PaymentStatus.disputed;
    final statusPillColor =
        isDisputed ? const Color(0xFFDC2626) : const Color(0xFF16A34A);
    final statusPillLabel = isDisputed ? 'Not Received' : 'Received ✓';

    return Container(
      key: ValueKey('history_settlement_${s.id ?? '${s.fromMemberId}_${s.toMemberId}'}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: statusPillColor.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isDisputed ? Icons.close_rounded : Icons.check_rounded,
                  color: statusPillColor,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isDisputed
                          ? '$payerName → $receiverName $formatted'
                          : '$payerName paid $receiverName $formatted',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: statusPillColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            statusPillLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: statusPillColor,
                            ),
                          ),
                        ),
                        Text(
                          DateFormatter.formatShortDate(timestamp),
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (hasProof || onViewDetailedHisab != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (hasProof)
                  OutlinedButton.icon(
                    key: ValueKey('history_view_proof_${s.id ?? s.fromMemberId}'),
                    onPressed: () => showPaymentProofViewer(
                      context,
                      proofImageUrl: s.proofImageUrl!,
                      title: '$payerName paid $receiverName $formatted',
                      subtitle: s.transactionRef,
                    ),
                    icon: const Icon(Icons.image_outlined, size: 16),
                    label: const Text('View Proof'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0D9488),
                      side: const BorderSide(color: Color(0xFF99F6E4)),
                      shape: const StadiumBorder(),
                    ),
                  ),
                if (onViewDetailedHisab != null)
                  OutlinedButton.icon(
                    key: ValueKey('history_hisab_${s.id ?? s.fromMemberId}'),
                    onPressed: () =>
                        onViewDetailedHisab!(s.fromMemberId, s.toMemberId),
                    icon: const Icon(Icons.receipt_long_outlined, size: 16),
                    label: const Text('Detailed Hisab'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0F172A),
                      side: const BorderSide(color: Color(0xFFE2E8F0)),
                      shape: const StadiumBorder(),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPartialPaymentCard(
    BuildContext context,
    Expense expense,
    ExpensePartialPayment pp,
  ) {
    final payerName =
        _findMember(pp.paidByMemberId)?.displayName ?? 'Member';
    final formatted = CurrencyFormatter.formatPaise(
      pp.amountInPaise,
      currencyCode: trip.currencyCode,
    );

    return InkWell(
      key: ValueKey('history_partial_${pp.id}'),
      onTap: onTapExpense != null ? () => onTapExpense!(expense) : null,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.payments_outlined,
                color: Color(0xFF0D9488),
                size: 18,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$formatted advance paid on ${expense.title}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'By $payerName • ${DateFormatter.formatShortDate(pp.paidAt)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryEntry {
  final SettlementTransaction? settlement;
  final Expense? expense;
  final ExpensePartialPayment? partialPayment;
  final DateTime timestamp;

  const _HistoryEntry.settlement({
    required SettlementTransaction this.settlement,
    required this.timestamp,
  })  : expense = null,
        partialPayment = null;

  const _HistoryEntry.partialPayment({
    required Expense this.expense,
    required ExpensePartialPayment this.partialPayment,
    required this.timestamp,
  }) : settlement = null;
}
