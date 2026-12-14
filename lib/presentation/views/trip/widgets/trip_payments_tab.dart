import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/design_system/kith_motion.dart';
import '../../../../core/payment/payment_models.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../../domain/models/settlement_transaction.dart';
import '../../../../domain/models/trip.dart';
import '../../../../domain/models/trip_member.dart';

/// Crisp 1-time confirmation modal shown to the payer right after marking a payment as paid.
Future<void> showPaymentSentConfirmationSheet(
  BuildContext context, {
  required String formattedAmount,
  required String receiverName,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => Dialog(
      key: const ValueKey('payment_sent_confirmation_dialog'),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.6, end: 1.0),
              duration: const Duration(milliseconds: 360),
              curve: Curves.elasticOut,
              builder: (context, scale, child) => Transform.scale(
                scale: scale,
                child: child,
              ),
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check_circle_rounded,
                  color: Color(0xFF16A34A),
                  size: 38,
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Payment Sent!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '$formattedAmount marked as sent to $receiverName • Waiting for $receiverName to confirm',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('payment_sent_done_btn'),
                onPressed: () => Navigator.of(ctx).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0D9488),
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                child: const Text(
                  'Done',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Full-screen viewer for a payment proof screenshot (file path, data URI, or network URL).
Future<void> showPaymentProofViewer(
  BuildContext context, {
  required String proofImageUrl,
  String? title,
  String? subtitle,
}) {
  Widget imageWidget;
  if (proofImageUrl.startsWith('data:image')) {
    try {
      final commaIdx = proofImageUrl.indexOf(',');
      final bytes = commaIdx != -1
          ? base64Decode(proofImageUrl.substring(commaIdx + 1))
          : base64Decode(proofImageUrl);
      imageWidget = Image.memory(
        bytes,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const _ProofFallbackPlaceholder(),
      );
    } catch (_) {
      imageWidget = const _ProofFallbackPlaceholder();
    }
  } else if (proofImageUrl.startsWith('http://') ||
      proofImageUrl.startsWith('https://')) {
    imageWidget = Image.network(
      proofImageUrl,
      fit: BoxFit.contain,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return const SizedBox(
          width: 260,
          height: 240,
          child: Center(
            child: KithSkeletonLoader(
              width: 220,
              height: 200,
              borderRadius: BorderRadius.all(Radius.circular(16)),
            ),
          ),
        );
      },
      errorBuilder: (_, _, _) => const _ProofFallbackPlaceholder(),
    );
  } else {
    final file = File(proofImageUrl);
    imageWidget = file.existsSync()
        ? Image.file(
            file,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const _ProofFallbackPlaceholder(),
          )
        : const _ProofFallbackPlaceholder();
  }

  return showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: const Color(0xFF0F172A),
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                const Icon(
                  Icons.verified_user_outlined,
                  color: Color(0xFF0D9488),
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title ?? 'Payment Proof Screenshot',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (subtitle != null && subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: InteractiveViewer(child: imageWidget),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ProofFallbackPlaceholder extends StatelessWidget {
  const _ProofFallbackPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 180,
      width: double.infinity,
      color: const Color(0xFF1E293B),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.receipt_long_rounded, color: Color(0xFF94A3B8), size: 36),
          SizedBox(height: 8),
          Text(
            'Payment proof attached',
            style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 13),
          ),
        ],
      ),
    );
  }
}

/// Result returned by [MarkPaidProofSheet].
class MarkPaidSubmission {
  final int amountInPaise;
  final String? transactionRef;
  final String? note;
  final String? proofImagePath;

  const MarkPaidSubmission({
    required this.amountInPaise,
    this.transactionRef,
    this.note,
    this.proofImagePath,
  });
}

/// Compact bottom sheet to mark a payment as paid or update proof screenshot.
class MarkPaidProofSheet extends StatefulWidget {
  final String receiverName;
  final int defaultAmountInPaise;
  final String currencyCode;
  final bool isProofUpdateOnly;
  final Future<String?> Function()? onPickProofImage;

  const MarkPaidProofSheet({
    super.key,
    required this.receiverName,
    required this.defaultAmountInPaise,
    required this.currencyCode,
    this.isProofUpdateOnly = false,
    this.onPickProofImage,
  });

  static Future<MarkPaidSubmission?> show(
    BuildContext context, {
    required String receiverName,
    required int defaultAmountInPaise,
    required String currencyCode,
    bool isProofUpdateOnly = false,
    Future<String?> Function()? onPickProofImage,
  }) {
    return showModalBottomSheet<MarkPaidSubmission>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MarkPaidProofSheet(
        receiverName: receiverName,
        defaultAmountInPaise: defaultAmountInPaise,
        currencyCode: currencyCode,
        isProofUpdateOnly: isProofUpdateOnly,
        onPickProofImage: onPickProofImage,
      ),
    );
  }

  @override
  State<MarkPaidProofSheet> createState() => _MarkPaidProofSheetState();
}

class _MarkPaidProofSheetState extends State<MarkPaidProofSheet> {
  late final TextEditingController _amountCtrl;
  final _refCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  String? _proofPath;
  String? _error;

  @override
  void initState() {
    super.initState();
    _amountCtrl = TextEditingController(
      text: (widget.defaultAmountInPaise / 100.0).toStringAsFixed(2),
    );
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _refCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickProof() async {
    if (widget.onPickProofImage != null) {
      final path = await widget.onPickProofImage!();
      if (mounted && path != null && path.isNotEmpty) {
        setState(() => _proofPath = path);
      }
      return;
    }
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 80,
      );
      if (mounted && picked != null) {
        setState(() => _proofPath = picked.path);
      }
    } catch (_) {}
  }

  void _submit() {
    int paise = widget.defaultAmountInPaise;
    if (!widget.isProofUpdateOnly) {
      final parsed = double.tryParse(_amountCtrl.text.trim());
      if (parsed == null || parsed <= 0) {
        setState(() => _error = 'Enter a valid amount greater than 0');
        return;
      }
      paise = (parsed * 100).round();
      if (widget.defaultAmountInPaise > 0 &&
          paise > widget.defaultAmountInPaise) {
        final maxStr = CurrencyFormatter.formatPaise(
          widget.defaultAmountInPaise,
          currencyCode: widget.currencyCode,
        );
        setState(() => _error = 'Amount cannot exceed $maxStr owed');
        return;
      }
    }
    Navigator.of(context).pop(
      MarkPaidSubmission(
        amountInPaise: paise,
        transactionRef: _refCtrl.text.trim().isEmpty ? null : _refCtrl.text.trim(),
        note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
        proofImagePath: _proofPath,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    const slateInk = Color(0xFF0F172A);
    const oceanTeal = Color(0xFF0D9488);
    const borderColor = Color(0xFFE2E8F0);

    return Container(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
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
                color: borderColor,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            widget.isProofUpdateOnly
                ? 'Attach Payment Proof'
                : 'Mark Paid to ${widget.receiverName}',
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: slateInk,
            ),
          ),
          const SizedBox(height: 14),
          if (!widget.isProofUpdateOnly) ...[
            TextField(
              key: const ValueKey('mark_paid_amount_field'),
              controller: _amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Amount (${widget.currencyCode})',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                errorText: _error,
              ),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            key: const ValueKey('mark_paid_ref_field'),
            controller: _refCtrl,
            decoration: InputDecoration(
              labelText: 'UPI Ref / Note (optional)',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('mark_paid_attach_proof_btn'),
            onPressed: _pickProof,
            icon: Icon(
              _proofPath != null
                  ? Icons.check_circle_rounded
                  : Icons.add_photo_alternate_outlined,
              color: _proofPath != null ? const Color(0xFF16A34A) : oceanTeal,
            ),
            label: Text(
              _proofPath != null
                  ? 'Screenshot Proof Attached'
                  : 'Attach Payment Screenshot Proof',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: slateInk,
              side: BorderSide(
                color: _proofPath != null ? const Color(0xFF16A34A) : borderColor,
              ),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('mark_paid_confirm_btn'),
            onPressed: _submit,
            style: FilledButton.styleFrom(
              backgroundColor: oceanTeal,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
            ),
            child: Text(
              widget.isProofUpdateOnly ? 'Submit Proof' : 'Confirm Mark Paid',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

/// Strictly actionable Payments tab (Inbox Zero style).
///
/// Shows ONLY:
/// 1. Incoming verification cards (`[Member] paid you ₹X`)
/// 2. Outgoing pending/disputed cards (`Sent ₹X to [Member] • Awaiting confirmation`)
/// 3. Payable action cards (`You owe [Member] ₹X`)
/// 4. Celebratory empty state (`All payments settled • Inbox zero`)
class TripPaymentsTab extends StatefulWidget {
  final Trip trip;
  final String currentUserId;
  final List<SettlementTransaction> simplifiedSettlements;
  final List<SettlementTransaction> inFlightSettlements;
  final Future<void> Function(SettlementTransaction payable) onPayViaUpi;
  final Future<void> Function(
    SettlementTransaction payable,
    MarkPaidSubmission submission,
  ) onMarkPaid;
  final Future<void> Function(SettlementTransaction settlement) onConfirmReceived;
  final Future<void> Function(SettlementTransaction settlement) onMarkNotReceived;
  final Future<void> Function(
    SettlementTransaction settlement,
    MarkPaidSubmission submission,
  ) onSubmitProof;
  final Future<void> Function(SettlementTransaction settlement)? onResendAlert;
  final DateTime Function()? nowProvider;
  final Future<String?> Function()? onPickProofImage;

  const TripPaymentsTab({
    super.key,
    required this.trip,
    required this.currentUserId,
    required this.simplifiedSettlements,
    required this.inFlightSettlements,
    required this.onPayViaUpi,
    required this.onMarkPaid,
    required this.onConfirmReceived,
    required this.onMarkNotReceived,
    required this.onSubmitProof,
    this.onResendAlert,
    this.nowProvider,
    this.onPickProofImage,
  });

  /// Returns the count of pending verification items (`PENDING_CONFIRMATION`)
  /// for badge display. Unpaid `You Owe` balances belong exclusively to `Settle Up`.
  static int countActionableItems({
    required Trip trip,
    required String currentUserId,
    required List<SettlementTransaction> simplifiedSettlements,
    required List<SettlementTransaction> inFlightSettlements,
  }) {
    final myMemberIds = trip.members
        .where((m) => m.userId == currentUserId || m.id == currentUserId)
        .map((m) => m.id)
        .toSet();
    if (currentUserId.isNotEmpty) {
      myMemberIds.add(currentUserId);
    }

    final activeInFlight = inFlightSettlements.where((s) {
      if (s.isSettled ||
          s.status == PaymentStatus.confirmed ||
          s.status == PaymentStatus.paid ||
          s.status == PaymentStatus.disputed) {
        return false;
      }
      return myMemberIds.contains(s.fromMemberId) ||
          myMemberIds.contains(s.toMemberId);
    }).toList();

    return activeInFlight.length;
  }

  @override
  State<TripPaymentsTab> createState() => _TripPaymentsTabState();
}

class _TripPaymentsTabState extends State<TripPaymentsTab> {
  final Set<String> _busyKeys = {};

  Future<void> _runLocked(String key, Future<void> Function() action) async {
    if (_busyKeys.contains(key)) return;
    setState(() => _busyKeys.add(key));
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _busyKeys.remove(key));
      }
    }
  }

  TripMember? _findMember(String memberId) {
    return widget.trip.members.where((m) => m.id == memberId).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final myMemberIds = widget.trip.members
        .where(
          (m) => m.userId == widget.currentUserId || m.id == widget.currentUserId,
        )
        .map((m) => m.id)
        .toSet();
    if (widget.currentUserId.isNotEmpty) {
      myMemberIds.add(widget.currentUserId);
    }

    final activeInFlight = widget.inFlightSettlements.where((s) {
      if (s.isSettled ||
          s.status == PaymentStatus.confirmed ||
          s.status == PaymentStatus.paid ||
          s.status == PaymentStatus.disputed) {
        return false;
      }
      return myMemberIds.contains(s.fromMemberId) ||
          myMemberIds.contains(s.toMemberId);
    }).toList();

    final incoming = activeInFlight
        .where((s) => myMemberIds.contains(s.toMemberId))
        .toList();
    final outgoingPending = activeInFlight
        .where((s) => myMemberIds.contains(s.fromMemberId))
        .toList();

    if (incoming.isEmpty && outgoingPending.isEmpty) {
      return _buildInboxZeroCard();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (incoming.isNotEmpty) ...[
          _sectionHeader('Verify Incoming Payments'),
          const SizedBox(height: 8),
          ...incoming.map((s) => _buildIncomingCard(context, s)),
          if (outgoingPending.isNotEmpty) const SizedBox(height: 16),
        ],
        if (outgoingPending.isNotEmpty) ...[
          _sectionHeader('Awaiting Confirmation'),
          const SizedBox(height: 8),
          ...outgoingPending.map((s) => _buildOutgoingPendingCard(context, s)),
        ],
      ],
    );
  }

  Widget _sectionHeader(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w800,
        color: Color(0xFF475569),
        letterSpacing: 0.2,
      ),
    );
  }

  Widget _buildIncomingCard(BuildContext context, SettlementTransaction s) {
    final payer = _findMember(s.fromMemberId);
    final payerName = payer?.displayName ?? s.payerName ?? 'Member';
    final formatted = CurrencyFormatter.formatPaise(
      s.amountInPaise,
      currencyCode: widget.trip.currencyCode,
    );
    final isDisputed =
        s.status == PaymentStatus.disputed ||
        s.status == PaymentStatus.notReceived;
    final hasProof = s.proofImageUrl != null && s.proofImageUrl!.isNotEmpty;
    final busyKey = 'incoming_${s.id ?? s.fromMemberId}';
    final isBusy = _busyKeys.contains(busyKey);

    return Container(
      key: ValueKey('incoming_card_${s.id ?? s.fromMemberId}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDisputed ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$payerName paid you',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatted,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF16A34A),
                ),
              ),
            ],
          ),
          if (isDisputed) ...[
            const SizedBox(height: 6),
            const Text(
              'Marked Not Received • Waiting for proof re-check',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFFDC2626),
              ),
            ),
          ],
          if (hasProof) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: TactilePressable(
                key: ValueKey('view_proof_btn_${s.id ?? s.fromMemberId}'),
                onTap: () => showPaymentProofViewer(
                  context,
                  proofImageUrl: s.proofImageUrl!,
                  title: '$payerName paid $formatted',
                  subtitle: s.transactionRef,
                ),
                child: IgnorePointer(
                  child: OutlinedButton.icon(
                    onPressed: () {},
                    icon: const Icon(Icons.image_outlined, size: 16),
                    label: const Text('View Proof'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF0D9488),
                      side: const BorderSide(color: Color(0xFF99F6E4)),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final receivedBtn = TactilePressable(
                key: ValueKey('received_btn_${s.id ?? s.fromMemberId}'),
                enabled: !isBusy,
                onTap: isBusy
                    ? null
                    : () => _runLocked(
                          busyKey,
                          () => widget.onConfirmReceived(s),
                        ),
                child: IgnorePointer(
                  child: FilledButton(
                    onPressed: isBusy ? null : () {},
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 11),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Received ✓',
                        maxLines: 1,
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              );

              final notReceivedBtn = TactilePressable(
                key: ValueKey('not_received_btn_${s.id ?? s.fromMemberId}'),
                enabled: !(isDisputed || isBusy),
                onTap: (isDisputed || isBusy)
                    ? null
                    : () => _runLocked(
                          busyKey,
                          () => widget.onMarkNotReceived(s),
                        ),
                child: IgnorePointer(
                  child: OutlinedButton(
                    onPressed: (isDisputed || isBusy) ? null : () {},
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFDC2626),
                      side: const BorderSide(color: Color(0xFFFCA5A5)),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 11),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Not Received',
                        maxLines: 1,
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              );

              if (constraints.maxWidth < 290) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    receivedBtn,
                    const SizedBox(height: 8),
                    notReceivedBtn,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: receivedBtn),
                  const SizedBox(width: 8),
                  Expanded(child: notReceivedBtn),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildOutgoingPendingCard(BuildContext context, SettlementTransaction s) {
    final receiver = _findMember(s.toMemberId);
    final receiverName = receiver?.displayName ?? s.recipientName ?? 'Member';
    final formatted = CurrencyFormatter.formatPaise(
      s.amountInPaise,
      currencyCode: widget.trip.currencyCode,
    );
    final busyKey = 'outgoing_${s.id ?? s.toMemberId}';
    final isBusy = _busyKeys.contains(busyKey);
    final isDisputed =
        s.status == PaymentStatus.disputed ||
        s.status == PaymentStatus.notReceived;
    final hasProof = s.proofImageUrl != null && s.proofImageUrl!.isNotEmpty;

    return Container(
      key: ValueKey('outgoing_pending_card_${s.id ?? s.toMemberId}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDisputed ? const Color(0xFFFCA5A5) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Sent $formatted to $receiverName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: isDisputed
                    ? const Color(0xFFDC2626).withValues(alpha: 0.1)
                    : const Color(0xFFD97706).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isDisputed
                      ? const Color(0xFFFCA5A5)
                      : const Color(0xFFFCD34D),
                ),
              ),
              child: Text(
                isDisputed
                    ? 'Marked Not Received • Waiting for proof re-check'
                    : 'Sent $formatted to $receiverName • Waiting for confirmation',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDisputed
                      ? const Color(0xFFDC2626)
                      : const Color(0xFFD97706),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (hasProof)
                OutlinedButton.icon(
                  key: ValueKey('outgoing_view_proof_${s.id ?? s.toMemberId}'),
                  onPressed: () => showPaymentProofViewer(
                    context,
                    proofImageUrl: s.proofImageUrl!,
                    title: 'Sent $formatted to $receiverName',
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
              OutlinedButton.icon(
                key: ValueKey('attach_update_proof_${s.id ?? s.toMemberId}'),
                onPressed: isBusy
                    ? null
                    : () => _runLocked(busyKey, () async {
                        final submission = await MarkPaidProofSheet.show(
                          context,
                          receiverName: receiverName,
                          defaultAmountInPaise: s.amountInPaise,
                          currencyCode: widget.trip.currencyCode,
                          isProofUpdateOnly: true,
                          onPickProofImage: widget.onPickProofImage,
                        );
                        if (submission != null) {
                          await widget.onSubmitProof(s, submission);
                        }
                      }),
                icon: const Icon(Icons.upload_file_rounded, size: 16),
                label: Text(hasProof ? 'Update Proof' : 'Attach Proof'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                  shape: const StadiumBorder(),
                ),
              ),
              if (!isDisputed && s.isAwaitingConfirmation)
                Builder(
                  builder: (context) {
                    final now = (widget.nowProvider ?? DateTime.now)();
                    final lastSent = s.lastAlertSentAt ?? s.markedPaidAt;
                    final elapsed = lastSent != null
                        ? now.difference(lastSent)
                        : const Duration(minutes: 10);
                    final cooldownRemaining = 10 - elapsed.inMinutes;
                    if (elapsed < const Duration(minutes: 10)) {
                      final minsLeft = cooldownRemaining < 1 ? 1 : cooldownRemaining;
                      return Container(
                        key: ValueKey('resend_cooldown_${s.id ?? s.toMemberId}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Text(
                          'Alert sent • Resend available in ${minsLeft}m',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      );
                    }
                    return OutlinedButton.icon(
                      key: ValueKey('resend_alert_btn_${s.id ?? s.toMemberId}'),
                      onPressed: isBusy || widget.onResendAlert == null
                          ? null
                          : () => _runLocked(busyKey, () async {
                                await widget.onResendAlert!(s);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Reminder alert sent to $receiverName ✓',
                                      ),
                                    ),
                                  );
                                }
                              }),
                      icon: const Icon(
                        Icons.notifications_active_outlined,
                        size: 16,
                      ),
                      label: const Text('Resend Alert'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0D9488),
                        side: const BorderSide(color: Color(0xFF0D9488)),
                        shape: const StadiumBorder(),
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInboxZeroCard() {
    return Container(
      key: const ValueKey('payments_inbox_zero_card'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: const Color(0xFF16A34A).withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_circle_rounded,
              color: Color(0xFF16A34A),
              size: 28,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'All caught up — no pending payment proofs to verify',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'No dues or pending confirmations right now. Completed payments live in History.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: Color(0xFF64748B),
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
