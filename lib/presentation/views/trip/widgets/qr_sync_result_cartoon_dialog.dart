import 'dart:math' as math;
import 'package:flutter/material.dart';

enum QrSyncResultState {
  scanSuccessOneWay,
  fullTwoWayComplete,
  scanError,
}

/// Plain-language "How Offline QR Sync Works" guide opened via the header ⓘ icon.
class QrSyncHowItWorksDialog extends StatelessWidget {
  const QrSyncHowItWorksDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const QrSyncHowItWorksDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      key: const Key('qr_how_it_works_dialog'),
      backgroundColor: const Color(0xFFFFFFFF),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D9488).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.qr_code_2_rounded,
                    color: Color(0xFF0D9488),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'How Offline QR Sync Works',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const _HowItWorksStep(
              badgeColor: Color(0xFF0D9488),
              number: '1',
              title: "Receive (Scan Friend's QR)",
              body:
                  "Pulls your friend's offline expenses & settlements into your phone with zero duplicates.",
            ),
            const SizedBox(height: 12),
            const _HowItWorksStep(
              badgeColor: Color(0xFF0F172A),
              number: '2',
              title: 'Share (Show My QR)',
              body:
                  'Lets your friend scan your screen so your expenses merge into their phone.',
            ),
            const SizedBox(height: 12),
            const _HowItWorksStep(
              badgeColor: Color(0xFF16A34A),
              number: '3',
              title: '2-Way Match (A = B)',
              body:
                  'Once both phones scan each other, both ledgers display the exact same LEDGER-XXXXXX code.',
            ),
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(100),
                ),
              ),
              child: const Text(
                'Got It',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HowItWorksStep extends StatelessWidget {
  final Color badgeColor;
  final String number;
  final String title;
  final String body;

  const _HowItWorksStep({
    required this.badgeColor,
    required this.number,
    required this.title,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: badgeColor,
            shape: BoxShape.circle,
          ),
          child: Text(
            number,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                body,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF475569),
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Animated Kith Cartoon Pop-up shown right after QR scanning finishes or fails.
class QrSyncResultCartoonDialog extends StatefulWidget {
  final QrSyncResultState resultState;
  final String? summaryText;
  final String? fingerprint;
  final String? errorReason;
  final VoidCallback? onShowMyQrNow;
  final VoidCallback? onDone;
  final VoidCallback? onTryAgain;

  const QrSyncResultCartoonDialog({
    super.key,
    required this.resultState,
    this.summaryText,
    this.fingerprint,
    this.errorReason,
    this.onShowMyQrNow,
    this.onDone,
    this.onTryAgain,
  });

  static Future<void> show(
    BuildContext context, {
    required QrSyncResultState resultState,
    String? summaryText,
    String? fingerprint,
    String? errorReason,
    VoidCallback? onShowMyQrNow,
    VoidCallback? onDone,
    VoidCallback? onTryAgain,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => QrSyncResultCartoonDialog(
        resultState: resultState,
        summaryText: summaryText,
        fingerprint: fingerprint,
        errorReason: errorReason,
        onShowMyQrNow: onShowMyQrNow,
        onDone: onDone,
        onTryAgain: onTryAgain,
      ),
    );
  }

  @override
  State<QrSyncResultCartoonDialog> createState() =>
      _QrSyncResultCartoonDialogState();
}

class _QrSyncResultCartoonDialogState extends State<QrSyncResultCartoonDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isOneWay = widget.resultState == QrSyncResultState.scanSuccessOneWay;
    final isTwoWay = widget.resultState == QrSyncResultState.fullTwoWayComplete;
    final isError = widget.resultState == QrSyncResultState.scanError;

    final String title;
    if (isOneWay) {
      title = "Synced! Friend's data added ✓";
    } else if (isTwoWay) {
      title = 'Both Phones 100% Synced! ✓';
    } else {
      title = 'Uff! Sync Unsuccessful';
    }

    return Dialog(
      key: Key('qr_result_cartoon_dialog_${widget.resultState.name}'),
      backgroundColor: const Color(0xFFFFFFFF),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 132,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => CustomPaint(
                  key: const Key('qr_result_cartoon_paint'),
                  painter: _QrSyncResultCartoonPainter(
                    state: widget.resultState,
                    progress: _controller.value,
                  ),
                  size: const Size(double.infinity, 132),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
                letterSpacing: -0.3,
              ),
            ),
            if (isOneWay && (widget.summaryText ?? '').isNotEmpty) ...[
              const SizedBox(height: 10),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    widget.summaryText!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF16A34A),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              isOneWay
                  ? 'Want both phones to match 100%? Ask your friend to scan your QR next so they get your updates too.'
                  : isTwoWay
                      ? "Your ledger and your friend's ledger match completely (${widget.fingerprint ?? 'LEDGER'})."
                      : (widget.errorReason ?? 'Unsupported QR format'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: isError
                    ? const Color(0xFFDC2626)
                    : const Color(0xFF475569),
                fontWeight: isError ? FontWeight.w600 : FontWeight.w400,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            if (isOneWay) ...[
              ElevatedButton.icon(
                key: const Key('qr_result_show_my_qr_btn'),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onShowMyQrNow?.call();
                },
                icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                label: const Text('Show My QR Now'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0D9488),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(100),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ElevatedButton(
                key: const Key('qr_result_done_for_now_btn'),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onDone?.call();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF1F5F9),
                  foregroundColor: const Color(0xFF0F172A),
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
                child: const Text(
                  'Done for Now',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ] else if (isTwoWay) ...[
              ElevatedButton(
                key: const Key('qr_result_awesome_done_btn'),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onDone?.call();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(100),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: const Text('Awesome, Done'),
              ),
            ] else ...[
              ElevatedButton.icon(
                key: const Key('qr_result_try_again_btn'),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onTryAgain?.call();
                },
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: const Text('Try Scanning Again'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F172A),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(100),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('qr_result_cancel_btn'),
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF475569),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QrSyncResultCartoonPainter extends CustomPainter {
  final QrSyncResultState state;
  final double progress;

  _QrSyncResultCartoonPainter({
    required this.state,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bob = math.sin(progress * math.pi * 2) * 3.0;
    final cx = size.width / 2;
    final cy = size.height / 2;

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 6), width: 210, height: 106),
      Paint()..color = const Color(0xFFF8FAFC),
    );

    final stroke = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round;

    if (state == QrSyncResultState.scanSuccessOneWay) {
      // Happy traveler holding green ✓ badge + pointing to glowing #0D9488 QR card
      final tPos = Offset(cx - 34, cy + bob);
      canvas.drawCircle(
        tPos + const Offset(0, -22),
        16,
        Paint()..color = const Color(0xFFFDE68A),
      );
      canvas.drawCircle(tPos + const Offset(0, -22), 16, stroke);
      final body = RRect.fromRectAndRadius(
        Rect.fromCenter(center: tPos + const Offset(0, 14), width: 34, height: 34),
        const Radius.circular(14),
      );
      canvas.drawRRect(body, Paint()..color = const Color(0xFF0D9488));
      canvas.drawRRect(body, stroke);
      // Smile
      canvas.drawArc(
        Rect.fromCenter(center: tPos + const Offset(0, -19), width: 10, height: 7),
        0.1,
        math.pi - 0.2,
        false,
        stroke,
      );
      // Green ✓ badge
      final checkPos = tPos + const Offset(-24, -10);
      canvas.drawCircle(checkPos, 11, Paint()..color = const Color(0xFF16A34A));
      canvas.drawLine(
        checkPos + const Offset(-4, 0),
        checkPos + const Offset(-1, 3.5),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        checkPos + const Offset(-1, 3.5),
        checkPos + const Offset(5, -3.5),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );

      // Glowing #0D9488 QR card on the right
      final qrCenter = Offset(cx + 42, cy - bob * 0.6);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: qrCenter, width: 46, height: 46),
          const Radius.circular(12),
        ),
        Paint()
          ..color =
              const Color(0xFF0D9488).withValues(alpha: 0.14 + progress * 0.14),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: qrCenter, width: 34, height: 34),
          const Radius.circular(8),
        ),
        Paint()..color = const Color(0xFF0D9488),
      );
    } else if (state == QrSyncResultState.fullTwoWayComplete) {
      // Two travelers high-fiving with matching #16A34A Emerald checkmarks
      for (final dir in [-1.0, 1.0]) {
        final pos = Offset(cx + dir * 36, cy + 4 + (dir < 0 ? bob : -bob));
        canvas.drawCircle(
          pos + const Offset(0, -24),
          14,
          Paint()..color = const Color(0xFFFDE68A),
        );
        canvas.drawCircle(pos + const Offset(0, -24), 14, stroke);
        final body = RRect.fromRectAndRadius(
          Rect.fromCenter(center: pos + const Offset(0, 10), width: 30, height: 32),
          const Radius.circular(12),
        );
        canvas.drawRRect(
          body,
          Paint()
            ..color =
                dir < 0 ? const Color(0xFF0D9488) : const Color(0xFF16A34A),
        );
        canvas.drawRRect(body, stroke);
      }
      // High-five Emerald star/check badge in center
      final starCenter = Offset(cx, cy - 28 - bob * 0.4);
      canvas.drawCircle(
        starCenter,
        14,
        Paint()..color = const Color(0xFF16A34A),
      );
      canvas.drawLine(
        starCenter + const Offset(-5, 0),
        starCenter + const Offset(-1, 4),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        starCenter + const Offset(-1, 4),
        starCenter + const Offset(6, -4),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round,
      );
    } else {
      // Expressive "Uff!" traveler scratching head next to a tilted QR card
      final tPos = Offset(cx - 28, cy + 4 + bob * 0.4);
      canvas.drawCircle(
        tPos + const Offset(0, -22),
        15,
        Paint()..color = const Color(0xFFFDE68A),
      );
      canvas.drawCircle(tPos + const Offset(0, -22), 15, stroke);
      final body = RRect.fromRectAndRadius(
        Rect.fromCenter(center: tPos + const Offset(0, 12), width: 32, height: 32),
        const Radius.circular(13),
      );
      canvas.drawRRect(body, Paint()..color = const Color(0xFF64748B));
      canvas.drawRRect(body, stroke);
      // Worried mouth
      canvas.drawArc(
        Rect.fromCenter(center: tPos + const Offset(0, -15), width: 9, height: 6),
        math.pi + 0.2,
        math.pi - 0.4,
        false,
        stroke,
      );

      // Tilted crimson-accented QR card
      canvas.save();
      canvas.translate(cx + 38, cy - 2);
      canvas.rotate(0.22);
      final card = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: 34, height: 34),
        const Radius.circular(8),
      );
      canvas.drawRRect(card, Paint()..color = const Color(0xFFFEE2E2));
      canvas.drawRRect(
        card,
        Paint()
          ..color = const Color(0xFFDC2626)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _QrSyncResultCartoonPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.state != state;
}
