import 'package:flutter/material.dart';
import '../../../core/design_system/kith_motion.dart';

/// Apologetic cartoon dialog shown when the user taps the
/// `"Some changes are getting synced"` liquid-glass pill.
class SyncDelaySorryDialog extends StatelessWidget {
  const SyncDelaySorryDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const SyncDelaySorryDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF161E27) : const Color(0xFFFFFFFF);
    final ink = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    final muted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

    return Dialog(
      backgroundColor: cardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 140,
              height: 118,
              child: CustomPaint(
                painter: _SadCloudCartoonPainter(isDark: isDark),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Sorry for making you wait!',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: ink,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              "We know waiting isn't fun. Managing cloud servers and databases is expensive, and since Kith is completely free with zero ads, our free-tier server sometimes takes a few seconds to wake up and sync.\n\nWe're trying our best for you—your expenses are always safe on your phone!",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: muted,
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: TactilePressable(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D9488),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    'Got it',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SadCloudCartoonPainter extends CustomPainter {
  final bool isDark;

  const _SadCloudCartoonPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 4;

    final cloudFill = Paint()
      ..color = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final cloudStroke = Paint()
      ..color = isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;

    final cloudPath = Path()
      ..addOval(Rect.fromCircle(center: Offset(cx - 26, cy + 4), radius: 22))
      ..addOval(Rect.fromCircle(center: Offset(cx + 26, cy + 6), radius: 20))
      ..addOval(Rect.fromCircle(center: Offset(cx - 4, cy - 12), radius: 28))
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(cx - 38, cy + 2, 76, 24),
          const Radius.circular(12),
        ),
      );
    canvas.drawPath(cloudPath, cloudFill);
    canvas.drawPath(cloudPath, cloudStroke);

    // Sad eyes
    final eyePaint = Paint()
      ..color = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
    canvas.drawCircle(Offset(cx - 12, cy - 2), 3.2, eyePaint);
    canvas.drawCircle(Offset(cx + 10, cy - 2), 3.2, eyePaint);

    // Droopy eyebrows
    final browPaint = Paint()
      ..color = isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx - 18, cy - 8), Offset(cx - 8, cy - 11), browPaint);
    canvas.drawLine(Offset(cx + 6, cy - 11), Offset(cx + 16, cy - 8), browPaint);

    // Sad mouth arc
    final mouthPaint = Paint()
      ..color = isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx - 1, cy + 12), width: 16, height: 10),
      3.4,
      2.6,
      false,
      mouthPaint,
    );

    // Small sweat drop (amber/teal)
    final dropPaint = Paint()..color = const Color(0xFF0D9488);
    final dropPath = Path()
      ..moveTo(cx + 34, cy - 22)
      ..quadraticBezierTo(cx + 41, cy - 10, cx + 34, cy - 6)
      ..quadraticBezierTo(cx + 27, cy - 10, cx + 34, cy - 22);
    canvas.drawPath(dropPath, dropPaint);
  }

  @override
  bool shouldRepaint(covariant _SadCloudCartoonPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
