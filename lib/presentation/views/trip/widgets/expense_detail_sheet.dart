import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../../core/config/feature_flags.dart';
import '../../../../data/services/sync_service.dart';
import '../../../../core/widgets/offline_mode_notice_dialog.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_elevation.dart';
import '../../../../core/theme/app_radius.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../core/utils/date_formatter.dart';
import '../../../../core/utils/haptic_feedback_helper.dart';
import '../../../../core/utils/payer_summary_formatter.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/currency_display.dart';
import '../../../../core/widgets/member_avatar.dart';
import '../../../../core/widgets/tactile_pressable.dart';
import '../../../../data/repositories/expense_repository.dart';
import '../../../../domain/enums/split_type.dart';
import '../../../../domain/models/expense.dart';
import '../../../../domain/models/trip.dart';
import '../../../../domain/models/trip_member.dart';
import 'partial_payment_dialog.dart';
import 'partial_payment_ledger_sheet.dart';

typedef PartialPaymentRecorder = Future<Expense?> Function({
  required String paidByMemberId,
  required int amountInPaise,
  String? note,
  String paymentMethod,
});

/// Master Redesigned Expense Detail Sheet for Kith.
class ExpenseDetailSheet extends StatefulWidget {
  final Expense expense;
  final Trip trip;
  final String currentUserId;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final PartialPaymentRecorder? onRecordPartialPayment;

  const ExpenseDetailSheet({
    super.key,
    required this.expense,
    required this.trip,
    required this.currentUserId,
    this.onEdit,
    this.onDelete,
    this.onRecordPartialPayment,
  });

  @override
  State<ExpenseDetailSheet> createState() => _ExpenseDetailSheetState();
}

class _ExpenseDetailSheetState extends State<ExpenseDetailSheet> {
  late Expense _expense;
  bool _isRecordingPayment = false;

  @override
  void initState() {
    super.initState();
    _expense = widget.expense;
  }

  @override
  void didUpdateWidget(covariant ExpenseDetailSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expense != oldWidget.expense) {
      _expense = widget.expense;
    }
  }

  TripMember? _findMember(String memberId) {
    if (memberId.isEmpty) return null;
    final direct = widget.trip.members.where((m) => m.id == memberId).firstOrNull;
    if (direct != null) return direct;
    final byUserId = widget.trip.members
        .where((m) => m.userId.isNotEmpty && m.userId == memberId)
        .firstOrNull;
    if (byUserId != null) return byUserId;
    return widget.trip.members
        .where((m) => m.mergedIntoMemberId == memberId)
        .firstOrNull;
  }

  Future<void> _openRecordPartialPayment() async {
    if (_isRecordingPayment || widget.onRecordPartialPayment == null) return;
    if (!mounted) return;
    final input = await RecordPartialPaymentDialog.show(
      context,
      expense: _expense,
      trip: widget.trip,
      currentUserId: widget.currentUserId,
    );
    if (input == null || !mounted) return;

    setState(() => _isRecordingPayment = true);
    try {
      final updated = await widget.onRecordPartialPayment!(
        paidByMemberId: input.paidByMemberId,
        amountInPaise: input.amountInPaise,
        note: input.note,
        paymentMethod: input.paymentMethod,
      );
      if (updated != null && mounted) {
        setState(() => _expense = updated);
        await OfflineModeNoticeDialog.showOncePerOfflineSessionIfNeeded(context);
      }
    } finally {
      if (mounted) {
        setState(() => _isRecordingPayment = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final showPartialUi = FeatureFlags.watchOrDefault(context).enablePartialPayments;
    final expense = _expense;
    final trip = widget.trip;
    final currentUserId = widget.currentUserId;
    final payer = _findMember(expense.paidById);
    final isPayerCurrentUser = payer?.userId == currentUserId;
    final isTripCreator = trip.creatorId == currentUserId;
    final canDelete =
        (isPayerCurrentUser || isTripCreator) && trip.lifecycleState.allowsExpenses;

    final cardSurface = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final subSurface =
        isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;
    final border = isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB);
    final inkPrimary = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final inkMuted = isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;
    final String splitLabel;
    switch (expense.splitType) {
      case SplitType.equal:
        splitLabel = 'Equal split';
        break;
      case SplitType.exact:
        splitLabel = 'Exact split';
        break;
      case SplitType.percentage:
        splitLabel = 'Percent split';
        break;
      case SplitType.shares:
        splitLabel = 'Shares split';
        break;
    }

    return Container(
      decoration: BoxDecoration(
        color: cardSurface,
        borderRadius: AppRadius.topSheetBorder,
      ),
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 12,
        bottom: MediaQuery.of(context).padding.bottom + 20,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Drag handle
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
              const SizedBox(height: 18),

              // Header Badges
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: subSurface,
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(color: border, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          expense.category.emoji,
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          expense.category.displayName,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: subSurface,
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(color: border, width: 1),
                    ),
                    child: Text(
                      splitLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: inkMuted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Title & Amount
              Text(
                expense.title,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: inkPrimary,
                ),
              ),
              const SizedBox(height: 6),

              CurrencyDisplay(
                amountInPaise: expense.amountInPaise,
                size: CurrencyDisplaySize.hero,
                colorMode: CurrencyColorMode.neutral,
                currencyCode: trip.currencyCode,
              ),
              const SizedBox(height: 18),

              // Paid By Breakdown Card (supports single & multi-payer)
              Builder(
                builder: (_) {
                  final payerEntries = resolvePayerEntries(expense, trip.members);
                  final isNetZero = isExpenseNetZero(expense, trip.members);
                  final paidByTotal = payerEntries.fold<int>(
                    0,
                    (sum, e) => sum + e.amountInPaise,
                  );
                  return Container(
                    key: const Key('expense_detail_paid_by_card'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: subSurface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: border, width: 1),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              payerEntries.length > 1
                                  ? 'Paid By (${payerEntries.length})'
                                  : 'Paid By',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: inkPrimary,
                              ),
                            ),
                            if (isNetZero)
                              Container(
                                key: const Key('expense_detail_net_zero_badge'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(100),
                                ),
                                child: const Text(
                                  'Settled • Net ₹0',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF16A34A),
                                  ),
                                ),
                              )
                            else
                              Text(
                                DateFormatter.formatRelative(expense.createdAt),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: inkMuted,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        for (int i = 0; i < payerEntries.length; i++) ...[
                          if (i > 0) const SizedBox(height: 10),
                          Row(
                            children: [
                              MemberAvatar(name: payerEntries[i].name, size: 32),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  payerEntries.length == 1 &&
                                          (payerEntries[i].member?.userId == currentUserId ||
                                              payerEntries[i].memberId == currentUserId)
                                      ? 'You (${payerEntries[i].name})'
                                      : '${payerEntries[i].name} • ${CurrencyFormatter.formatPaise(payerEntries[i].amountInPaise, currencyCode: trip.currencyCode)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                    color: inkPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                CurrencyFormatter.formatPaise(
                                  payerEntries[i].amountInPaise,
                                  currencyCode: trip.currencyCode,
                                ),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                  color: Color(0xFF0D9488),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (payerEntries.length > 1) ...[
                          const SizedBox(height: 10),
                          Divider(height: 1, color: border),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Total paid · ${DateFormatter.formatRelative(expense.createdAt)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: inkMuted,
                                ),
                              ),
                              Text(
                                CurrencyFormatter.formatPaise(
                                  paidByTotal,
                                  currencyCode: trip.currencyCode,
                                ),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: inkPrimary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),

              if (showPartialUi &&
                  PartialLedgerPill.shouldShow(expense)) ...[
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerLeft,
                  child: PartialLedgerPill(
                    expense: expense,
                    currencyCode: trip.currencyCode,
                    onTap: () async {
                      final updated = await PartialPaymentLedgerSheet.show(
                        context,
                        expense: expense,
                        trip: trip,
                        currentUserId: currentUserId,
                        onRecordPartialPayment: widget.onRecordPartialPayment,
                      );
                      if (updated != null && mounted) {
                        setState(() => _expense = updated);
                      }
                    },
                  ),
                ),
                const SizedBox(height: 10),
                _buildPartialProgressCard(
                  context,
                  isDark,
                  expense,
                  trip,
                  currentUserId,
                ),
              ],

              // Subtle Pending Sync Pill (only surfaced when waiting to sync)
              Builder(
                builder: (ctx) {
                  final syncService = Provider.of<SyncService?>(ctx);
                  final isPending =
                      syncService?.isExpensePendingSync(
                        expense.id,
                        tripId: trip.id,
                      ) ??
                      false;
                  if (!isPending) return const SizedBox.shrink();
                  return Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.rauschPrimary.withValues(alpha: 0.14)
                          : AppColors.rauschSoftTint,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppColors.rauschPrimary.withValues(alpha: 0.28),
                      ),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.cloud_upload_outlined,
                          size: 16,
                          color: AppColors.rauschPrimary,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Saved locally • Will sync when online',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.rauschPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),

              // Voice Transcript (if available)
              if (expense.voiceTranscript != null &&
                  expense.voiceTranscript!.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: subSurface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: border, width: 1),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.graphic_eq_rounded,
                        size: 18,
                        color: inkMuted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '"${expense.voiceTranscript}"',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontStyle: FontStyle.italic,
                            color: inkPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // Receipt Attachment (if available)
              if (expense.receiptUrl != null &&
                  expense.receiptUrl!.isNotEmpty) ...[
                const SizedBox(height: 12),
                TactilePressable(
                  pressedScale: 0.985,
                  onTap: () {
                    final path = expense.receiptUrl!;
                    showDialog(
                      context: context,
                      builder: (ctx) => Dialog.fullscreen(
                        backgroundColor: Colors.black,
                        child: Stack(
                          children: [
                            Center(
                              child: InteractiveViewer(
                                minScale: 0.8,
                                maxScale: 4.5,
                                child: File(path).existsSync()
                                    ? Image.file(
                                        File(path),
                                        fit: BoxFit.contain,
                                      )
                                    : (path.startsWith('http')
                                        ? Image.network(
                                            path,
                                            fit: BoxFit.contain,
                                          )
                                        : const Center(
                                            child: Text(
                                              'Receipt image unavailable',
                                              style: TextStyle(
                                                color: Colors.white,
                                              ),
                                            ),
                                          )),
                              ),
                            ),
                            Positioned(
                              top: 40,
                              right: 16,
                              child: IconButton(
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white,
                                  size: 28,
                                ),
                                onPressed: () => Navigator.of(ctx).pop(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: subSurface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: border, width: 1),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            width: 40,
                            height: 40,
                            color: isDark
                                ? Colors.white10
                                : Colors.black.withValues(alpha: 0.05),
                            child: File(expense.receiptUrl!).existsSync()
                                ? Image.file(
                                    File(expense.receiptUrl!),
                                    fit: BoxFit.cover,
                                  )
                                : const Icon(
                                    Icons.receipt_long_rounded,
                                    color: AppColors.rauschPrimary,
                                    size: 20,
                                  ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Receipt photo',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: inkPrimary,
                                ),
                              ),
                              Text(
                                'Tap to view full screen',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.open_in_full_rounded,
                          size: 18,
                          color: AppColors.rauschPrimary,
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 20),

              // Split Breakdown Header
              Text(
                'Split Between (${expense.splits.length})',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: inkPrimary,
                ),
              ),
              const SizedBox(height: 10),

              // Splits List
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: expense.splits.length,
                separatorBuilder: (context, index) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final split = expense.splits[index];
                  final member = _findMember(split.memberId);
                  final memberName = member?.displayName ?? 'Member';
                  final isCurrentMember = member?.userId == currentUserId;
                  final percentage = expense.amountInPaise > 0
                      ? ((split.amountInPaise / expense.amountInPaise) * 100)
                          .toStringAsFixed(0)
                      : '0';

                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: subSurface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: border, width: 1),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              MemberAvatar(name: memberName, size: 28),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isCurrentMember
                                          ? "$memberName's share (You)"
                                          : "$memberName's share",
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: inkPrimary,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      '$percentage% of total',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          CurrencyFormatter.formatPaise(
                            split.amountInPaise,
                            currencyCode: trip.currencyCode,
                          ),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),

              const SizedBox(height: 18),

              // More Details Card (Auto-captured Date, Time & Place/Cafe Name)
              Container(
                key: const Key('expense_detail_more_details_card'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark ? Colors.white.withValues(alpha: 0.12) : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'More Details',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _MoreDetailRow(
                      icon: Icons.calendar_today_rounded,
                      label: 'Date',
                      value: DateFormat('EEE, dd MMM yyyy')
                          .format(expense.createdAt.toLocal()),
                      inkPrimary: inkPrimary,
                      inkMuted: inkMuted,
                    ),
                    const SizedBox(height: 8),
                    _MoreDetailRow(
                      icon: Icons.access_time_rounded,
                      label: 'Time',
                      value: DateFormat('h:mm a')
                          .format(expense.createdAt.toLocal()),
                      inkPrimary: inkPrimary,
                      inkMuted: inkMuted,
                    ),
                    const SizedBox(height: 8),
                    _MoreDetailRow(
                      icon: Icons.location_on_outlined,
                      label: 'Location',
                      value: (expense.location != null &&
                              expense.location!.trim().isNotEmpty)
                          ? '📍 ${expense.location!.trim()}'
                          : 'Location not recorded',
                      inkPrimary: inkPrimary,
                      inkMuted: inkMuted,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),

              // Actions
              if (canDelete) ...[
                if (widget.onEdit != null) ...[
                  AppButton(
                    text: 'Edit Expense',
                    variant: AppButtonVariant.secondary,
                    icon: Icons.edit_outlined,
                    isFullWidth: true,
                    onPressed: () async {
                      if (!context.mounted) return;
                      Navigator.pop(context);
                      widget.onEdit?.call();
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                if (widget.onDelete != null) ...[
                  AppButton(
                    text: 'Delete Expense',
                    variant: AppButtonVariant.danger,
                    icon: Icons.delete_outline_rounded,
                    isFullWidth: true,
                    onPressed: () async {
                      HapticHelper.warning();
                      if (!context.mounted) return;
                      showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (ctx) => Container(
                          decoration: BoxDecoration(
                            color: cardSurface,
                            borderRadius: AppRadius.topSheetBorder,
                          ),
                          padding: EdgeInsets.fromLTRB(
                            20,
                            12,
                            20,
                            MediaQuery.paddingOf(ctx).bottom + 20,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: Container(
                                  width: 36,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? Colors.white24
                                        : const Color(0xFFDDDDDD),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                'Delete Expense?',
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                  color: inkPrimary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'This removes "${expense.title}" and updates everyone\'s balances right away.',
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.4,
                                  color: inkMuted,
                                ),
                              ),
                              const SizedBox(height: 20),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () => Navigator.pop(ctx),
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size.fromHeight(48),
                                        side: BorderSide(color: border),
                                        shape: const StadiumBorder(),
                                      ),
                                      child: Text(
                                        'Keep',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: inkPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: ElevatedButton(
                                      onPressed: () {
                                        Navigator.pop(ctx);
                                        Navigator.pop(context);
                                        widget.onDelete?.call();
                                      },
                                      style: ElevatedButton.styleFrom(
                                        minimumSize: const Size.fromHeight(48),
                                        backgroundColor: AppColors.airbnbNegative,
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        shape: const StadiumBorder(),
                                      ),
                                      child: const Text(
                                        'Delete',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPartialProgressCard(
    BuildContext context,
    bool isDark,
    Expense expense,
    Trip trip,
    String currentUserId,
  ) {
    final paidStr = CurrencyFormatter.formatPaise(
      expense.paidAmountInPaise,
      currencyCode: trip.currencyCode,
    );
    final totalStr = CurrencyFormatter.formatPaise(
      expense.amountInPaise,
      currencyCode: trip.currencyCode,
    );
    final leftStr = CurrencyFormatter.formatPaise(
      expense.remainingAmountInPaise,
      currencyCode: trip.currencyCode,
    );
    final double ratio = expense.amountInPaise > 0
        ? (expense.paidAmountInPaise / expense.amountInPaise).clamp(0.0, 1.0)
        : 0.0;
    final bool isSettled = expense.remainingAmountInPaise == 0;
    final bool canManageCustody = ExpenseRepository.canManageRemainingCustody(
      expense: expense,
      trip: trip,
      currentUserId: widget.currentUserId,
    );
    final Color statusColor = isSettled
        ? (isDark ? AppColors.positiveGreenDark : const Color(0xFF16A34A))
        : const Color(0xFFD97706);
    final Color pillBgColor = statusColor.withValues(alpha: isDark ? 0.16 : 0.12);
    final Color titleColor =
        isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final Color subtitleColor =
        isDark ? AppColors.darkTextSecondary : AppColors.inkSecondary;

    return Container(
      key: const ValueKey('expense_partial_progress_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : AppColors.lightSurfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
          width: 1,
        ),
        boxShadow: isDark ? AppElevation.darkCard : AppElevation.lightCard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  isSettled
                      ? '$paidStr paid of $totalStr • Settled'
                      : '$paidStr paid of $totalStr • $leftStr left',
                  key: const ValueKey('expense_partial_progress_text'),
                  style: AppTypography.moneySmall(
                    isDark: isDark,
                    overrideColor: titleColor,
                  ).copyWith(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: pillBgColor,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  expense.paymentStatus.displayLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0.0, end: ratio),
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOutCubic,
            builder: (context, animatedRatio, _) {
              return ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: animatedRatio,
                  minHeight: 7,
                  backgroundColor: isDark
                      ? Colors.white.withValues(alpha: 0.1)
                      : AppColors.surface2,
                  valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                ),
              );
            },
          ),
          if (expense.partialPayments.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'PAYMENT HISTORY (${expense.partialPayments.length})',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
                color: subtitleColor,
              ),
            ),
            const SizedBox(height: 6),
            for (final installment in expense.partialPayments) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 14,
                      color: statusColor,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        () {
                          final m = _findMember(installment.paidByMemberId);
                          final who = (m?.userId == currentUserId)
                              ? 'You'
                              : (m?.displayName ?? 'Member');
                          final suffix = (installment.note != null &&
                                  installment.note!.isNotEmpty)
                              ? ' (${installment.note})'
                              : '';
                          return '$who • ${installment.paymentMethod.toUpperCase()}$suffix';
                        }(),
                        style: AppTypography.bodySmall(isDark: isDark).copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: subtitleColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      CurrencyFormatter.formatPaise(
                        installment.amountInPaise,
                        currencyCode: trip.currencyCode,
                      ),
                      style: AppTypography.moneySmall(
                        isDark: isDark,
                        overrideColor: titleColor,
                      ).copyWith(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ],
          ],
          if (!isSettled &&
              trip.lifecycleState.allowsExpenses &&
              widget.onRecordPartialPayment != null &&
              canManageCustody) ...[
            const SizedBox(height: 12),
            TactilePressable(
              key: const ValueKey('record_partial_payment_btn'),
              isPrimaryAction: true,
              enabled: !_isRecordingPayment,
              borderRadius: BorderRadius.circular(100),
              onTap: _isRecordingPayment ? null : _openRecordPartialPayment,
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                  color: _isRecordingPayment
                      ? (isDark
                          ? AppColors.darkSurfaceSubtle
                          : AppColors.surface2)
                      : const Color(0xFF0D9488),
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.add_card_rounded,
                      size: 18,
                      color: _isRecordingPayment ? subtitleColor : Colors.white,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _isRecordingPayment
                              ? 'Saving...'
                              : '+ Record Partial Payment',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.buttonText(
                            color: _isRecordingPayment
                                ? subtitleColor
                                : Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MoreDetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color inkPrimary;
  final Color inkMuted;

  const _MoreDetailRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.inkPrimary,
    required this.inkMuted,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 15, color: const Color(0xFF0D9488)),
        const SizedBox(width: 8),
        Text(
          '$label:',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: inkMuted,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: inkPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
