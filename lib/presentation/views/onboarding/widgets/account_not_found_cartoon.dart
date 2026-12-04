import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Expressive 60fps animated Sad-Yet-Cute Lost Traveler Mascot painter for
/// account-not-found / deleted-account recovery states.
class AccountNotFoundCartoonPainter extends CustomPainter {
  final double progress;

  const AccountNotFoundCartoonPainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 10;
    final ease = Curves.easeInOut.transform(progress);
    final sighOffset = math.sin(progress * 2 * math.pi) * 3.0;
    final headTilt = math.sin(progress * 2 * math.pi) * 0.05;

    const slateInk = Color(0xFF0F172A);
    const oceanTeal = Color(0xFF0D9488);
    const mutedSlate = Color(0xFF64748B);
    const softTeal = Color(0xFFF0FDFA);
    const softSlate = Color(0xFFF1F5F9);
    const tearBlue = Color(0xFF38BDF8);

    // Subtle Pearl/Teal ambient halo
    canvas.drawCircle(
      Offset(cx, cy + 4),
      56,
      Paint()..color = softTeal,
    );

    final outlinePaint = Paint()
      ..color = slateInk
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Floating question-mark cloud softly bobbing above
    final cloudCenter = Offset(cx + 42, cy - 52 + sighOffset * 0.8);
    final cloudPaint = Paint()..color = softSlate;
    final cloudOutline = Paint()
      ..color = mutedSlate.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final cloudRRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: cloudCenter, width: 30, height: 22),
      const Radius.circular(11),
    );
    canvas.drawRRect(cloudRRect, cloudPaint);
    canvas.drawRRect(cloudRRect, cloudOutline);
    canvas.drawCircle(
      Offset(cloudCenter.dx - 11, cloudCenter.dy + 14),
      2.6,
      Paint()..color = mutedSlate.withValues(alpha: 0.55),
    );

    final qPainter = TextPainter(
      text: const TextSpan(
        text: '?',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: oceanTeal,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    qPainter.paint(
      canvas,
      Offset(
        cloudCenter.dx - qPainter.width / 2,
        cloudCenter.dy - qPainter.height / 2,
      ),
    );

    // Body / cozy travel coat
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, cy + 25 + sighOffset * 0.35),
        width: 44,
        height: 32,
      ),
      const Radius.circular(15),
    );
    canvas.drawRRect(bodyRect, Paint()..color = Colors.white);
    canvas.drawRRect(bodyRect, outlinePaint);

    // Teal scarf collar
    final scarfRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cx, cy + 12 + sighOffset * 0.35),
        width: 30,
        height: 8,
      ),
      const Radius.circular(4),
    );
    canvas.drawRRect(scarfRect, Paint()..color = oceanTeal);
    canvas.drawRRect(scarfRect, outlinePaint);

    // Head with gentle side-to-side tilt
    canvas.save();
    canvas.translate(cx, cy - 12 + sighOffset * 0.5);
    canvas.rotate(headTilt);

    // Head circle
    canvas.drawCircle(Offset.zero, 23, Paint()..color = Colors.white);
    canvas.drawCircle(Offset.zero, 23, outlinePaint);

    // Traveler beanie in muted slate/teal
    final capPath = Path()
      ..moveTo(-20, -9)
      ..quadraticBezierTo(0, -30, 20, -9)
      ..close();
    canvas.drawPath(capPath, Paint()..color = mutedSlate);
    canvas.drawPath(capPath, outlinePaint);

    // Drooping sympathetic eyebrows
    final browPaint = Paint()
      ..color = slateInk
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(-13, -7), const Offset(-6, -10), browPaint);
    canvas.drawLine(const Offset(6, -10), const Offset(13, -7), browPaint);

    // Big sympathetic puppy-dog eyes with catchlights
    final eyeFill = Paint()..color = slateInk;
    canvas.drawCircle(const Offset(-8.5, -1.5), 3.6, eyeFill);
    canvas.drawCircle(const Offset(8.5, -1.5), 3.6, eyeFill);
    final shinePaint = Paint()..color = Colors.white;
    canvas.drawCircle(const Offset(-9.6, -2.7), 1.3, shinePaint);
    canvas.drawCircle(const Offset(7.4, -2.7), 1.3, shinePaint);

    // Tiny glistening tear drop on left cheek
    final tearY = 4.5 + ease * 2.2;
    final tearPath = Path()
      ..moveTo(-11.5, tearY - 2.5)
      ..quadraticBezierTo(-14.0, tearY + 1.5, -11.5, tearY + 3.2)
      ..quadraticBezierTo(-9.0, tearY + 1.5, -11.5, tearY - 2.5)
      ..close();
    canvas.drawPath(tearPath, Paint()..color = tearBlue);

    // Gentle downward pout
    final poutPaint = Paint()
      ..color = slateInk
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.1
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(center: const Offset(0, 10.5), width: 11, height: 7),
      math.pi * 1.15,
      math.pi * 0.7,
      false,
      poutPaint,
    );

    canvas.restore();

    // Empty / blank open passport booklet held in front
    final passportCenter = Offset(cx + 2, cy + 28 + sighOffset * 0.4);
    final leftPage = RRect.fromRectAndRadius(
      Rect.fromLTWH(passportCenter.dx - 17, passportCenter.dy - 10, 17, 20),
      const Radius.circular(3),
    );
    final rightPage = RRect.fromRectAndRadius(
      Rect.fromLTWH(passportCenter.dx, passportCenter.dy - 10, 17, 20),
      const Radius.circular(3),
    );
    canvas.drawRRect(leftPage, Paint()..color = softSlate);
    canvas.drawRRect(rightPage, Paint()..color = Colors.white);
    canvas.drawRRect(leftPage, outlinePaint);
    canvas.drawRRect(rightPage, outlinePaint);

    // Tiny blank dotted placeholder inside passport
    final dashPaint = Paint()
      ..color = mutedSlate.withValues(alpha: 0.5)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(passportCenter.dx + 4, passportCenter.dy - 3),
      Offset(passportCenter.dx + 12, passportCenter.dy - 3),
      dashPaint,
    );
    canvas.drawLine(
      Offset(passportCenter.dx + 4, passportCenter.dy + 2),
      Offset(passportCenter.dx + 10, passportCenter.dy + 2),
      dashPaint,
    );
  }

  @override
  bool shouldRepaint(covariant AccountNotFoundCartoonPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}

/// Animated container driving [AccountNotFoundCartoonPainter] at 60fps.
class AccountNotFoundCartoon extends StatefulWidget {
  final double width;
  final double height;

  const AccountNotFoundCartoon({
    super.key,
    this.width = 180,
    this.height = 152,
  });

  @override
  State<AccountNotFoundCartoon> createState() => _AccountNotFoundCartoonState();
}

class _AccountNotFoundCartoonState extends State<AccountNotFoundCartoon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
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
      width: widget.width,
      height: widget.height,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            key: const ValueKey('account_not_found_cartoon_painter'),
            painter: AccountNotFoundCartoonPainter(_controller.value),
          );
        },
      ),
    );
  }
}
