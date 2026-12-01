import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/widgets/member_avatar.dart';
import '../../../../core/widgets/tactile_pressable.dart';
import '../../../../domain/models/expense.dart';
import '../../../../domain/models/trip.dart';
import '../../../../domain/models/trip_member.dart';

/// Result returned when the user submits a partial expense installment.
class PartialPaymentInput {
  final String paidByMemberId;
  final int amountInPaise;
  final String paymentMethod;
  final String? note;

  const PartialPaymentInput({
    required this.paidByMemberId,
    required this.amountInPaise,
    required this.paymentMethod,
    this.note,
  });
}

/// Liquid Glass modal dialog for recording an installment toward a partial expense.
/// Enforces strict integer paise validation (`0 < amount <= remainingAmountInPaise`).
class RecordPartialPaymentDialog extends StatefulWidget {
  final Expense expense;
  final Trip trip;
  final String currentUserId;

  const RecordPartialPaymentDialog({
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
  }) async {
    return showModalBottomSheet<PartialPaymentInput>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => RecordPartialPaymentDialog(
        expense: expense,
        trip: trip,
        currentUserId: currentUserId,
      ),
    );
  }

  @override
  State<RecordPartialPaymentDialog> createState() => _RecordPartialPaymentDialogState();
}

class _RecordPartialPaymentDialogState extends State<RecordPartialPaymentDialog> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  late String _selectedMemberId;
  String _paymentMethod = 'direct';
  String? _validationError;
  int? _parsedAmountInPaise;

  @override
  void initState() {
    super.initState();
    final currentMember = widget.trip.members
        .where((m) => m.userId == widget.currentUserId)
        .firstOrNull;
    _selectedMemberId = currentMember?.id ??
        (widget.expense.paidById.isNotEmpty
            ? widget.expense.paidById
            : (widget.trip.members.isNotEmpty ? widget.trip.members.first.id : ''));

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
      err = 'Enter a valid payment amount greater than zero.';
    } else if (parsed > remaining) {
      err =
          'Cannot exceed remaining balance of ${CurrencyFormatter.formatPaise(remaining, currencyCode: widget.trip.currencyCode)}.';
    }
    setState(() {
      _parsedAmountInPaise = parsed;
      _validationError = err;
    });
  }

  Future<void> _submit() async {
    final parsed = _parsedAmountInPaise ??
        CurrencyFormatter.parseInputToPaise(_amountController.text);
    final remaining = widget.expense.remainingAmountInPaise;
    if (parsed == null || parsed <= 0) {
      setState(() => _validationError = 'Enter a positive payment amount.');
      return;
    }
    if (parsed > remaining) {
      setState(() => _validationError =
          'Cannot exceed remaining balance of ${CurrencyFormatter.formatPaise(remaining, currencyCode: widget.trip.currencyCode)}.');
      return;
    }
    if (!mounted) return;
    HapticHelper.success();
    Navigator.of(context).pop(
      PartialPaymentInput(
        paidByMemberId: _selectedMemberId,
        amountInPaise: parsed,
        paymentMethod: _paymentMethod,
        note: _noteController.text.trim().isNotEmpty
            ? _noteController.text.trim()
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeMembers = widget.trip.members.where((m) => !m.isMerged).toList();
    final remainingStr = CurrencyFormatter.formatPaise(
      widget.expense.remainingAmountInPaise,
      currencyCode: widget.trip.currencyCode,
    );
    final paidStr = CurrencyFormatter.formatPaise(
      widget.expense.paidAmountInPaise,
      currencyCode: widget.trip.currencyCode,
    );
    final totalStr = CurrencyFormatter.formatPaise(
      widget.expense.amountInPaise,
      currencyCode: widget.trip.currencyCode,
    );
    final accentColor = AppColors.rauschPrimary;
    final titleColor = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final subtitleColor =
        isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    final surface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final hairline = isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB);

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.viewInsetsOf(context).bottom +
            MediaQuery.paddingOf(context).bottom +
            20,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : const Color(0xFFDDDDDD),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: isDark
                          ? accentColor.withValues(alpha: 0.16)
                          : AppColors.rauschSoftTint,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.payments_outlined,
                      color: accentColor,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Record Partial Payment',
                          style: AppTypography.titleMedium(isDark: isDark),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$paidStr paid of $totalStr • $remainingStr left',
                          style: AppTypography.moneySmall(
                            isDark: isDark,
                            overrideColor: subtitleColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
                const SizedBox(height: 18),
                Text(
                  'PAID BY',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: subtitleColor,
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: activeMembers.map((TripMember m) {
                      final selected = m.id == _selectedMemberId;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: TactilePressable(
                          isPrimaryAction: false,
                          borderRadius: BorderRadius.circular(999),
                          onTap: () {
                            setState(() => _selectedMemberId = m.id);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? (isDark
                                      ? accentColor.withValues(alpha: 0.18)
                                      : AppColors.rauschSoftTint)
                                  : (isDark
                                      ? AppColors.darkSurfaceSubtle
                                      : AppColors.canvasBackground),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: selected
                                    ? accentColor
                                    : (isDark
                                        ? AppColors.darkBorderSubtle
                                        : AppColors.borderSubtle),
                                width: selected ? 1.2 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                MemberAvatar(name: m.displayName, size: 20),
                                const SizedBox(width: 8),
                                Text(
                                  m.userId == widget.currentUserId
                                      ? 'You'
                                      : m.displayName,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: selected ? accentColor : titleColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      'INSTALLMENT AMOUNT',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: subtitleColor,
                      ),
                    ),
                    TactilePressable(
                      isPrimaryAction: false,
                      onTap: () {
                        final rem = widget.expense.remainingAmountInPaise;
                        _amountController.text = rem % 100 == 0
                            ? '${rem ~/ 100}'
                            : (rem / 100.0).toStringAsFixed(2);
                        _onAmountChanged(_amountController.text);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(
                          'Pay Full Remaining ($remainingStr)',
                          style: AppTypography.moneySmall(
                            isDark: isDark,
                            overrideColor: accentColor,
                          ).copyWith(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const ValueKey('partial_payment_amount_input'),
                  controller: _amountController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: AppTypography.moneyMedium(
                    isDark: isDark,
                    overrideColor: titleColor,
                  ),
                  onChanged: _onAmountChanged,
                  decoration: InputDecoration(
                    prefixText: widget.trip.currencyCode == 'INR'
                        ? '₹ '
                        : '${widget.trip.currencyCode} ',
                    hintText: '0',
                    errorText: _validationError,
                    filled: true,
                    fillColor: isDark
                        ? AppColors.darkSurfaceSubtle
                        : AppColors.canvasBackground,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: isDark
                            ? AppColors.darkBorderSubtle
                            : AppColors.borderSubtle,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: isDark
                            ? AppColors.darkBorderSubtle
                            : AppColors.borderSubtle,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: titleColor, width: 1.4),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: ['direct', 'upi', 'cash', 'card'].map((method) {
                    final active = _paymentMethod == method;
                    return TactilePressable(
                      isPrimaryAction: false,
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => setState(() => _paymentMethod = method),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? (isDark
                                  ? accentColor.withValues(alpha: 0.18)
                                  : AppColors.rauschSoftTint)
                              : (isDark
                                  ? AppColors.darkSurfaceSubtle
                                  : AppColors.canvasBackground),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: active
                                ? accentColor
                                : (isDark
                                    ? AppColors.darkBorderSubtle
                                    : AppColors.borderSubtle),
                            width: active ? 1.2 : 1,
                          ),
                        ),
                        child: Text(
                          method.toUpperCase(),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            color: active ? accentColor : subtitleColor,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('partial_payment_note_input'),
                  controller: _noteController,
                  maxLines: 1,
                  style: AppTypography.bodyMedium(isDark: isDark),
                  decoration: InputDecoration(
                    hintText: 'Optional note (e.g. Check-in balance)',
                    filled: true,
                    fillColor: isDark
                        ? AppColors.darkSurfaceSubtle
                        : AppColors.canvasBackground,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: isDark
                            ? AppColors.darkBorderSubtle
                            : AppColors.borderSubtle,
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(
                        color: isDark
                            ? AppColors.darkBorderSubtle
                            : AppColors.borderSubtle,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: titleColor, width: 1.4),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: TactilePressable(
                        isPrimaryAction: false,
                        borderRadius: BorderRadius.circular(100),
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceSubtle
                                : AppColors.lightSurfaceCard,
                            borderRadius: BorderRadius.circular(100),
                            border: Border.all(
                              color: hairline,
                              width: 1,
                            ),
                          ),
                          child: Text(
                            'Cancel',
                            style: AppTypography.buttonText(color: titleColor),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TactilePressable(
                        key: const ValueKey('confirm_partial_payment_btn'),
                        isPrimaryAction: true,
                        borderRadius: BorderRadius.circular(100),
                        onTap: _submit,
                        child: Container(
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: accentColor,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            'Save Payment',
                            style: AppTypography.buttonText(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
