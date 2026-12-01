import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../core/design_system/motion.dart';
import '../../../core/payment/payment_models.dart';
import '../../../core/payment/payment_service.dart';
import '../../../core/payment/upi_validator.dart';
import '../../../core/widgets/offline_mode_notice_dialog.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/haptic_feedback_helper.dart';
import '../../../core/widgets/kith_components.dart';
import '../../../core/widgets/member_avatar.dart';

/// Modal bottom sheet providing the Pay via UPI + Mark Paid settlement experience.
class UpiPaymentSheet extends StatefulWidget {
  final String payerName;
  final String recipientName;
  final String? initialRecipientUpiId;
  final int amountInPaise;
  final String currencyCode;
  final String tripName;
  final String tripId;
  final String fromMemberId;
  final String toMemberId;
  final PaymentService paymentService;
  final Future<void> Function({
    required String paymentReference,
    required String recipientUpiId,
    required String paymentStatus,
  }) onConfirmSettlement;

  const UpiPaymentSheet({
    super.key,
    this.payerName = 'You',
    required this.recipientName,
    this.initialRecipientUpiId,
    required this.amountInPaise,
    this.currencyCode = 'INR',
    required this.tripName,
    required this.tripId,
    required this.fromMemberId,
    required this.toMemberId,
    required this.paymentService,
    required this.onConfirmSettlement,
  });

  static Future<bool?> show(
    BuildContext context, {
    String payerName = 'You',
    required String recipientName,
    String? initialRecipientUpiId,
    required int amountInPaise,
    String currencyCode = 'INR',
    required String tripName,
    required String tripId,
    required String fromMemberId,
    required String toMemberId,
    required PaymentService paymentService,
    required Future<void> Function({
      required String paymentReference,
      required String recipientUpiId,
      required String paymentStatus,
    }) onConfirmSettlement,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => UpiPaymentSheet(
        payerName: payerName,
        recipientName: recipientName,
        initialRecipientUpiId: initialRecipientUpiId,
        amountInPaise: amountInPaise,
        currencyCode: currencyCode,
        tripName: tripName,
        tripId: tripId,
        fromMemberId: fromMemberId,
        toMemberId: toMemberId,
        paymentService: paymentService,
        onConfirmSettlement: onConfirmSettlement,
      ),
    );
  }

  @override
  State<UpiPaymentSheet> createState() => _UpiPaymentSheetState();
}

class _UpiPaymentSheetState extends State<UpiPaymentSheet> {
  late TextEditingController _upiController;
  late TextEditingController _amountController;
  bool _isEditingAmount = false;
  bool _isEditingUpi = false;
  bool _isInitiated = false;
  bool _isRecording = false;
  bool _showQrCode = false;
  String? _errorMessage;
  String? _activePaymentRef;

  int get _effectiveAmountInPaise {
    final parsed = CurrencyFormatter.parseInputToPaise(_amountController.text);
    if (parsed != null && parsed > 0) return parsed;
    return widget.amountInPaise;
  }

  @override
  void initState() {
    super.initState();
    final defaultVpa = widget.initialRecipientUpiId?.trim() ?? '';
    _upiController = TextEditingController(text: defaultVpa);
    final initialRupees = widget.amountInPaise % 100 == 0
        ? '${widget.amountInPaise ~/ 100}'
        : (widget.amountInPaise / 100.0).toStringAsFixed(2);
    _amountController = TextEditingController(text: initialRupees);
    if (defaultVpa.isEmpty) {
      _isEditingUpi = true;
    }
  }

  @override
  void dispose() {
    _upiController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  String get _dynamicPaymentUri {
    final vpa = _upiController.text.trim();
    final amt = (_effectiveAmountInPaise / 100.0).toStringAsFixed(2);
    final note = Uri.encodeComponent('Settlement for ${widget.tripName}');
    final name = Uri.encodeComponent(widget.recipientName);
    return 'upi://pay?pa=$vpa&pn=$name&am=$amt&cu=${widget.currencyCode}&tn=$note';
  }

  Future<void> _handlePayViaUpi() async {
    final vpa = _upiController.text.trim();
    if (!UpiValidator.isValidUpiId(vpa)) {
      setState(() {
        _errorMessage = 'Please enter a valid UPI ID (e.g. name@bank)';
        _isEditingUpi = true;
      });
      return;
    }

    setState(() {
      _errorMessage = null;
    });

    final request = PaymentService.createSettlementPaymentRequest(
      recipientUpiId: vpa,
      recipientName: widget.recipientName,
      amountInPaise: _effectiveAmountInPaise,
      tripName: widget.tripName,
      tripId: widget.tripId,
      fromMemberId: widget.fromMemberId,
      toMemberId: widget.toMemberId,
    );

    final result = await widget.paymentService.pay(request);

    if (!mounted) return;

    if (result.status == PaymentStatus.initiated || result.status == PaymentStatus.paid) {
      setState(() {
        _isInitiated = true;
        _activePaymentRef = result.transactionReference ?? request.transactionRef;
      });
    } else if (result.status == PaymentStatus.failed) {
      setState(() {
        _errorMessage = result.message;
      });
    }
  }

  Future<void> _handleConfirmPaid({required bool fromUpi}) async {
    if (!mounted) return;
    setState(() => _isRecording = true);
    HapticHelper.success();

    final vpa = _upiController.text.trim();
    final ref = _activePaymentRef ??
        'MANUAL_${DateTime.now().millisecondsSinceEpoch.toRadixString(36).toUpperCase()}';

    try {
      await widget.onConfirmSettlement(
        paymentReference: ref,
        recipientUpiId: vpa.isNotEmpty ? vpa : 'manual_cash',
        paymentStatus: fromUpi ? 'completed' : 'manual_settled',
      );
      if (mounted) {
        await OfflineModeNoticeDialog.showOncePerOfflineSessionIfNeeded(context);
        if (mounted) {
          Navigator.of(context).pop(true);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _errorMessage = 'Failed to record settlement: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final formattedAmount = CurrencyFormatter.formatPaise(
      _effectiveAmountInPaise,
      currencyCode: widget.currencyCode,
    );
    final hasDefaultUpi = widget.initialRecipientUpiId != null &&
        widget.initialRecipientUpiId!.trim().isNotEmpty;
    final inkPrimary = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;
    final inkMuted = isDark ? AppColors.darkTextSecondary : AppColors.inkMuted;
    final pillSurface =
        isDark ? AppColors.darkSurfaceSubtle : AppColors.canvasBackground;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceCard : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 10,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 14,
      ),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Drag Handle
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),

            if (!_isInitiated) ...[
              // ─── STAGE 1: Visual Transfer (Payer -> Recipient) & Editable Amount ───
              Text(
                'Settle Balance',
                style: AppTypography.titleMedium(isDark: isDark),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: pillSurface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MemberAvatar(name: widget.payerName, size: 40),
                              const SizedBox(height: 4),
                              Text(
                                widget.payerName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppColors.rauschPrimary.withValues(alpha: 0.16)
                                  : AppColors.rauschSoftTint,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: const Icon(
                              Icons.arrow_forward_rounded,
                              size: 16,
                              color: AppColors.rauschPrimary,
                            ),
                          ),
                        ),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MemberAvatar(name: widget.recipientName, size: 40),
                              const SizedBox(height: 4),
                              Text(
                                widget.recipientName,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                  color: inkPrimary,
                                ),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${widget.payerName} pay ${widget.recipientName}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: inkMuted,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),

                    // Editable Hero Amount (Clean formatted display + tap-to-edit)
                    if (!_isEditingAmount)
                      GestureDetector(
                        onTap: () {
                          HapticHelper.selection();
                          setState(() => _isEditingAmount = true);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: isDark ? AppColors.darkSurfaceCard : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                formattedAmount,
                                style: TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.7,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: inkPrimary,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                Icons.edit_outlined,
                                size: 15,
                                color: inkMuted,
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            widget.currencyCode == 'INR' ? '₹' : '${widget.currencyCode} ',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              color: inkPrimary,
                            ),
                          ),
                          const SizedBox(width: 4),
                          IntrinsicWidth(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minWidth: 48, maxWidth: 180),
                              child: TextField(
                                controller: _amountController,
                                autofocus: true,
                                keyboardType: const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.7,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: inkPrimary,
                                ),
                                decoration: KithInputDecoration.borderless(
                                  hintText: '0',
                                  contentPadding: EdgeInsets.zero,
                                ),
                                onChanged: (_) => setState(() {}),
                                onSubmitted: (_) => setState(() => _isEditingAmount = false),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: () => setState(() => _isEditingAmount = false),
                            child: const Text('Done'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Recipient Status Banner if no UPI configured
              if (!hasDefaultUpi) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: isDark ? 0.15 : 0.1),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.amber.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline_rounded, color: Colors.amber, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${widget.recipientName} has not added a UPI ID yet. You can enter their UPI ID below or settle via cash and mark as paid.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: isDark ? Colors.amber.shade200 : Colors.amber.shade900,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // UPI ID Box
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: pillSurface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Icon(
                                hasDefaultUpi
                                    ? Icons.verified_user_rounded
                                    : Icons.account_balance_wallet_outlined,
                                size: 16,
                                color: hasDefaultUpi ? AppColors.airbnbSuccess : inkMuted,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  hasDefaultUpi ? 'Recipient UPI ID' : 'Enter UPI ID',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: inkMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () {
                            HapticHelper.selection();
                            setState(() => _isEditingUpi = !_isEditingUpi);
                          },
                          child: Text(
                            _isEditingUpi ? 'Done' : 'Change',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.rauschPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (_isEditingUpi)
                      TextField(
                        controller: _upiController,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: inkPrimary,
                        ),
                        decoration: KithInputDecoration.borderless(
                          hintText:
                              'e.g. ${widget.recipientName.toLowerCase().replaceAll(' ', '')}@upi',
                          contentPadding: const EdgeInsets.symmetric(vertical: 6),
                        ),
                      )
                    else
                      Text(
                        _upiController.text.isNotEmpty
                            ? _upiController.text
                            : 'No UPI ID saved (Tap Change to enter)',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                          color: _upiController.text.isNotEmpty
                              ? inkPrimary
                              : Colors.orangeAccent,
                        ),
                      ),
                  ],
                ),
              ),

              if (_upiController.text.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: () {
                    HapticHelper.selection();
                    setState(() => _showQrCode = !_showQrCode);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                      color: pillSurface,
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _showQrCode ? Icons.qr_code_rounded : Icons.qr_code_2_rounded,
                          size: 16,
                          color: inkPrimary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _showQrCode ? 'Hide QR Code' : 'Show Instant QR Code',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showQrCode) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 10,
                        ),
                      ],
                    ),
                    child: QrImageView(
                      data: _dynamicPaymentUri,
                      version: QrVersions.auto,
                      size: 160.0,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: AppColors.inkPrimary,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: AppColors.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ],

              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 16, color: Colors.redAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(fontSize: 12, color: Colors.redAccent),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 14),

              // Primary CTA: Teal-Emerald Pay with UPI pill
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: widget.paymentService.isProcessing ? null : _handlePayViaUpi,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.rauschPrimary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(100),
                    ),
                  ),
                  icon: widget.paymentService.isProcessing
                      ? const KithBouncingDotsLoader(
                          elevatedPill: false,
                          dotColor: Colors.white,
                          dotSize: 4,
                          spacing: 3,
                          padding: EdgeInsets.zero,
                        )
                      : const Icon(Icons.bolt_rounded, size: 18),
                  label: const Text(
                    'Pay with UPI',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // Secondary CTA: Cash / Already Paid
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _isRecording ? null : () => _handleConfirmPaid(fromUpi: false),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: pillSurface,
                    foregroundColor: inkPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(100),
                      side: BorderSide(
                        color: isDark ? AppColors.darkBorderSubtle : const Color(0xFFEBEBEB),
                      ),
                    ),
                  ),
                  child: _isRecording
                      ? KithBouncingDotsLoader(
                          elevatedPill: false,
                          dotColor: inkPrimary,
                          dotSize: 4,
                          spacing: 3,
                          padding: EdgeInsets.zero,
                        )
                      : const Text(
                          'Record Cash / Paid',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                        ),
                ),
              ),
            ] else ...[
              // ─── STAGE 2: Payment Initiated Verification Confirmation ─
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.rauschSoftTint,
                ),
                child: const Icon(
                  Icons.open_in_new_rounded,
                  size: 26,
                  color: AppColors.rauschPrimary,
                ),
              ),
              const SizedBox(height: 14),

              Text(
                'Payment Initiated',
                style: AppTypography.titleMedium(isDark: isDark),
              ),
              const SizedBox(height: 6),

              Text(
                'Did you complete the payment of $formattedAmount to ${widget.recipientName} in your UPI app?',
                textAlign: TextAlign.center,
                style: AppTypography.bodyMedium(isDark: isDark).copyWith(
                  color: inkMuted,
                ),
              ),
              const SizedBox(height: 20),

              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 16, color: Colors.redAccent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(fontSize: 12, color: Colors.redAccent),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _isRecording ? null : () => _handleConfirmPaid(fromUpi: true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.rauschPrimary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(100),
                    ),
                  ),
                  icon: _isRecording
                      ? const KithBouncingDotsLoader(
                          elevatedPill: false,
                          dotColor: Colors.white,
                          dotSize: 4,
                          spacing: 3,
                          padding: EdgeInsets.zero,
                        )
                      : const Icon(Icons.check_circle_rounded, size: 18),
                  label: const Text(
                    'Yes, Mark as Paid',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 10),

              SizedBox(
                width: double.infinity,
                height: 48,
                child: TextButton(
                  onPressed: () {
                    HapticHelper.selection();
                    setState(() => _isInitiated = false);
                  },
                  child: Text(
                    'Not yet / Incomplete',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: inkMuted,
                    ),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
