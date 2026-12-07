import 'package:flutter/material.dart';

import '../../../../core/design_system/kith_motion.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/member_avatar.dart';
import '../../../../data/repositories/expense_repository.dart';
import '../../../../domain/models/expense.dart';
import '../../../../domain/models/trip.dart';
import '../../../../domain/models/trip_member.dart';
import 'partial_payment_dialog.dart';

/// Dedicated, clutter-free tracker for expenses with remaining unpaid advance
/// or partial installment balances. Renders nothing when all bills are paid.
class PaymentsRemainingSection extends StatelessWidget {
  final Trip trip;
  final List<Expense> expenses;
  final String currentUserId;
  final Future<void> Function(Expense expense, PartialPaymentInput input)
      onRecordInstallment;
  final Future<void> Function(Expense expense, String newCustodianMemberId)?
      onTransferCustody;

  const PaymentsRemainingSection({
    super.key,
    required this.trip,
    required this.expenses,
    required this.currentUserId,
    required this.onRecordInstallment,
    this.onTransferCustody,
  });

  static List<Expense> filterRemainingPartialExpenses(List<Expense> expenses) {
    return expenses
        .where(
          (e) =>
              !e.isDeleted &&
              (e.isPartialPaymentEnabled || e.remainingAmountInPaise > 0) &&
              e.remainingAmountInPaise > 0,
        )
        .toList();
  }

  String _payerDisplayName(Expense exp) {
    final payer = trip.members
        .where((m) => m.id == exp.paidById || m.userId == exp.paidById)
        .firstOrNull;
    return payer?.displayName ?? 'Member';
  }

  String _custodianDisplayName(Expense exp) {
    final custodianId = exp.effectiveRemainingCustodianId;
    final custodian = trip.members
        .where((m) => !m.isMerged && (m.id == custodianId || m.userId == custodianId))
        .firstOrNull;
    return custodian?.displayName ?? _payerDisplayName(exp);
  }

  @override
  Widget build(BuildContext context) {
    final remainingExpenses = filterRemainingPartialExpenses(expenses);
    if (remainingExpenses.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    const slateInk = Color(0xFF0F172A);
    const bodySlate = Color(0xFF475569);
    const oceanTeal = Color(0xFF0D9488);
    const warmAmber = Color(0xFFD97706);
    const emeraldGreen = Color(0xFF16A34A);
    const hairlineBorder = Color(0xFFE2E8F0);

    final totalRemainingPaise = remainingExpenses.fold<int>(
      0,
      (sum, e) => sum + e.remainingAmountInPaise,
    );

    return AnimatedSize(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutQuart,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        switchInCurve: Curves.easeOutQuart,
        switchOutCurve: Curves.easeOutQuart,
        child: remainingExpenses.isEmpty
            ? const SizedBox.shrink(key: ValueKey('payments_remaining_empty'))
            : Padding(
                key: const ValueKey('payments_remaining_active'),
                padding: const EdgeInsets.only(bottom: 14),
                child: Container(
                  key: const ValueKey('payments_remaining_section'),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.darkSurfaceCard : Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark ? AppColors.darkBorderSubtle : hairlineBorder,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.pending_actions_rounded,
                            size: 18,
                            color: warmAmber,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Payments Remaining',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: isDark ? AppColors.darkTextPrimary : slateInk,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: warmAmber.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${remainingExpenses.length}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                fontFeatures: [FontFeature.tabularFigures()],
                                color: warmAmber,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: warmAmber.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: TweenAnimationBuilder<int>(
                              tween: IntTween(begin: 0, end: totalRemainingPaise),
                              duration: const Duration(milliseconds: 350),
                              curve: Curves.easeOutCubic,
                              builder: (context, animatedTotalRemaining, _) {
                                final text = CurrencyFormatter.formatPaise(
                                  animatedTotalRemaining,
                                  currencyCode: trip.currencyCode,
                                );
                                return Text(
                                  '$text left',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                    color: warmAmber,
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (int i = 0; i < remainingExpenses.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 18,
                            color: isDark
                                ? AppColors.darkBorderSubtle
                                : hairlineBorder,
                          ),
                        _buildRemainingRow(
                          context: context,
                          exp: remainingExpenses[i],
                          isDark: isDark,
                          slateInk: slateInk,
                          bodySlate: bodySlate,
                          oceanTeal: oceanTeal,
                          warmAmber: warmAmber,
                          emeraldGreen: emeraldGreen,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildRemainingRow({
    required BuildContext context,
    required Expense exp,
    required bool isDark,
    required Color slateInk,
    required Color bodySlate,
    required Color oceanTeal,
    required Color warmAmber,
    required Color emeraldGreen,
  }) {
    final paidStr = CurrencyFormatter.formatPaise(
      exp.paidAmountInPaise,
      currencyCode: trip.currencyCode,
    );
    final totalStr = CurrencyFormatter.formatPaise(
      exp.amountInPaise,
      currencyCode: trip.currencyCode,
    );
    final remStr = CurrencyFormatter.formatPaise(
      exp.remainingAmountInPaise,
      currencyCode: trip.currencyCode,
    );
    final progress = exp.amountInPaise > 0
        ? (exp.paidAmountInPaise / exp.amountInPaise).clamp(0.0, 1.0)
        : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    exp.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: isDark ? AppColors.darkTextPrimary : slateInk,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Paid by ${_payerDisplayName(exp)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? AppColors.darkTextMuted : bodySlate,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$remStr left',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: warmAmber,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0.0, end: progress),
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
          builder: (context, animatedProgress, _) {
            return ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: animatedProgress,
                minHeight: 6,
                backgroundColor:
                    isDark ? Colors.white12 : const Color(0xFFF1F5F9),
                valueColor: AlwaysStoppedAnimation<Color>(
                  animatedProgress >= 1.0 ? emeraldGreen : oceanTeal,
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        TweenAnimationBuilder<int>(
          tween: IntTween(begin: 0, end: exp.paidAmountInPaise),
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
          builder: (context, animatedPaid, _) {
            final animatedPaidStr = CurrencyFormatter.formatPaise(
              animatedPaid,
              currencyCode: trip.currencyCode,
            );
            final animatedRemStr = CurrencyFormatter.formatPaise(
              (exp.amountInPaise - animatedPaid).clamp(0, exp.amountInPaise),
              currencyCode: trip.currencyCode,
            );
            return Text(
              '$animatedPaidStr paid of $totalStr • $animatedRemStr left',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: isDark ? AppColors.darkTextSecondary : bodySlate,
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        if (ExpenseRepository.canManageRemainingCustody(
          expense: exp,
          trip: trip,
          currentUserId: currentUserId,
        ))
          LayoutBuilder(
            builder: (context, constraints) {
              Future<void> handlePayRemaining() async {
                HapticHelper.medium();
                final input = await RecordPartialInstallmentSheet.show(
                  context,
                  expense: exp,
                  trip: trip,
                  currentUserId: currentUserId,
                );
                if (input != null) {
                  await onRecordInstallment(exp, input);
                }
              }

              Future<void> handleTransferCustody() async {
                HapticHelper.light();
                final target = await TransferCustodyPickerSheet.show(
                  context,
                  trip: trip,
                  expense: exp,
                );
                if (target != null) {
                  await onTransferCustody!(exp, target.id);
                }
              }

              final payPill = TactilePressable(
                key: ValueKey('pay_remaining_btn_${exp.id}'),
                onTap: handlePayRemaining,
                child: IgnorePointer(
                  child: FilledButton(
                    onPressed: handlePayRemaining,
                    style: FilledButton.styleFrom(
                      backgroundColor: oceanTeal,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '+ Pay Remaining',
                        maxLines: 1,
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              );

              final transferPill = onTransferCustody == null
                  ? null
                  : TactilePressable(
                      key: ValueKey('transfer_remaining_btn_${exp.id}'),
                      onTap: handleTransferCustody,
                      child: IgnorePointer(
                        child: OutlinedButton.icon(
                          onPressed: handleTransferCustody,
                          icon: const Icon(Icons.swap_horiz_rounded, size: 15),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Transfer Remaining',
                              maxLines: 1,
                              style: TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor:
                                isDark ? AppColors.darkTextPrimary : slateInk,
                            side: BorderSide(
                              color: isDark
                                  ? AppColors.darkBorderSubtle
                                  : const Color(0xFFCBD5E1),
                            ),
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 9),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ),
                    );

              if (transferPill == null) {
                return payPill;
              }
              if (constraints.maxWidth < 290) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    payPill,
                    const SizedBox(height: 8),
                    transferPill,
                  ],
                );
              }
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  payPill,
                  transferPill,
                ],
              );
            },
          )
        else
          Container(
            key: ValueKey('custody_readonly_pill_${exp.id}'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: warmAmber.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: warmAmber.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline_rounded, size: 13, color: warmAmber),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '$paidStr paid • $remStr left • Managed by ${_custodianDisplayName(exp)}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: warmAmber,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Compact member picker sheet for transferring remaining balance custody
/// from the current custodian to another active trip member.
class TransferCustodyPickerSheet extends StatelessWidget {
  final Trip trip;
  final Expense expense;

  const TransferCustodyPickerSheet({
    super.key,
    required this.trip,
    required this.expense,
  });

  static Future<TripMember?> show(
    BuildContext context, {
    required Trip trip,
    required Expense expense,
  }) {
    return showModalBottomSheet<TripMember>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => TransferCustodyPickerSheet(
        trip: trip,
        expense: expense,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const slateInk = Color(0xFF0F172A);
    const bodySlate = Color(0xFF475569);
    const oceanTeal = Color(0xFF0D9488);
    const hairlineBorder = Color(0xFFE2E8F0);

    final currentCustodianId = expense.effectiveRemainingCustodianId;
    final candidates = trip.members
        .where(
          (m) =>
              !m.isMerged &&
              m.id != currentCustodianId &&
              m.userId != currentCustodianId,
        )
        .toList();
    final remText = CurrencyFormatter.formatPaise(
      expense.remainingAmountInPaise,
      currencyCode: trip.currencyCode,
    );

    return Material(
      key: const ValueKey('transfer_custody_picker_sheet'),
      color: isDark ? AppColors.darkSurfaceCard : Colors.white,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          14,
          24,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : hairlineBorder,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Transfer Remaining Custody',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: isDark ? AppColors.darkTextPrimary : slateInk,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Choose who will pay & record the remaining $remText for "${expense.title}".',
            style: TextStyle(
              fontSize: 13,
              color: isDark ? AppColors.darkTextSecondary : bodySlate,
            ),
          ),
          const SizedBox(height: 14),
          for (final member in candidates)
            ListTile(
              key: ValueKey('transfer_custody_member_${member.id}'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: MemberAvatar(name: member.displayName, size: 36),
              title: Text(
                member.displayName,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: isDark ? AppColors.darkTextPrimary : slateInk,
                ),
              ),
              trailing: const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 15,
                color: oceanTeal,
              ),
              onTap: () {
                HapticHelper.selection();
                Navigator.of(context).pop(member);
              },
            ),
        ],
        ),
      ),
    );
  }
}

/// Clean Kith-styled bottom sheet for paying the remaining balance or another
/// partial installment in integer paise.
class RecordPartialInstallmentSheet extends StatefulWidget {
  final Expense expense;
  final Trip trip;
  final String currentUserId;

  const RecordPartialInstallmentSheet({
    super.key,
    required this.expense,
    required this.trip,
    required this.currentUserId,
  });

  static Future<PartialPaymentInput?> show(
    BuildContext context, {
    required Expense expense,
    required Trip trip,
    required String currentUserId,
  }) {
    return showModalBottomSheet<PartialPaymentInput>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => RecordPartialInstallmentSheet(
        expense: expense,
        trip: trip,
        currentUserId: currentUserId,
      ),
    );
  }

  @override
  State<RecordPartialInstallmentSheet> createState() =>
      _RecordPartialInstallmentSheetState();
}

class _RecordPartialInstallmentSheetState
    extends State<RecordPartialInstallmentSheet> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  late String _selectedMemberId;
  String? _validationError;
  int? _parsedAmountInPaise;

  @override
  void initState() {
    super.initState();
    final currentMember = widget.trip.members
        .where((m) => !m.isMerged && m.userId == widget.currentUserId)
        .firstOrNull;
    _selectedMemberId = currentMember?.id ??
        (widget.expense.paidById.isNotEmpty
            ? widget.expense.paidById
            : (widget.trip.members.isNotEmpty
                ? widget.trip.members.first.id
                : ''));

    final rem = widget.expense.remainingAmountInPaise;
    if (rem > 0) {
      _parsedAmountInPaise = rem;
      _amountController.text =
          rem % 100 == 0 ? '${rem ~/ 100}' : (rem / 100.0).toStringAsFixed(2);
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _onAmountChanged(String raw) {
    final parsed = CurrencyFormatter.parseInputToPaise(raw);
    final remaining = widget.expense.remainingAmountInPaise;
    String? err;
    if (parsed == null || parsed <= 0) {
      err = 'Enter an amount greater than 0.';
    } else if (parsed > remaining) {
      err =
          'Cannot exceed remaining ${CurrencyFormatter.formatPaise(remaining, currencyCode: widget.trip.currencyCode)}.';
    }
    setState(() {
      _parsedAmountInPaise = parsed;
      _validationError = err;
    });
  }

  void _submit() {
    final parsed = _parsedAmountInPaise ??
        CurrencyFormatter.parseInputToPaise(_amountController.text);
    final remaining = widget.expense.remainingAmountInPaise;
    if (parsed == null || parsed <= 0) {
      setState(() => _validationError = 'Enter an amount greater than 0.');
      return;
    }
    if (parsed > remaining) {
      setState(
        () => _validationError =
            'Cannot exceed remaining ${CurrencyFormatter.formatPaise(remaining, currencyCode: widget.trip.currencyCode)}.',
      );
      return;
    }
    HapticHelper.success();
    Navigator.of(context).pop(
      PartialPaymentInput(
        paidByMemberId: _selectedMemberId,
        amountInPaise: parsed,
        paymentMethod: 'direct',
        note: _noteController.text.trim().isNotEmpty
            ? _noteController.text.trim()
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const slateInk = Color(0xFF0F172A);
    const bodySlate = Color(0xFF475569);
    const oceanTeal = Color(0xFF0D9488);
    const warmAmber = Color(0xFFD97706);
    const crimson = Color(0xFFDC2626);
    const pearlCanvas = Color(0xFFF8FAFC);
    const hairlineBorder = Color(0xFFE2E8F0);

    final activeMembers =
        widget.trip.members.where((m) => !m.isMerged).toList();
    final remText = CurrencyFormatter.formatPaise(
      widget.expense.remainingAmountInPaise,
      currencyCode: widget.trip.currencyCode,
    );

    return Container(
      key: const ValueKey('record_partial_installment_sheet'),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
        24,
        14,
        24,
        MediaQuery.viewInsetsOf(context).bottom +
            MediaQuery.paddingOf(context).bottom +
            24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : hairlineBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Pay Remaining Balance',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: isDark ? AppColors.darkTextPrimary : slateInk,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${widget.expense.title} • $remText left',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: warmAmber,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Installment Amount',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: isDark ? AppColors.darkTextSecondary : bodySlate,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('installment_amount_field'),
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              onChanged: _onAmountChanged,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: isDark ? AppColors.darkTextPrimary : slateInk,
              ),
              decoration: InputDecoration(
                prefixText:
                    '${CurrencyFormatter.formatPaise(0, currencyCode: widget.trip.currencyCode).replaceAll('0', '').trim()} ',
                filled: true,
                fillColor: isDark ? AppColors.darkSurfaceSubtle : pearlCanvas,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: isDark ? AppColors.darkBorderSubtle : hairlineBorder,
                  ),
                ),
                errorText: _validationError,
                errorStyle: const TextStyle(color: crimson),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Paid by',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: isDark ? AppColors.darkTextSecondary : bodySlate,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: activeMembers.map((TripMember m) {
                final selected = m.id == _selectedMemberId;
                return ChoiceChip(
                  key: ValueKey('installment_payer_${m.id}'),
                  avatar: MemberAvatar(name: m.displayName, size: 18),
                  label: Text(m.displayName),
                  selected: selected,
                  selectedColor: oceanTeal.withValues(alpha: 0.16),
                  backgroundColor:
                      isDark ? AppColors.darkSurfaceSubtle : pearlCanvas,
                  side: BorderSide(
                    color: selected
                        ? oceanTeal
                        : (isDark
                            ? AppColors.darkBorderSubtle
                            : hairlineBorder),
                  ),
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? oceanTeal
                        : (isDark ? AppColors.darkTextPrimary : slateInk),
                  ),
                  onSelected: (_) {
                    HapticHelper.selection();
                    setState(() => _selectedMemberId = m.id);
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('installment_note_field'),
              controller: _noteController,
              decoration: InputDecoration(
                hintText: 'Optional note or UPI reference',
                filled: true,
                fillColor: isDark ? AppColors.darkSurfaceSubtle : pearlCanvas,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: isDark ? AppColors.darkBorderSubtle : hairlineBorder,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('record_installment_submit_btn'),
                onPressed: _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: oceanTeal,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                ),
                child: const Text(
                  'Record Payment',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
