import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../router/app_router.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../onboarding/onboarding_view.dart';

/// Bittersweet Emotional-Smiling Cartoon Farewell Screen shown immediately after
/// permanent cloud + local account deletion succeeds.
class AccountDeletedFarewellView extends StatefulWidget {
  final VoidCallback? onContinue;

  const AccountDeletedFarewellView({
    super.key,
    this.onContinue,
  });

  @override
  State<AccountDeletedFarewellView> createState() =>
      _AccountDeletedFarewellViewState();
}

class _AccountDeletedFarewellViewState extends State<AccountDeletedFarewellView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleContinue() {
    try {
      context.read<AuthViewModel>().clearAccountDeletedFarewellFlag();
    } catch (_) {}
    if (widget.onContinue != null) {
      widget.onContinue!();
      return;
    }
    final goRouter = GoRouter.maybeOf(context);
    if (goRouter != null) {
      AppRouter.goSafely('/onboarding', routerOverride: goRouter);
      return;
    }
    if (AppRouter.navigatorKey.currentContext != null) {
      AppRouter.goSafely('/onboarding');
      return;
    }
    if (mounted) {
      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const OnboardingView()),
        (_) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    const pearlCanvas = Color(0xFFF8FAFC);
    const slateInk = Color(0xFF0F172A);
    const bodySlate = Color(0xFF475569);
    const hairlineBorder = Color(0xFFE2E8F0);

    return Scaffold(
      key: const ValueKey('account_deleted_farewell_view'),
      backgroundColor: pearlCanvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: hairlineBorder, width: 1),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 180,
                    height: 150,
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (context, _) {
                        return CustomPaint(
                          key: const ValueKey('farewell_cartoon_painter'),
                          painter: _FarewellTravelerPainter(_controller.value),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'We had a great time together',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: slateInk,
                      letterSpacing: -0.4,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'From spontaneous plans to late-night splits, every journey with you was special. Your account and personal data have been permanently erased—until our paths cross again, safe travels!',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.55,
                      color: bodySlate,
                    ),
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const ValueKey('farewell_continue_btn'),
                      onPressed: _handleContinue,
                      style: FilledButton.styleFrom(
                        backgroundColor: slateInk,
                        foregroundColor: Colors.white,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: const Text(
                        'Continue',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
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

class _FarewellTravelerPainter extends CustomPainter {
  final double t;

  _FarewellTravelerPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final bobY = math.sin(t * math.pi * 2) * 3.5;
    final waveAngle = math.sin(t * math.pi * 4) * 0.28;
    final cx = size.width / 2;
    final cy = size.height / 2 + bobY;

    final inkStroke = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final tealPaint = Paint()..color = const Color(0xFF0D9488);
    final amberCheek = Paint()
      ..color = const Color(0xFFF59E0B).withValues(alpha: 0.28);
    final tearPaint = Paint()
      ..color = const Color(0xFF0D9488).withValues(alpha: 0.72);

    // Tiny Ocean Teal travel backpack behind left shoulder
    final backpackRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx - 34, cy + 12), width: 22, height: 32),
      const Radius.circular(8),
    );
    canvas.drawRRect(backpackRect, tealPaint);
    canvas.drawRRect(backpackRect, inkStroke);

    // Waving right arm (slow friendly sin-wave rotation)
    canvas.save();
    canvas.translate(cx + 34, cy + 10);
    canvas.rotate(-0.55 + waveAngle);
    canvas.drawLine(Offset.zero, const Offset(22, -16), inkStroke);
    canvas.drawCircle(
      const Offset(24, -18),
      5.5,
      Paint()..color = const Color(0xFFF8FAFC),
    );
    canvas.drawCircle(const Offset(24, -18), 5.5, inkStroke);
    canvas.restore();

    // Cloud-character body
    final bodyPath = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, cy + 6), width: 84, height: 52),
          const Radius.circular(26),
        ),
      )
      ..addOval(Rect.fromCircle(center: Offset(cx - 16, cy - 16), radius: 19))
      ..addOval(Rect.fromCircle(center: Offset(cx + 12, cy - 20), radius: 22));

    canvas.drawPath(bodyPath, Paint()..color = const Color(0xFFF8FAFC));
    canvas.drawPath(bodyPath, inkStroke);

    // Warm amber rosy cheeks (ZERO pink!)
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx - 21, cy + 10), width: 12, height: 7),
      amberCheek,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx + 21, cy + 10), width: 12, height: 7),
      amberCheek,
    );

    // Warm expressive eyes
    final eyePaint = Paint()..color = const Color(0xFF0F172A);
    canvas.drawCircle(Offset(cx - 12, cy + 2), 3.3, eyePaint);
    canvas.drawCircle(Offset(cx + 12, cy + 2), 3.3, eyePaint);
    // Catchlight sparkles
    final sparkle = Paint()..color = Colors.white;
    canvas.drawCircle(Offset(cx - 13, cy + 0.8), 1.1, sparkle);
    canvas.drawCircle(Offset(cx + 11, cy + 0.8), 1.1, sparkle);

    // Glistening happy-tear droplets at the outer eye corners
    final tearOffset = (math.sin(t * math.pi * 2) * 1.2).abs();
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx - 18, cy + 7 + tearOffset),
        width: 4.2,
        height: 5.5,
      ),
      tearPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx + 18, cy + 7 + tearOffset),
        width: 4.2,
        height: 5.5,
      ),
      tearPaint,
    );

    // Genuine gentle curved smile
    final smileRect = Rect.fromCenter(
      center: Offset(cx, cy + 10),
      width: 22,
      height: 14,
    );
    canvas.drawArc(smileRect, 0.25, math.pi - 0.5, false, inkStroke);
  }

  @override
  bool shouldRepaint(covariant _FarewellTravelerPainter oldDelegate) {
    return oldDelegate.t != t;
  }
}
