import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/member_avatar.dart';
import '../../../data/repositories/expense_repository.dart';
import '../../../data/services/local_storage_service.dart';
import '../../../domain/models/payment_verification_request.dart';
import '../../../domain/services/notification_service.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../viewmodels/trip_detail_viewmodel.dart';
import '../trip/widgets/trip_payments_tab.dart';
import 'widgets/verification_locked_cartoon.dart';

/// Premium dedicated full-screen modal / bottom sheet for verifying and acknowledging payments.
/// Designed specifically for Kith's financial trustworthiness.
class PaymentVerificationView extends StatefulWidget {
  final PaymentVerificationRequest request;
  final VoidCallback? onVerified;

  const PaymentVerificationView({
    super.key,
    required this.request,
    this.onVerified,
  });

  static final Set<String> _activePaymentDialogIds = <String>{};
  static final Set<String> _handledPaymentEventIds = <String>{};
  static final Map<String, String> _handledPaymentStatuses = <String, String>{};

  static bool isResolvedStatus(String? status) {
    return isConfirmedPaidStatus(status) || isNotReceivedDisputedStatus(status);
  }

  static bool isConfirmedPaidStatus(String? status) {
    final s = status?.toLowerCase().trim() ?? '';
    return s == 'confirmed' ||
        s == 'settled' ||
        s == 'paid' ||
        s == 'confirmed_received';
  }

  static bool isNotReceivedDisputedStatus(String? status) {
    final s = status?.toLowerCase().trim() ?? '';
    return s == 'rejected' ||
        s == 'disputed' ||
        s == 'not_received' ||
        s == 'not_received_disputed';
  }

  static Set<String> _canonicalIds(PaymentVerificationRequest req) {
    final ids = <String>{};
    final id = req.id.trim();
    final sid = req.settlementId.trim();
    if (id.isNotEmpty) ids.add(id);
    if (sid.isNotEmpty) {
      ids.add(sid);
      ids.add('pvr_$sid');
    }
    if (id.startsWith('pvr_') && id.length > 4) {
      ids.add(id.substring(4));
    }
    return ids;
  }

  static void markResolvedInCache(
    PaymentVerificationRequest req, {
    String status = 'confirmed',
  }) {
    final normalized = isNotReceivedDisputedStatus(status) ? 'disputed' : 'confirmed';
    for (final id in _canonicalIds(req)) {
      _handledPaymentEventIds.add(id);
      _handledPaymentStatuses[id] = normalized;
    }
  }

  static void markResolvedByIds({
    required String settlementId,
    String? verificationId,
    String status = 'confirmed',
  }) {
    final normalized = isNotReceivedDisputedStatus(status) ? 'disputed' : 'confirmed';
    final ids = <String>{};
    if (settlementId.trim().isNotEmpty) {
      final sid = settlementId.trim();
      ids.add(sid);
      ids.add('pvr_$sid');
    }
    if (verificationId != null && verificationId.trim().isNotEmpty) {
      final vid = verificationId.trim();
      ids.add(vid);
      if (vid.startsWith('pvr_') && vid.length > 4) {
        ids.add(vid.substring(4));
      }
    }
    for (final id in ids) {
      _handledPaymentEventIds.add(id);
      _handledPaymentStatuses[id] = normalized;
    }
  }

  static String? _cachedStatusForIds(Set<String> ids) {
    for (final id in ids) {
      final status = _handledPaymentStatuses[id];
      if (status != null) return status;
    }
    return null;
  }

  @visibleForTesting
  static void resetGuardsForTesting() {
    _activePaymentDialogIds.clear();
    _handledPaymentEventIds.clear();
    _handledPaymentStatuses.clear();
  }

  static PaymentVerificationRequest resolveLatestRequest(
    BuildContext context,
    PaymentVerificationRequest fallback,
  ) {
    try {
      final storage = Provider.of<LocalStorageService?>(context, listen: false);
      if (storage == null) return fallback;
      final saved = storage.getSavedPaymentVerifications();
      final ids = _canonicalIds(fallback);
      for (final raw in saved) {
        final rId = raw['id']?.toString().trim() ?? '';
        final rSid = raw['settlementId']?.toString().trim() ?? '';
        if (ids.contains(rId) || ids.contains(rSid)) {
          final latest = PaymentVerificationRequest.fromJson(raw);
          if (isResolvedStatus(latest.status) || !isResolvedStatus(fallback.status)) {
            return latest;
          }
        }
      }
      if (fallback.tripId.isNotEmpty && fallback.settlementId.isNotEmpty) {
        final settlements = storage.getSavedTripSettlements(fallback.tripId);
        for (final s in settlements) {
          if (s['id']?.toString() == fallback.settlementId) {
            final st = s['status']?.toString();
            final sProof = (s['proofImageUrl'] ??
                    s['proofUrl'] ??
                    s['proofLocalPath'])
                ?.toString();
            if (isConfirmedPaidStatus(st)) {
              return fallback.copyWith(
                status: 'confirmed',
                proofImageUrl: (sProof != null && sProof.isNotEmpty)
                    ? sProof
                    : fallback.proofImageUrl,
              );
            }
            if (isNotReceivedDisputedStatus(st)) {
              return fallback.copyWith(
                status: 'not_received',
                proofImageUrl: (sProof != null && sProof.isNotEmpty)
                    ? sProof
                    : fallback.proofImageUrl,
              );
            }
          }
        }
      }
    } catch (_) {}
    return fallback;
  }

  static Future<bool?> show(
    BuildContext context, {
    required PaymentVerificationRequest request,
    VoidCallback? onVerified,
    bool allowReadOnlyIfResolved = false,
  }) async {
    final effectiveRequest = resolveLatestRequest(context, request);
    final ids = _canonicalIds(effectiveRequest);

    // 1. Prevent duplicate stacked dialogs for the same payment/settlement.
    if (_activePaymentDialogIds.any(ids.contains)) {
      return null;
    }

    // 2. For automatic background/WebSocket triggers, skip already-resolved payments.
    final alreadyHandled =
        _handledPaymentEventIds.any(ids.contains) ||
        isResolvedStatus(effectiveRequest.status);
    if (alreadyHandled && !allowReadOnlyIfResolved) {
      return null;
    }

    final cachedStatus = _cachedStatusForIds(ids);
    final displayRequest =
        (_handledPaymentEventIds.any(ids.contains) &&
            !isResolvedStatus(effectiveRequest.status))
        ? effectiveRequest.copyWith(status: cachedStatus ?? 'confirmed')
        : effectiveRequest;

    _activePaymentDialogIds.addAll(ids);
    try {
      return await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        enableDrag: true,
        builder: (ctx) => PaymentVerificationView(
          request: displayRequest,
          onVerified: onVerified,
        ),
      );
    } finally {
      _activePaymentDialogIds.removeAll(ids);
    }
  }

  @override
  State<PaymentVerificationView> createState() => _PaymentVerificationViewState();
}

class _PaymentVerificationViewState extends State<PaymentVerificationView> {
  bool _isProcessing = false;
  String? _errorMessage;
  String? _localResolvedStatus;
  String? _resolvedProofUrl;

  @override
  void initState() {
    super.initState();
    final latest = PaymentVerificationView.resolveLatestRequest(
      context,
      widget.request,
    );
    if (PaymentVerificationView.isResolvedStatus(latest.status)) {
      _localResolvedStatus = latest.status;
    }
    _resolvedProofUrl = latest.proofImageUrl ?? widget.request.proofImageUrl;
  }

  String get _effectiveStatus => _localResolvedStatus ?? widget.request.status;

  String? get _effectiveProofUrl =>
      _resolvedProofUrl ?? widget.request.proofImageUrl;

  bool get _isAlreadyConfirmed =>
      PaymentVerificationView.isConfirmedPaidStatus(_effectiveStatus);

  bool get _isDisputed =>
      PaymentVerificationView.isNotReceivedDisputedStatus(_effectiveStatus);

  bool get _isAlreadyResolved => _isAlreadyConfirmed || _isDisputed;

  bool get _hasProof =>
      (_effectiveProofUrl != null && _effectiveProofUrl!.isNotEmpty) ||
      (widget.request.transactionRef != null && widget.request.transactionRef!.isNotEmpty) ||
      (widget.request.proofNote != null && widget.request.proofNote!.isNotEmpty);

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return 'Recently';
    return DateFormat('d MMM · h:mm a').format(dt);
  }

  Future<void> _handleConfirmReceived() async {
    if (_isProcessing || _isAlreadyResolved) return;
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });
    HapticHelper.success();

    final expenseRepo = context.read<ExpenseRepository>();
    final notifService = context.read<NotificationService>();
    final tripDetailVm = Provider.of<TripDetailViewModel?>(context, listen: false);
    final authVm = Provider.of<AuthViewModel?>(context, listen: false);
    final currentUserId = authVm?.currentUser?.id ?? '';

    try {
      await expenseRepo.confirmSettlementVerification(
        tripId: widget.request.tripId,
        verificationId: widget.request.id,
        settlementId: widget.request.settlementId,
        receiverName: widget.request.receiverName,
        payerName: widget.request.payerName,
        amountInPaise: widget.request.amountInPaise,
      );

      // Notify Payer
      await notifService.notifyPaymentConfirmed(
        tripName: widget.request.tripName,
        payerName: widget.request.payerName,
        receiverName: widget.request.receiverName,
        amountInPaise: widget.request.amountInPaise,
        tripId: widget.request.tripId,
      );

      PaymentVerificationView.markResolvedInCache(
        widget.request,
        status: 'confirmed',
      );

      if (tripDetailVm != null && tripDetailVm.trip?.id == widget.request.tripId) {
        await tripDetailVm.refresh(currentUserId);
      }

      if (mounted) {
        _localResolvedStatus = 'confirmed';
        Navigator.pop(context, true);
        widget.onVerified?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Payment of ${CurrencyFormatter.formatPaise(widget.request.amountInPaise, currencyCode: 'INR')} confirmed and settled ✓',
            ),
            backgroundColor: AppColors.positiveGreenLight,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final latest = PaymentVerificationView.resolveLatestRequest(context, widget.request);
        if (PaymentVerificationView.isResolvedStatus(latest.status)) {
          setState(() {
            _isProcessing = false;
            _localResolvedStatus = latest.status;
            _errorMessage = null;
          });
          return;
        }
        setState(() {
          _isProcessing = false;
          _errorMessage = 'Unable to confirm payment. Please check your connection and try again.';
        });
      }
    }
  }

  Future<void> _handleDisputeNotReceived() async {
    final latest = PaymentVerificationView.resolveLatestRequest(context, widget.request);
    if (_isProcessing ||
        _isAlreadyResolved ||
        PaymentVerificationView.isResolvedStatus(latest.status) ||
        PaymentVerificationView._handledPaymentEventIds
            .any(PaymentVerificationView._canonicalIds(widget.request).contains)) {
      if (mounted) {
        setState(() {
          _localResolvedStatus = PaymentVerificationView.isResolvedStatus(latest.status)
              ? latest.status
              : _effectiveStatus;
          _errorMessage = null;
        });
      }
      return;
    }

    if (!mounted) return;

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });
    HapticHelper.heavy();

    final expenseRepo = context.read<ExpenseRepository>();
    final notifService = context.read<NotificationService>();
    final tripDetailVm = Provider.of<TripDetailViewModel?>(context, listen: false);
    final authVm = Provider.of<AuthViewModel?>(context, listen: false);
    final currentUserId = authVm?.currentUser?.id ?? '';

    try {
      await expenseRepo.disputeSettlementVerification(
        tripId: widget.request.tripId,
        verificationId: widget.request.id,
        settlementId: widget.request.settlementId,
        receiverName: widget.request.receiverName,
        payerName: widget.request.payerName,
        amountInPaise: widget.request.amountInPaise,
        reason: 'Marked not received by receiver',
      );

      // Notify Payer
      await notifService.notifyPaymentDisputed(
        tripName: widget.request.tripName,
        payerName: widget.request.payerName,
        receiverName: widget.request.receiverName,
        amountInPaise: widget.request.amountInPaise,
        tripId: widget.request.tripId,
      );

      PaymentVerificationView.markResolvedInCache(
        widget.request,
        status: 'disputed',
      );

      if (tripDetailVm != null && tripDetailVm.trip?.id == widget.request.tripId) {
        await tripDetailVm.refresh(currentUserId);
      }

      if (mounted) {
        _localResolvedStatus = 'disputed';
        Navigator.pop(context, false);
        widget.onVerified?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${widget.request.payerName} has been notified that the payment was not received.',
            ),
            backgroundColor: AppColors.amberAccent,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final latest = PaymentVerificationView.resolveLatestRequest(context, widget.request);
        if (PaymentVerificationView.isResolvedStatus(latest.status)) {
          setState(() {
            _isProcessing = false;
            _localResolvedStatus = latest.status;
            _errorMessage = null;
          });
          return;
        }
        setState(() {
          _isProcessing = false;
          _errorMessage = 'Unable to report issue. Please try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final formattedAmount =
        CurrencyFormatter.formatPaise(widget.request.amountInPaise, currencyCode: 'INR');

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.92,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131720) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 30,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle Bar
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Badge Header
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: _isAlreadyConfirmed
                            ? AppColors.positiveGreenLight.withValues(alpha: 0.12)
                            : _isDisputed
                                ? AppColors.negativeRedLight.withValues(alpha: 0.12)
                                : AppColors.emeraldLight.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isAlreadyConfirmed
                                ? Icons.check_circle_rounded
                                : _isDisputed
                                    ? Icons.warning_amber_rounded
                                    : Icons.verified_user_rounded,
                            size: 16,
                            color: _isAlreadyConfirmed
                                ? AppColors.positiveGreenLight
                                : _isDisputed
                                    ? AppColors.negativeRedLight
                                    : AppColors.emeraldLight,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _isAlreadyConfirmed
                                ? 'PAYMENT CONFIRMED'
                                : _isDisputed
                                    ? 'PAYMENT DISPUTED'
                                    : 'PAYMENT VERIFICATION',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.1,
                              color: _isAlreadyConfirmed
                                  ? AppColors.positiveGreenLight
                                  : _isDisputed
                                      ? AppColors.negativeRedLight
                                      : AppColors.emeraldLight,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Payer Subtitle
                    Text(
                      '${widget.request.payerName} says they paid you',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: isDark ? Colors.white70 : Colors.black54,
                      ),
                    ),

                    const SizedBox(height: 8),

                    // Giant Focal Amount
                    Text(
                      formattedAmount,
                      style: TextStyle(
                        fontSize: 44,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.2,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),

                    // Trip Context Pill
                    if (widget.request.tripName.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.flight_takeoff_rounded, size: 14, color: AppColors.emeraldLight),
                            const SizedBox(width: 6),
                            Text(
                              widget.request.tripName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 24),

                    // Stale / Already Confirmed Banner
                    if (_isAlreadyConfirmed) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.positiveGreenLight.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.positiveGreenLight.withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle_rounded, color: AppColors.positiveGreenLight, size: 24),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Payment Already Confirmed',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14,
                                      color: AppColors.positiveGreenLight,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'This settlement is completed and settled.',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark ? Colors.white70 : Colors.black54,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],

                    // Financial Details Card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E2430) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Column(
                        children: [
                          _buildDetailRow(
                            icon: Icons.person_outline_rounded,
                            label: 'Paid by',
                            valueWidget: Row(
                              children: [
                                MemberAvatar(name: widget.request.payerName, size: 22),
                                const SizedBox(width: 8),
                                Text(
                                  widget.request.payerName,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                    color: isDark ? Colors.white : Colors.black87,
                                  ),
                                ),
                              ],
                            ),
                            isDark: isDark,
                          ),
                          const Divider(height: 20),
                          _buildDetailRow(
                            icon: Icons.person_rounded,
                            label: 'Paid to',
                            valueWidget: Row(
                              children: [
                                MemberAvatar(name: widget.request.receiverName, size: 22),
                                const SizedBox(width: 8),
                                Text(
                                  '${widget.request.receiverName} (You)',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                    color: isDark ? Colors.white : Colors.black87,
                                  ),
                                ),
                              ],
                            ),
                            isDark: isDark,
                          ),
                          const Divider(height: 20),
                          _buildDetailRow(
                            icon: Icons.schedule_rounded,
                            label: 'Marked paid',
                            value: _formatTimestamp(widget.request.markedAt),
                            isDark: isDark,
                          ),
                          if (widget.request.paymentReference != null &&
                              widget.request.paymentReference!.isNotEmpty) ...[
                            const Divider(height: 20),
                            _buildDetailRow(
                              icon: Icons.receipt_long_rounded,
                              label: 'Reference / UTR',
                              value: widget.request.paymentReference!,
                              isDark: isDark,
                              isMonospace: true,
                            ),
                          ],
                          if (widget.request.recipientUpiId != null &&
                              widget.request.recipientUpiId!.isNotEmpty) ...[
                            const Divider(height: 20),
                            _buildDetailRow(
                              icon: Icons.account_balance_wallet_outlined,
                              label: 'UPI ID',
                              value: widget.request.recipientUpiId!,
                              isDark: isDark,
                            ),
                          ],
                        ],
                      ),
                    ),

                    // Payment Proof Section (if attached)
                    if (_hasProof) ...[
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E2430) : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: AppColors.emeraldLight.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.attachment_rounded, size: 18, color: AppColors.emeraldLight),
                                const SizedBox(width: 8),
                                const Expanded(
                                  child: Text(
                                    'PAYMENT PROOF ATTACHED',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                      letterSpacing: 0.8,
                                      color: AppColors.emeraldLight,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (_effectiveProofUrl != null &&
                                    _effectiveProofUrl!.isNotEmpty)
                                  GestureDetector(
                                    key: const Key('verification_view_proof_btn'),
                                    onTap: () => showPaymentProofViewer(
                                      context,
                                      proofImageUrl: _effectiveProofUrl!,
                                      title: '${widget.request.payerName} paid $formattedAmount',
                                      subtitle: widget.request.transactionRef,
                                    ),
                                    child: const Text(
                                      'View Proof',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                        color: Color(0xFF0D9488),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            if (widget.request.proofNote != null &&
                                widget.request.proofNote!.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                '"${widget.request.proofNote}"',
                                style: TextStyle(
                                  fontStyle: FontStyle.italic,
                                  fontSize: 13,
                                  color: isDark ? Colors.white70 : Colors.black87,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    if (_errorMessage != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.negativeRedLight.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: AppColors.negativeRedLight, fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],

                    const SizedBox(height: 28),

                    // Action Buttons (Rule 21, 23)
                    if (!_isAlreadyResolved) ...[
                      Text(
                        'Did you receive this payment?',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Primary CTA: I Received It
                      AppButton(
                        text: 'I RECEIVED IT',
                        icon: Icons.check_circle_outline_rounded,
                        variant: AppButtonVariant.primary,
                        isFullWidth: true,
                        isLoading: _isProcessing,
                        onPressed: _handleConfirmReceived,
                      ),

                      const SizedBox(height: 12),

                      // Secondary CTA: I Didn't Receive It
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: isDark ? Colors.white70 : Colors.black54,
                            side: BorderSide(
                              color: isDark ? Colors.white24 : Colors.black12,
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.close_rounded, size: 18),
                          label: const Text(
                            "I DIDN'T RECEIVE IT",
                            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                          ),
                          onPressed: _isProcessing ? null : _handleDisputeNotReceived,
                        ),
                      ),
                    ] else ...[
                      Container(
                        key: ValueKey(
                          _isAlreadyConfirmed
                              ? 'already_marked_paid_card'
                              : 'already_marked_not_received_card',
                        ),
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF0F172A) : Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: _isAlreadyConfirmed
                                ? const Color(0xFF16A34A).withValues(alpha: 0.35)
                                : const Color(0xFFDC2626).withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          children: [
                            VerificationLockedCartoon(
                              isConfirmed: _isAlreadyConfirmed,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _isAlreadyConfirmed
                                  ? 'Already Marked as Received ✓'
                                  : 'Already Marked as Not Received',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: _isAlreadyConfirmed
                                    ? const Color(0xFF16A34A)
                                    : const Color(0xFFDC2626),
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'You already marked this payment. Once verified, this status cannot be changed.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.45,
                                color: isDark
                                    ? AppColors.darkTextSecondary
                                    : const Color(0xFF475569),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${widget.request.payerName} • $formattedAmount • ${_formatTimestamp(widget.request.respondedAt ?? widget.request.markedAt)}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white54 : const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_effectiveProofUrl != null &&
                          _effectiveProofUrl!.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            key: const Key('locked_view_proof_button'),
                            onPressed: () => showPaymentProofViewer(
                              context,
                              proofImageUrl: _effectiveProofUrl!,
                              title: '${widget.request.payerName} paid $formattedAmount',
                              subtitle: widget.request.transactionRef,
                            ),
                            icon: const Icon(Icons.image_outlined, size: 18),
                            label: const Text('View Proof'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF0D9488),
                              side: const BorderSide(color: Color(0xFF99F6E4)),
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(vertical: 13),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          key: const Key('payment_verification_done_button'),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0D9488),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: () => Navigator.pop(context),
                          child: const Text(
                            'Close',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRow({
    required IconData icon,
    required String label,
    String? value,
    Widget? valueWidget,
    required bool isDark,
    bool isMonospace = false,
  }) {
    return Row(
      children: [
        Icon(icon, size: 18, color: isDark ? Colors.white38 : Colors.black38),
        const SizedBox(width: 10),
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white54 : Colors.black54,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: valueWidget ??
                (value != null
                    ? Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          fontFamily: isMonospace ? 'monospace' : null,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      )
                    : const SizedBox.shrink()),
          ),
        ),
      ],
    );
  }
}
