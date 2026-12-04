import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 60fps Animated Kith Traveler Cartoon for locked payment verification states
/// (`CONFIRMED_RECEIVED` or `NOT_RECEIVED_DISPUTED`).
class VerificationLockedCartoonPainter extends CustomPainter {
  final double progress;
  final bool isConfirmed;

  const VerificationLockedCartoonPainter({
    required this.progress,
    required this.isConfirmed,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 6;
    final bob = math.sin(progress * 2 * math.pi) * 3.0;
    final tilt = math.sin(progress * 2 * math.pi) * (isConfirmed ? 0.03 : 0.05);

    const slateInk = Color(0xFF0F172A);
    const oceanTeal = Color(0xFF0D9488);
    const emeraldGreen = Color(0xFF16A34A);
    const crimson = Color(0xFFDC2626);
    const softTeal = Color(0xFFF0FDFA);
    const softRed = Color(0xFFFEF2F2);

    final outlinePaint = Paint()
      ..color = slateInk
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Soft ambient halo
    canvas.drawCircle(
      Offset(cx, cy + 2),
      46,
      Paint()..color = isConfirmed ? softTeal : softRed,
    );

    if (isConfirmed) {
      // Floating emerald/teal celebration dots
      final dots = [
        (dx: -42.0, dy: -26.0, r: 3.5, color: oceanTeal),
        (dx: 42.0, dy: -24.0, r: 4.0, color: emeraldGreen),
        (dx: -38.0, dy: 16.0, r: 3.0, color: emeraldGreen),
      ];
      for (final d in dots) {
        canvas.drawCircle(
          Offset(cx + d.dx, cy + d.dy + bob * 0.7),
          d.r,
          Paint()..color = d.color.withValues(alpha: 0.75),
        );
      }
    }

    // Body
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, cy + 20 + bob * 0.35),
        width: 38,
        height: 26,
      ),
      const Radius.circular(13),
    );
    canvas.drawRRect(bodyRect, Paint()..color = Colors.white);
    canvas.drawRRect(bodyRect, outlinePaint);

    // Head with gentle motion
    canvas.save();
    canvas.translate(cx, cy - 10 + bob * 0.5);
    canvas.rotate(tilt);

    canvas.drawCircle(Offset.zero, 20, Paint()..color = Colors.white);
    canvas.drawCircle(Offset.zero, 20, outlinePaint);

    // Cap
    final capPath = Path()
      ..moveTo(-17, -8)
      ..quadraticBezierTo(0, -26, 17, -8)
      ..close();
    canvas.drawPath(
      capPath,
      Paint()..color = isConfirmed ? oceanTeal : const Color(0xFF64748B),
    );
    canvas.drawPath(capPath, outlinePaint);

    if (isConfirmed) {
      // Joyful curved eyes
      final eyePaint = Paint()
        ..color = slateInk
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(-7, -1), width: 6.5, height: 5.5),
        math.pi,
        math.pi,
        false,
        eyePaint,
      );
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(7, -1), width: 6.5, height: 5.5),
        math.pi,
        math.pi,
        false,
        eyePaint,
      );
      // Warm smile
      canvas.drawArc(
        Rect.fromCenter(center: const Offset(0, 6), width: 12, height: 8),
        0.15 * math.pi,
        0.7 * math.pi,
        false,
        eyePaint,
      );
    } else {
      // Sympathetic drooping eyebrows + puppy eyes + gentle pout
      final browPaint = Paint()
        ..color = slateInk
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(-11, -6), const Offset(-5, -8.5), browPaint);
      canvas.drawLine(const Offset(5, -8.5), const Offset(11, -6), browPaint);

      final eyeFill = Paint()..color = slateInk;
      canvas.drawCircle(const Offset(-7, -1), 2.8, eyeFill);
      canvas.drawCircle(const Offset(7, -1), 2.8, eyeFill);

      canvas.drawArc(
        Rect.fromCenter(center: const Offset(0, 9), width: 10, height: 6),
        math.pi * 1.15,
        math.pi * 0.7,
        false,
        browPaint,
      );
    }

    canvas.restore();

    // Status badge (Checkmark or Alert Flag) next to traveler
    final badgeCenter = Offset(cx + 27, cy + 16 + bob * 0.4);
    canvas.drawCircle(
      badgeCenter,
      12,
      Paint()..color = isConfirmed ? emeraldGreen : crimson,
    );
    canvas.drawCircle(badgeCenter, 12, outlinePaint);

    final iconPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (isConfirmed) {
      final check = Path()
        ..moveTo(badgeCenter.dx - 5, badgeCenter.dy)
        ..lineTo(badgeCenter.dx - 1.5, badgeCenter.dy + 3.5)
        ..lineTo(badgeCenter.dx + 5, badgeCenter.dy - 3.5);
      canvas.drawPath(check, iconPaint);
    } else {
      canvas.drawLine(
        Offset(badgeCenter.dx, badgeCenter.dy - 4.5),
        Offset(badgeCenter.dx, badgeCenter.dy + 1.5),
        iconPaint,
      );
      canvas.drawCircle(
        Offset(badgeCenter.dx, badgeCenter.dy + 4.8),
        1.2,
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant VerificationLockedCartoonPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isConfirmed != isConfirmed;
  }
}

class VerificationLockedCartoon extends StatefulWidget {
  final bool isConfirmed;

  const VerificationLockedCartoon({
    super.key,
    required this.isConfirmed,
  });

  @override
  State<VerificationLockedCartoon> createState() =>
      _VerificationLockedCartoonState();
}

class _VerificationLockedCartoonState extends State<VerificationLockedCartoon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 140,
      height: 112,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            key: const ValueKey('verification_locked_cartoon_painter'),
            painter: VerificationLockedCartoonPainter(
              progress: _controller.value,
              isConfirmed: widget.isConfirmed,
            ),
          );
        },
      ),
    );
  }
}
