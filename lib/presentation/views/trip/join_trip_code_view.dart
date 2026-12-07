import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/design_system/relic_primitives.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../domain/engine/qr_code_parser.dart';
import '../../viewmodels/auth_viewmodel.dart';
import 'qr_scanner_view.dart';

/// Dedicated, airy 6-character invite code entry screen replacing the cramped
/// AlertDialog over the live camera scanner.
class JoinTripCodeView extends StatefulWidget {
  final Future<void> Function(String cleanCode)? onSubmitCode;
  final VoidCallback? onScanQrInstead;

  const JoinTripCodeView({
    super.key,
    this.onSubmitCode,
    this.onScanQrInstead,
  });

  @override
  State<JoinTripCodeView> createState() => _JoinTripCodeViewState();
}

class _JoinTripCodeViewState extends State<JoinTripCodeView>
    with SingleTickerProviderStateMixin {
  final TextEditingController _codeController = TextEditingController();
  late final AnimationController _cartoonController;
  String? _errorText;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _cartoonController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat();
  }

  @override
  void dispose() {
    _codeController.dispose();
    _cartoonController.dispose();
    super.dispose();
  }

  void _handleSwitchToQr() {
    if (widget.onScanQrInstead != null) {
      widget.onScanQrInstead!();
      return;
    }
    Navigator.of(context).pushReplacement(
      CupertinoPageRoute<void>(
        builder: (_) => const QrScannerView(),
      ),
    );
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (raw.isEmpty) {
      setState(() => _errorText = 'Clipboard is empty');
      return;
    }
    final extracted = QrCodeParser.extractInviteCode(raw) ??
        raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final clipped =
        extracted.length > 6 ? extracted.substring(0, 6) : extracted;
    _codeController.value = TextEditingValue(
      text: clipped,
      selection: TextSelection.collapsed(offset: clipped.length),
    );
    setState(() => _errorText = null);
  }

  Future<void> _submitCode() async {
    if (_isSubmitting) return;
    final raw = _codeController.text
        .trim()
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-]'), '');
    final cleanCode = QrCodeParser.extractInviteCode(raw) ??
        (RegExp(r'^[A-Z0-9]{6}$').hasMatch(raw) ? raw : null);
    if (cleanCode == null || cleanCode.length != 6) {
      setState(() {
        _errorText = 'Enter a valid 6-character trip invite code (e.g. MNL123)';
      });
      return;
    }

    setState(() {
      _errorText = null;
      _isSubmitting = true;
    });

    try {
      final connectivity = ConnectivityService.maybeOf(context);
      if (connectivity != null) {
        final isOnline = await connectivity.ensureOnline(forceProbe: true);
        if (!isOnline) {
          if (!mounted) return;
          setState(() {
            _errorText = "You're offline — connect to the internet to join a trip.";
          });
          return;
        }
      }
      if (widget.onSubmitCode != null) {
        await widget.onSubmitCode!(cleanCode);
        return;
      }
      if (!mounted) return;
      try {
        final authVm = context.read<AuthViewModel?>();
        if (authVm != null && authVm.currentUser == null) {
          await authVm.ensureValidSession();
        }
      } catch (_) {}
      if (!mounted) return;
      context.pushReplacement('/trip-preview?code=$cleanCode');
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const pearlCanvas = Color(0xFFF8FAFC);
    const slateInk = Color(0xFF0F172A);
    const bodySlate = Color(0xFF475569);
    const oceanTeal = Color(0xFF0D9488);
    const borderHairline = Color(0xFFE2E8F0);

    return Scaffold(
      key: const ValueKey('join_trip_code_view'),
      backgroundColor: pearlCanvas,
      appBar: AppBar(
        backgroundColor: pearlCanvas,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: slateInk),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: InkWell(
                key: const ValueKey('scan_qr_instead_pill'),
                onTap: _handleSwitchToQr,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: borderHairline, width: 1),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.qr_code_scanner_rounded,
                        size: 15,
                        color: oceanTeal,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Scan QR Instead',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: slateInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: SizedBox(
                      width: 176,
                      height: 136,
                      child: AnimatedBuilder(
                        animation: _cartoonController,
                        builder: (context, _) {
                          return CustomPaint(
                            key: const ValueKey('join_trip_traveler_painter'),
                            painter: _CheerfulTravelerPainter(
                              _cartoonController.value,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Your next trip is waiting!',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: slateInk,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Pop in the 6-character invite code from your trip host and join the crew.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.45,
                      color: bodySlate,
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Crisp 6-Character Invite Code Card
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: borderHairline, width: 1),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Expanded(
                              child: Text(
                                'INVITE CODE',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.0,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              key: const ValueKey('paste_invite_code_chip'),
                              onTap: _pasteFromClipboard,
                              borderRadius: BorderRadius.circular(999),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: oceanTeal.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.content_paste_rounded,
                                      size: 13,
                                      color: oceanTeal,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Paste Code',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: oceanTeal,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          key: const ValueKey('join_trip_code_input'),
                          controller: _codeController,
                          autofocus: false,
                          textAlign: TextAlign.center,
                          textCapitalization: TextCapitalization.characters,
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[A-Za-z0-9]'),
                            ),
                            LengthLimitingTextInputFormatter(6),
                            _UpperCaseTextFormatter(),
                          ],
                          onChanged: (_) {
                            if (_errorText != null) {
                              setState(() => _errorText = null);
                            }
                          },
                          onSubmitted: (_) => _submitCode(),
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 8,
                            color: slateInk,
                          ),
                          decoration: InputDecoration(
                            hintText: 'MNL123',
                            hintStyle: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 8,
                              color: Color(0xFFCBD5E1),
                            ),
                            filled: true,
                            fillColor: pearlCanvas,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 16,
                              horizontal: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: const BorderSide(
                                color: borderHairline,
                                width: 1,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide(
                                color: _errorText != null
                                    ? const Color(0xFFDC2626)
                                    : borderHairline,
                                width: 1,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(16),
                              borderSide: BorderSide(
                                color: _errorText != null
                                    ? const Color(0xFFDC2626)
                                    : oceanTeal,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                        if (_errorText != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            _errorText!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFDC2626),
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        RelicTactileScale(
                          enabled: !_isSubmitting,
                          onTap: _isSubmitting ? null : _submitCode,
                          child: Container(
                            key: const ValueKey('join_trip_submit_btn'),
                            height: 52,
                            decoration: BoxDecoration(
                              color: _isSubmitting
                                  ? oceanTeal.withValues(alpha: 0.72)
                                  : oceanTeal,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Center(
                              child: _isSubmitting
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.3,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text(
                                      'Join Trip →',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue.copyWith(text: newValue.text.toUpperCase());
  }
}

class _CheerfulTravelerPainter extends CustomPainter {
  final double t;

  _CheerfulTravelerPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final bobY = math.sin(t * math.pi * 2) * 3.5;
    final blink = (t > 0.84 && t < 0.90);
    final waveAngle = math.sin(t * math.pi * 4) * 0.22;
    final cx = size.width / 2;
    final cy = size.height / 2 + 4 + bobY;

    final inkStroke = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final tealPaint = Paint()..color = const Color(0xFF0D9488);
    final amberPaint = Paint()..color = const Color(0xFFF59E0B);

    // Subtle floating travel sparkles
    final sparklePulse = 0.6 + 0.4 * math.sin(t * math.pi * 2);
    canvas.drawCircle(
      Offset(cx - 56, cy - 28 - bobY * 0.6),
      3.5 * sparklePulse,
      tealPaint,
    );
    canvas.drawCircle(
      Offset(cx + 58, cy - 22 + bobY * 0.6),
      3.0 * sparklePulse,
      amberPaint,
    );
    canvas.drawCircle(
      Offset(cx + 48, cy + 24 - bobY * 0.4),
      2.4 * sparklePulse,
      tealPaint,
    );

    // Boarding pass held in left hand
    canvas.save();
    canvas.translate(cx - 42, cy + 8);
    canvas.rotate(-0.22 + waveAngle * 0.5);
    final ticketRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: 22, height: 14),
      const Radius.circular(3),
    );
    canvas.drawRRect(ticketRect, amberPaint);
    canvas.drawRRect(ticketRect, inkStroke);
    canvas.restore();

    // Waving right arm
    canvas.save();
    canvas.translate(cx + 34, cy + 8);
    canvas.rotate(-0.6 + waveAngle);
    canvas.drawLine(Offset.zero, const Offset(18, -14), inkStroke);
    canvas.drawCircle(
      const Offset(20, -16),
      4.5,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(const Offset(20, -16), 4.5, inkStroke);
    canvas.restore();

    // Cheerful cloud-traveler body
    final bodyPath = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, cy + 6), width: 78, height: 46),
          const Radius.circular(23),
        ),
      )
      ..addOval(Rect.fromCircle(center: Offset(cx - 14, cy - 14), radius: 17))
      ..addOval(Rect.fromCircle(center: Offset(cx + 12, cy - 17), radius: 20));

    canvas.drawPath(bodyPath, Paint()..color = Colors.white);
    canvas.drawPath(bodyPath, inkStroke);

    // Blinking or cheerful eyes
    if (blink) {
      canvas.drawLine(
        Offset(cx - 15, cy + 2),
        Offset(cx - 8, cy + 2),
        inkStroke,
      );
      canvas.drawLine(
        Offset(cx + 8, cy + 2),
        Offset(cx + 15, cy + 2),
        inkStroke,
      );
    } else {
      final eyeFill = Paint()..color = const Color(0xFF0F172A);
      canvas.drawCircle(Offset(cx - 11.5, cy + 2), 3.1, eyeFill);
      canvas.drawCircle(Offset(cx + 11.5, cy + 2), 3.1, eyeFill);
    }

    // Excited smile
    final smileRect = Rect.fromCenter(
      center: Offset(cx, cy + 9),
      width: 18,
      height: 12,
    );
    canvas.drawArc(smileRect, 0.2, math.pi - 0.4, false, inkStroke);
  }

  @override
  bool shouldRepaint(covariant _CheerfulTravelerPainter oldDelegate) {
    return oldDelegate.t != t;
  }
}
