import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../router/app_router.dart';
import '../home/home_view.dart';

/// Expressive 60/120fps animated Kith Traveler Mascot painter for first-time
/// onboarding welcome celebration.
class KithWelcomeCartoonPainter extends CustomPainter {
  final double t;

  const KithWelcomeCartoonPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 8;

    const slateInk = Color(0xFF0F172A);
    const oceanTeal = Color(0xFF0D9488);
    const emeraldGreen = Color(0xFF16A34A);
    const warmAmber = Color(0xFFF59E0B);
    const softTeal = Color(0xFFCCFBF1);

    // Subtle Pearl/Teal ambient halo
    final haloPaint = Paint()
      ..color = softTeal.withValues(alpha: 0.7)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(cx, cy + 4), 58, haloPaint);

    // Gently floating teal, emerald & amber sparkles/confetti dots
    final confettiSpecs = [
      (dx: -54.0, dy: -42.0, r: 4.5, color: oceanTeal, phase: 0.0),
      (dx: 56.0, dy: -36.0, r: 5.0, color: warmAmber, phase: 1.2),
      (dx: -62.0, dy: 12.0, r: 3.5, color: emeraldGreen, phase: 2.3),
      (dx: 64.0, dy: 18.0, r: 4.0, color: oceanTeal, phase: 3.1),
      (dx: -30.0, dy: -60.0, r: 3.0, color: warmAmber, phase: 4.2),
      (dx: 32.0, dy: -56.0, r: 3.5, color: emeraldGreen, phase: 5.0),
    ];
    for (final dot in confettiSpecs) {
      final bob = math.sin(t * 2 * math.pi + dot.phase) * 4.5;
      final paint = Paint()..color = dot.color.withValues(alpha: 0.85);
      canvas.drawCircle(Offset(cx + dot.dx, cy + dot.dy + bob), dot.r, paint);
    }

    // Tiny travel backpack behind shoulders
    final packPaint = Paint()..color = oceanTeal;
    final outlinePaint = Paint()
      ..color = slateInk
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final backpackRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx - 22, cy + 16), width: 22, height: 32),
      const Radius.circular(8),
    );
    canvas.drawRRect(backpackRect, packPaint);
    canvas.drawRRect(backpackRect, outlinePaint);

    // Body / jacket
    final bodyPaint = Paint()..color = Colors.white;
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(cx, cy + 24), width: 46, height: 34),
      const Radius.circular(16),
    );
    canvas.drawRRect(bodyRect, bodyPaint);
    canvas.drawRRect(bodyRect, outlinePaint);

    // Backpack straps
    final strapPaint = Paint()
      ..color = warmAmber
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(cx - 12, cy + 10),
      Offset(cx - 14, cy + 32),
      strapPaint,
    );
    canvas.drawLine(
      Offset(cx + 12, cy + 10),
      Offset(cx + 14, cy + 32),
      strapPaint,
    );

    // Left resting arm
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx - 25, cy + 22), width: 16, height: 22),
      math.pi * 0.6,
      math.pi * 0.9,
      false,
      outlinePaint,
    );

    // Lively waving right arm (`sin` wave spring oscillation)
    final waveAngle = math.sin(t * 2 * math.pi * 3) * 0.28;
    canvas.save();
    canvas.translate(cx + 21, cy + 14);
    canvas.rotate(-0.45 + waveAngle);
    canvas.drawLine(Offset.zero, const Offset(16, -18), outlinePaint);
    // Waving hand
    canvas.drawCircle(const Offset(17, -19), 5.0, bodyPaint);
    canvas.drawCircle(const Offset(17, -19), 5.0, outlinePaint);
    canvas.restore();

    // Head
    final headCenter = Offset(cx, cy - 12);
    canvas.drawCircle(headCenter, 24, bodyPaint);
    canvas.drawCircle(headCenter, 24, outlinePaint);

    // Traveler cap / hair tuft in Ocean Teal
    final capPath = Path()
      ..moveTo(cx - 20, cy - 22)
      ..quadraticBezierTo(cx, cy - 42, cx + 20, cy - 22)
      ..close();
    canvas.drawPath(capPath, Paint()..color = oceanTeal);
    canvas.drawPath(capPath, outlinePaint);

    // Rosy Warm Amber cheeks
    final cheekPaint = Paint()..color = warmAmber.withValues(alpha: 0.42);
    canvas.drawCircle(Offset(cx - 13, cy - 8), 4.2, cheekPaint);
    canvas.drawCircle(Offset(cx + 13, cy - 8), 4.2, cheekPaint);

    // Joyful curved happy eyes
    final eyePaint = Paint()
      ..color = slateInk
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx - 8, cy - 13), width: 7, height: 6),
      math.pi,
      math.pi,
      false,
      eyePaint,
    );
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx + 8, cy - 13), width: 7, height: 6),
      math.pi,
      math.pi,
      false,
      eyePaint,
    );

    // Big warm smile
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx, cy - 7), width: 14, height: 10),
      0.15,
      math.pi - 0.3,
      false,
      eyePaint,
    );
  }

  @override
  bool shouldRepaint(covariant KithWelcomeCartoonPainter oldDelegate) =>
      oldDelegate.t != t;
}

/// Warm, 60/120fps first-time onboarding welcome celebration screen shown once
/// right after initial profile/Kith ID creation before entering HomeShell.
class OnboardingWelcomeView extends StatefulWidget {
  final String userName;
  final String kithId;
  final VoidCallback? onComplete;
  final WidgetBuilder? destinationBuilder;
  final Duration autoTransitionDuration;

  const OnboardingWelcomeView({
    super.key,
    required this.userName,
    required this.kithId,
    this.onComplete,
    this.destinationBuilder,
    this.autoTransitionDuration = const Duration(milliseconds: 1700),
  });

  @override
  State<OnboardingWelcomeView> createState() => _OnboardingWelcomeViewState();
}

class _OnboardingWelcomeViewState extends State<OnboardingWelcomeView>
    with TickerProviderStateMixin {
  late final AnimationController _mascotController;
  late final AnimationController _entranceController;
  Timer? _autoTransitionTimer;
  bool _didComplete = false;

  @override
  void initState() {
    super.initState();
    HapticFeedback.lightImpact();

    _mascotController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..forward();

    _autoTransitionTimer = Timer(
      widget.autoTransitionDuration,
      _completeWelcome,
    );
  }

  @override
  void dispose() {
    _autoTransitionTimer?.cancel();
    _mascotController.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  void _completeWelcome() {
    if (_didComplete || !mounted) return;
    _didComplete = true;
    _autoTransitionTimer?.cancel();

    if (widget.onComplete != null) {
      widget.onComplete!();
      return;
    }

    if (widget.destinationBuilder != null) {
      Navigator.of(context).pushReplacement(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 350),
          pageBuilder: (ctx, _, _) => widget.destinationBuilder!(ctx),
          transitionsBuilder: (_, animation, _, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutQuart,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.04),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        ),
      );
      return;
    }

    final goRouter = GoRouter.maybeOf(context);
    if (goRouter != null) {
      goRouter.go('/home');
      return;
    }

    try {
      AppRouter.router.go('/home');
    } catch (_) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const HomeView()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    const pearlCanvas = Color(0xFFF8FAFC);
    const slateInk = Color(0xFF0F172A);
    const bodySlate = Color(0xFF475569);
    const oceanTeal = Color(0xFF0D9488);
    const hairlineBorder = Color(0xFFE2E8F0);

    final displayName =
        widget.userName.trim().isEmpty ? 'Traveler' : widget.userName.trim();

    final headlineAnim = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.05, 0.65, curve: Curves.easeOutQuart),
    );
    final subtitleAnim = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.2, 0.85, curve: Curves.easeOutQuart),
    );
    final badgeAnim = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.35, 1.0, curve: Curves.easeOutQuart),
    );

    return GestureDetector(
      key: const ValueKey('onboarding_welcome_tap_area'),
      behavior: HitTestBehavior.opaque,
      onTap: _completeWelcome,
      child: Scaffold(
        key: const ValueKey('onboarding_welcome_view'),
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
                        animation: _mascotController,
                        builder: (context, _) {
                          return CustomPaint(
                            key: const ValueKey('kith_welcome_cartoon_painter'),
                            painter: KithWelcomeCartoonPainter(
                              _mascotController.value,
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    FadeTransition(
                      opacity: headlineAnim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.14),
                          end: Offset.zero,
                        ).animate(headlineAnim),
                        child: Text(
                          "We're happy to have you on board, $displayName!",
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: slateInk,
                            letterSpacing: -0.4,
                            height: 1.2,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FadeTransition(
                      opacity: subtitleAnim,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.14),
                          end: Offset.zero,
                        ).animate(subtitleAnim),
                        child: const Text(
                          'Your Kith ID is locked in. Ready for effortless trips, clear splits, and zero money drama.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.5,
                            color: bodySlate,
                          ),
                        ),
                      ),
                    ),
                    if (widget.kithId.trim().isNotEmpty) ...[
                      const SizedBox(height: 18),
                      FadeTransition(
                        opacity: badgeAnim,
                        child: Container(
                          key: const ValueKey('welcome_kith_id_pill'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: hairlineBorder, width: 1),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.verified_rounded,
                                size: 16,
                                color: Color(0xFF16A34A),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                widget.kithId.trim(),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: slateInk,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 26),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const ValueKey('welcome_lets_go_btn'),
                        onPressed: _completeWelcome,
                        style: FilledButton.styleFrom(
                          backgroundColor: oceanTeal,
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(vertical: 15),
                        ),
                        child: const Text(
                          "Let's Go →",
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
      ),
    );
  }
}
