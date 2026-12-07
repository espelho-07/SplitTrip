import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/date_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/member_avatar.dart';
import '../../../../core/widgets/tactile_pressable.dart';
import '../../../../domain/models/expense.dart';
import '../../../../domain/models/expense_partial_payment.dart';
import '../../../../domain/models/trip.dart';
import '../../../../domain/models/trip_member.dart';
import '../../../viewmodels/trip_detail_viewmodel.dart';
import 'expense_detail_sheet.dart';
import 'partial_payment_dialog.dart';

/// Compact tappable pill button shown on partial-payment expenses to open
/// [PartialPaymentLedgerSheet] directly.
class PartialLedgerPill extends StatelessWidget {
  final Expense expense;
  final String currencyCode;
  final VoidCallback onTap;

  const PartialLedgerPill({
    super.key,
    required this.expense,
    required this.currencyCode,
    required this.onTap,
  });

  static bool shouldShow(Expense expense) {
    return expense.isPartialPaymentEnabled ||
        expense.paidAmountInPaise < expense.amountInPaise;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final remaining = expense.remainingAmountInPaise;
    final isSettled = remaining <= 0;
    final Color accent = isSettled
        ? (isDark ? AppColors.positiveGreenDark : const Color(0xFF16A34A))
        : const Color(0xFF0D9488);
    final label = isSettled
        ? 'Partial Ledger • Paid ✓'
        : 'Partial Ledger • ${CurrencyFormatter.formatPaise(remaining, currencyCode: currencyCode)} left ▸';

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('partial_ledger_pill_${expense.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDark ? 0.18 : 0.1),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: accent.withValues(alpha: 0.28),
              width: 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ),
      ),
    );
  }
}

/// Dedicated interactive bottom sheet for viewing partial/advance payment
/// progress, chronological installment history, and recording remaining payments.
class PartialPaymentLedgerSheet extends StatefulWidget {
  final Expense expense;
  final Trip trip;
  final String currentUserId;
  final PartialPaymentRecorder? onRecordPartialPayment;

  const PartialPaymentLedgerSheet({
    super.key,
    required this.expense,
    required this.trip,
    required this.currentUserId,
    this.onRecordPartialPayment,
  });

  static Future<Expense?> show(
    BuildContext context, {
    required Expense expense,
    required Trip trip,
    required String currentUserId,
    PartialPaymentRecorder? onRecordPartialPayment,
  }) {
    TripDetailViewModel? tripDetailVm;
    if (onRecordPartialPayment == null) {
      try {
        tripDetailVm = Provider.of<TripDetailViewModel>(context, listen: false);
      } catch (_) {
        tripDetailVm = null;
      }
    }

    final PartialPaymentRecorder? effectiveRecorder = onRecordPartialPayment ??
        (tripDetailVm != null
            ? ({
                required String paidByMemberId,
                required int amountInPaise,
                String? note,
                String paymentMethod = 'direct',
              }) {
                return tripDetailVm!.recordPartialPayment(
                  expenseId: expense.id,
                  paidByMemberId: paidByMemberId,
                  amountInPaise: amountInPaise,
                  note: note,
                  paymentMethod: paymentMethod,
                  currentUserId: currentUserId,
                );
              }
            : null);

    return showModalBottomSheet<Expense?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PartialPaymentLedgerSheet(
        expense: expense,
        trip: trip,
        currentUserId: currentUserId,
        onRecordPartialPayment: effectiveRecorder,
      ),
    );
  }

  @override
  State<PartialPaymentLedgerSheet> createState() =>
      _PartialPaymentLedgerSheetState();
}

class _PartialPaymentLedgerSheetState extends State<PartialPaymentLedgerSheet> {
  late Expense _expense;
  bool _isRecording = false;
  bool _didUpdate = false;

  @override
  void initState() {
    super.initState();
    _expense = widget.expense;
  }

  String _memberName(String memberId) {
    final member = widget.trip.members
        .cast<TripMember?>()
        .firstWhere((m) => m?.id == memberId, orElse: () => null);
    if (member == null) return 'Member';
    return member.userId == widget.currentUserId
        ? '${member.displayName} (You)'
        : member.displayName;
  }

  TripMember? _memberById(String memberId) {
    return widget.trip.members
        .cast<TripMember?>()
        .firstWhere((m) => m?.id == memberId, orElse: () => null);
  }

  String _formatMethodLabel(String method) {
    switch (method.toLowerCase()) {
      case 'upi':
        return 'UPI';
      case 'cash':
        return 'Cash';
      case 'card':
        return 'Card';
      case 'bank':
        return 'Bank';
      default:
        return 'Direct';
    }
  }

  Future<void> _handleRecordRemaining() async {
    if (_isRecording || _expense.remainingAmountInPaise <= 0) return;

    final recorder = widget.onRecordPartialPayment;
    if (recorder == null) return;

    final input = await RecordPartialPaymentDialog.show(
      context,
      expense: _expense,
      trip: widget.trip,
      currentUserId: widget.currentUserId,
    );
    if (input == null || !mounted) return;

    setState(() => _isRecording = true);
    try {
      final updated = await recorder(
        paidByMemberId: input.paidByMemberId,
        amountInPaise: input.amountInPaise,
        note: input.note,
        paymentMethod: input.paymentMethod,
      );
      if (!mounted) return;
      if (updated != null) {
        HapticHelper.success();
        setState(() {
          _expense = updated;
          _didUpdate = true;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isRecording = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg =
        isDark ? AppColors.darkSurfaceElevated : const Color(0xFFF8FAFC);
    final cardBg = isDark ? AppColors.darkSurfaceCard : Colors.white;
    final borderColor =
        isDark ? AppColors.darkBorderSubtle : const Color(0xFFE2E8F0);
    final inkPrimary = isDark ? AppColors.darkTextPrimary : const Color(0xFF0F172A);
    final inkSecondary =
        isDark ? AppColors.darkTextSecondary : const Color(0xFF475569);
    final inkMuted = isDark ? AppColors.darkTextMuted : const Color(0xFF64748B);

    final paidPaise = _expense.paidAmountInPaise;
    final totalPaise = _expense.amountInPaise;
    final remainingPaise = _expense.remainingAmountInPaise;
    final isSettled = remainingPaise <= 0;
    final double progress =
        totalPaise > 0 ? (paidPaise / totalPaise).clamp(0.0, 1.0) : 0.0;

    final paidStr = CurrencyFormatter.formatPaise(
      paidPaise,
      currencyCode: widget.trip.currencyCode,
    );
    final totalStr = CurrencyFormatter.formatPaise(
      totalPaise,
      currencyCode: widget.trip.currencyCode,
    );
    final remainingStr = CurrencyFormatter.formatPaise(
      remainingPaise,
      currencyCode: widget.trip.currencyCode,
    );

    const Color oceanTeal = Color(0xFF0D9488);
    final Color statusColor = isSettled
        ? (isDark ? AppColors.positiveGreenDark : const Color(0xFF16A34A))
        : oceanTeal;

    final installments = [..._expense.partialPayments]
      ..sort((a, b) => a.paidAt.compareTo(b.paidAt));

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_didUpdate ? _expense : null);
        }
      },
      child: Container(
        key: const ValueKey('partial_ledger_sheet'),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: inkMuted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        isSettled
                            ? Icons.check_circle_rounded
                            : Icons.payments_outlined,
                        color: statusColor,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Partial Payment Ledger',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: inkPrimary,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _expense.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () =>
                          Navigator.of(context).pop(_didUpdate ? _expense : null),
                      icon: Icon(Icons.close_rounded, color: inkMuted),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Visual progress header
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: borderColor, width: 1),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    isSettled
                                        ? '$paidStr paid of $totalStr • Settled ✓'
                                        : '$paidStr paid of $totalStr • $remainingStr remaining',
                                    key: const ValueKey(
                                        'partial_ledger_progress_text'),
                                    style: AppTypography.moneySmall(
                                      isDark: isDark,
                                      overrideColor: inkPrimary,
                                    ).copyWith(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    isSettled ? 'Paid ✓' : '$remainingStr left',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: statusColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TweenAnimationBuilder<double>(
                              tween: Tween<double>(begin: 0.0, end: progress),
                              duration: const Duration(milliseconds: 350),
                              curve: Curves.easeOutCubic,
                              builder: (context, animatedProgress, _) {
                                return ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value: animatedProgress,
                                    minHeight: 8,
                                    backgroundColor: isDark
                                        ? Colors.white.withValues(alpha: 0.08)
                                        : const Color(0xFFE2E8F0),
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                        statusColor),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    '${(progress * 100).round()}% paid',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: inkMuted,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    '${installments.length} installment${installments.length == 1 ? '' : 's'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.end,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: inkMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'INSTALLMENT HISTORY',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: inkMuted,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (installments.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: borderColor, width: 1),
                          ),
                          child: Text(
                            'No installments recorded yet.',
                            style: TextStyle(
                              fontSize: 13,
                              color: inkSecondary,
                            ),
                          ),
                        )
                      else
                        Container(
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: borderColor, width: 1),
                          ),
                          child: Column(
                            children: [
                              for (int i = 0; i < installments.length; i++) ...[
                                _buildInstallmentTile(
                                  installments[i],
                                  isDark: isDark,
                                  inkPrimary: inkPrimary,
                                  inkSecondary: inkSecondary,
                                  inkMuted: inkMuted,
                                  statusColor: oceanTeal,
                                ),
                                if (i < installments.length - 1)
                                  Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: borderColor,
                                  ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (!isSettled && widget.onRecordPartialPayment != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: TactilePressable(
                    pressedScale: 0.98,
                    onTap: _isRecording ? null : _handleRecordRemaining,
                    child: Container(
                      key: const ValueKey('partial_ledger_record_btn'),
                      height: 52,
                      decoration: BoxDecoration(
                        color: oceanTeal,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Center(
                        child: _isRecording
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                '+ Record Remaining Payment ($remainingStr)',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInstallmentTile(
    ExpensePartialPayment payment, {
    required bool isDark,
    required Color inkPrimary,
    required Color inkSecondary,
    required Color inkMuted,
    required Color statusColor,
  }) {
    final member = _memberById(payment.paidByMemberId);
    final payerName = _memberName(payment.paidByMemberId);
    final amountStr = CurrencyFormatter.formatPaise(
      payment.amountInPaise,
      currencyCode: widget.trip.currencyCode,
    );
    final methodLabel = _formatMethodLabel(payment.paymentMethod);
    final dateStr = DateFormatter.formatShortDate(payment.paidAt);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MemberAvatar(
            name: member?.displayName ?? 'M',
            avatarUrl: member?.avatarUrl,
            size: 34,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        payerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: inkPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        methodLabel,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  payment.note != null && payment.note!.trim().isNotEmpty
                      ? '$dateStr • ${payment.note!.trim()}'
                      : dateStr,
                  style: TextStyle(
                    fontSize: 12,
                    color: inkSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            amountStr,
            style: AppTypography.moneySmall(
              isDark: isDark,
              overrideColor: inkPrimary,
            ).copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
