import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../data/sync/cascade_offline_sync_orchestrator.dart';
import '../../../domain/models/trip.dart';
import '../../views/trip/widgets/offline_qr_sync_sheet.dart';

/// Expressive Sorry Server Cartoon Pop-up + 3-Step QR Offline Sync Guide.
///
/// Shown when the device has active internet (`5G`/`Wi-Fi`) but the cloud
/// backend / Render / Supabase returns 5xx/429 or times out waking up.
class ServerOutageQrGuideDialog extends StatefulWidget {
  final Trip? trip;
  final VoidCallback? onOpenQrScanner;

  const ServerOutageQrGuideDialog({
    super.key,
    this.trip,
    this.onOpenQrScanner,
  });

  static Future<void> show(
    BuildContext context, {
    Trip? trip,
    VoidCallback? onOpenQrScanner,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => ServerOutageQrGuideDialog(
        trip: trip,
        onOpenQrScanner: onOpenQrScanner,
      ),
    );
  }

  @override
  State<ServerOutageQrGuideDialog> createState() =>
      _ServerOutageQrGuideDialogState();
}

class _ServerOutageQrGuideDialogState extends State<ServerOutageQrGuideDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleOpenQrScanner() {
    final navigator = Navigator.of(context);
    final callback = widget.onOpenQrScanner;
    final trip = widget.trip;
    navigator.pop();

    if (callback != null) {
      callback();
      return;
    }
    if (trip != null) {
      try {
        final orchestrator = Provider.of<CascadeOfflineSyncOrchestrator>(
          navigator.context,
          listen: false,
        );
        OfflineQrSyncSheet.show(
          navigator.context,
          tripId: trip.id,
          orchestrator: orchestrator,
          initialScanTab: true,
        );
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFFFFFFFF),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 140,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  return CustomPaint(
                    key: const Key('server_outage_cartoon_paint'),
                    painter: ServerOutageCartoonPainter(
                      progress: _controller.value,
                    ),
                    size: const Size(double.infinity, 140),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Sorry! Looking like some problems at our end',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
                height: 1.22,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              "Our cloud server is taking a quick nap or facing heavy traffic. Don't worry—your expenses are 100% safely saved locally on your device!",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: Color(0xFF475569),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _QrWalkthroughStep(
                    stepNumber: '1',
                    title: 'Open QR Scanner',
                    description:
                        "Tap 'Open QR to Scan Friend's QR' below inside your trip.",
                  ),
                  SizedBox(height: 10),
                  _QrWalkthroughStep(
                    stepNumber: '2',
                    title: 'Friend Shows Their Trip QR',
                    description:
                        "Ask your friend to open the same trip, tap 'QR Sync', and show their Trip QR.",
                  ),
                  SizedBox(height: 10),
                  _QrWalkthroughStep(
                    stepNumber: '3',
                    title: 'Scan & Merge Instantly',
                    description:
                        "Scan each other's QR codes—every expense & settlement syncs offline with zero duplicates!",
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              key: const Key('outage_open_qr_scanner_btn'),
              onPressed: _handleOpenQrScanner,
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
              label: const Text("Open QR to Scan Friend's QR"),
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
            TextButton(
              key: const Key('outage_continue_offline_btn'),
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF475569),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              child: const Text(
                'Continue Offline Locally',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QrWalkthroughStep extends StatelessWidget {
  final String stepNumber;
  final String title;
  final String description;

  const _QrWalkthroughStep({
    required this.stepNumber,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: Color(0xFF0D9488),
            shape: BoxShape.circle,
          ),
          child: Text(
            stepNumber,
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
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: const TextStyle(
                  fontSize: 12,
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

/// Vector cartoon illustration: a sleepy cloud-server with a "ZZZ / Oops"
/// bandage & sweat drop holding a plug, next to a cheerful traveler holding
/// up a glowing #0D9488 QR card.
class ServerOutageCartoonPainter extends CustomPainter {
  final double progress;

  ServerOutageCartoonPainter({this.progress = 0.0});

  @override
  void paint(Canvas canvas, Size size) {
    final bob = math.sin(progress * math.pi * 2) * 3.0;
    final cx = size.width / 2;
    final cy = size.height / 2;

    // Soft pearl-teal backdrop oval
    final backdropPaint = Paint()..color = const Color(0xFFF1F5F9);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 8), width: 220, height: 112),
      backdropPaint,
    );

    // --- Left: Friendly Cloud-Server with bandage, sweat drop & plug ---
    final cloudCenter = Offset(cx - 48, cy + bob);
    final cloudPaint = Paint()..color = const Color(0xFFFFFFFF);
    final cloudStroke = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;

    final cloudRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: cloudCenter, width: 78, height: 50),
      const Radius.circular(24),
    );
    canvas.drawRRect(cloudRect, cloudPaint);
    canvas.drawRRect(cloudRect, cloudStroke);
    canvas.drawCircle(cloudCenter + const Offset(-14, -20), 16, cloudPaint);
    canvas.drawCircle(cloudCenter + const Offset(10, -24), 19, cloudPaint);
    canvas.drawArc(
      Rect.fromCircle(center: cloudCenter + const Offset(-14, -20), radius: 16),
      math.pi,
      math.pi * 0.9,
      false,
      cloudStroke,
    );
    canvas.drawArc(
      Rect.fromCircle(center: cloudCenter + const Offset(10, -24), radius: 19),
      math.pi * 1.05,
      math.pi * 0.95,
      false,
      cloudStroke,
    );

    // Sleepy "ZZZ / Oops" bandage on cloud forehead
    final bandagePaint = Paint()..color = const Color(0xFFFEF3C7);
    final bandageBorder = Paint()
      ..color = const Color(0xFFD97706)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final bandageRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: cloudCenter + const Offset(-10, -14), width: 26, height: 11),
      const Radius.circular(4),
    );
    canvas.drawRRect(bandageRect, bandagePaint);
    canvas.drawRRect(bandageRect, bandageBorder);

    // Cloud sleepy eyes & oops mouth
    final eyePaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(center: cloudCenter + const Offset(-14, 0), width: 10, height: 6),
      0,
      math.pi,
      false,
      eyePaint,
    );
    canvas.drawArc(
      Rect.fromCenter(center: cloudCenter + const Offset(10, 0), width: 10, height: 6),
      0,
      math.pi,
      false,
      eyePaint,
    );
    canvas.drawCircle(cloudCenter + const Offset(-2, 11), 3.2, eyePaint);

    // Sweat drop
    final sweatPaint = Paint()..color = const Color(0xFF0D9488);
    final dropPath = Path()
      ..moveTo(cloudCenter.dx + 30, cloudCenter.dy - 14)
      ..quadraticBezierTo(
        cloudCenter.dx + 36,
        cloudCenter.dy - 4,
        cloudCenter.dx + 30,
        cloudCenter.dy - 1,
      )
      ..quadraticBezierTo(
        cloudCenter.dx + 24,
        cloudCenter.dy - 4,
        cloudCenter.dx + 30,
        cloudCenter.dy - 14,
      );
    canvas.drawPath(dropPath, sweatPaint);

    // Dangling plug
    final plugCord = Path()
      ..moveTo(cloudCenter.dx + 32, cloudCenter.dy + 16)
      ..quadraticBezierTo(
        cloudCenter.dx + 46,
        cloudCenter.dy + 34,
        cloudCenter.dx + 28,
        cloudCenter.dy + 40,
      );
    canvas.drawPath(plugCord, cloudStroke);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: cloudCenter + const Offset(24, 40), width: 12, height: 10),
        const Radius.circular(3),
      ),
      Paint()..color = const Color(0xFFD97706),
    );

    // --- Right: Cheerful Traveler holding glowing #0D9488 QR Card ---
    final travelerCenter = Offset(cx + 52, cy + 4 - bob * 0.5);
    // Glow behind QR card
    final glowAlpha = 0.16 + (progress * 0.14);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: travelerCenter + const Offset(-16, -6), width: 40, height: 40),
        const Radius.circular(12),
      ),
      Paint()..color = const Color(0xFF0D9488).withValues(alpha: glowAlpha),
    );
    // QR card
    final qrRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: travelerCenter + const Offset(-16, -6), width: 30, height: 30),
      const Radius.circular(7),
    );
    canvas.drawRRect(qrRect, Paint()..color = const Color(0xFF0D9488));
    final qrWhite = Paint()..color = Colors.white;
    canvas.drawRect(
      Rect.fromLTWH(travelerCenter.dx - 26, travelerCenter.dy - 16, 7, 7),
      qrWhite,
    );
    canvas.drawRect(
      Rect.fromLTWH(travelerCenter.dx - 13, travelerCenter.dy - 16, 7, 7),
      qrWhite,
    );
    canvas.drawRect(
      Rect.fromLTWH(travelerCenter.dx - 26, travelerCenter.dy - 3, 7, 7),
      qrWhite,
    );
    canvas.drawRect(
      Rect.fromLTWH(travelerCenter.dx - 13, travelerCenter.dy - 3, 5, 5),
      qrWhite,
    );

    // Traveler head & cheerful smile
    canvas.drawCircle(
      travelerCenter + const Offset(14, -22),
      15,
      Paint()..color = const Color(0xFFFDE68A),
    );
    canvas.drawCircle(
      travelerCenter + const Offset(14, -22),
      15,
      cloudStroke,
    );
    // Traveler body
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: travelerCenter + const Offset(14, 12), width: 32, height: 34),
      const Radius.circular(14),
    );
    canvas.drawRRect(bodyRect, Paint()..color = const Color(0xFF0D9488));
    canvas.drawRRect(bodyRect, cloudStroke);
    // Smile
    canvas.drawArc(
      Rect.fromCenter(center: travelerCenter + const Offset(14, -19), width: 10, height: 7),
      0.1,
      math.pi - 0.2,
      false,
      eyePaint,
    );
  }

  @override
  bool shouldRepaint(covariant ServerOutageCartoonPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
