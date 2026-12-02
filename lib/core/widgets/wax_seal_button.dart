import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Physics-driven Crimson Wax Seal confirmation button with press-down squash,
/// concentric ripple imprint, and double-tap lock.
class WaxSealButton extends StatefulWidget {
  final VoidCallback? onStamped;
  final String label;
  final bool isLoading;

  const WaxSealButton({
    super.key,
    required this.onStamped,
    this.label = 'Stamp to Delete Account',
    this.isLoading = false,
  });

  @override
  State<WaxSealButton> createState() => _WaxSealButtonState();
}

class _WaxSealButtonState extends State<WaxSealButton>
    with TickerProviderStateMixin {
  late final AnimationController _squashController;
  late final AnimationController _rippleController;
  bool _isStamping = false;

  @override
  void initState() {
    super.initState();
    _squashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 110),
    );
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
  }

  @override
  void dispose() {
    _squashController.dispose();
    _rippleController.dispose();
    super.dispose();
  }

  bool get _locked => _isStamping || widget.isLoading || widget.onStamped == null;

  void _handleTapDown(TapDownDetails _) {
    if (_locked) return;
    HapticFeedback.mediumImpact();
    _squashController.forward();
  }

  void _handleTapCancel() {
    if (_isStamping) return;
    _squashController.reverse();
  }

  Future<void> _handleTapUp(TapUpDetails _) async {
    await _triggerStamp();
  }

  Future<void> _triggerStamp() async {
    if (_locked) return;
    setState(() => _isStamping = true);

    try {
      if (_squashController.value < 0.5) {
        HapticFeedback.mediumImpact();
        await _squashController.forward();
      }
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      unawaited(_squashController.reverse());
      await _rippleController.forward(from: 0.0);
      if (!mounted) return;
      widget.onStamped?.call();
    } finally {
      if (mounted) {
        setState(() => _isStamping = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('wax_seal_button'),
      onTapDown: _handleTapDown,
      onTapUp: _handleTapUp,
      onTapCancel: _handleTapCancel,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 148,
            height: 148,
            child: AnimatedBuilder(
              animation: Listenable.merge([
                _squashController,
                _rippleController,
              ]),
              builder: (context, child) {
                final squashT =
                    Curves.easeOut.transform(_squashController.value);
                final scaleX = 1.0 + (0.08 * squashT);
                final scaleY = 1.0 - (0.12 * squashT);
                final rippleT =
                    Curves.easeOutCubic.transform(_rippleController.value);

                return Stack(
                  alignment: Alignment.center,
                  children: [
                    // Concentric wax/ink ripple ring on stamp
                    if (_rippleController.value > 0.0 &&
                        _rippleController.value < 1.0)
                      CustomPaint(
                        size: const Size(148, 148),
                        painter: _WaxRipplePainter(progress: rippleT),
                      ),
                    Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.diagonal3Values(scaleX, scaleY, 1.0),
                      child: child,
                    ),
                  ],
                );
              },
              child: CustomPaint(
                size: const Size(96, 96),
                painter: _WaxSealMedallionPainter(
                  lockedIn: _rippleController.value > 0.35 || widget.isLoading,
                ),
                child: SizedBox(
                  width: 96,
                  height: 96,
                  child: Center(
                    child: widget.isLoading
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.verified_user_outlined,
                            color: Color(0xFFFFFBEB),
                            size: 30,
                          ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.isLoading ? 'Erasing Account...' : widget.label,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFFB91C1C),
              letterSpacing: -0.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _WaxSealMedallionPainter extends CustomPainter {
  final bool lockedIn;

  _WaxSealMedallionPainter({required this.lockedIn});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // Soft drop shadow
    canvas.drawCircle(
      center.translate(0, 4),
      radius - 2,
      Paint()
        ..color = const Color(0x40991B1B)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );

    // Deep crimson wax radial bevel
    final waxPaint = Paint()
      ..shader = const RadialGradient(
        center: Alignment(-0.25, -0.25),
        radius: 0.9,
        colors: [
          Color(0xFFDC2626),
          Color(0xFFB91C1C),
          Color(0xFF991B1B),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawCircle(center, radius - 2, waxPaint);

    // Outer wax rim highlight
    canvas.drawCircle(
      center,
      radius - 4,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    // Embossed inner stamp ring
    canvas.drawCircle(
      center,
      radius - 12,
      Paint()
        ..color = lockedIn
            ? const Color(0xFFFDE68A).withValues(alpha: 0.65)
            : Colors.white.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = lockedIn ? 2.2 : 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _WaxSealMedallionPainter oldDelegate) {
    return oldDelegate.lockedIn != lockedIn;
  }
}

class _WaxRipplePainter extends CustomPainter {
  final double progress;

  _WaxRipplePainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = 48.0;
    final currentRadius = baseRadius * (1.0 + 0.55 * progress);
    final opacity = (0.45 * (1.0 - progress)).clamp(0.0, 0.45);

    final paint = Paint()
      ..color = const Color(0xFFDC2626).withValues(alpha: opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0 * (1.0 - 0.5 * progress);

    canvas.drawCircle(center, currentRadius, paint);
  }

  @override
  bool shouldRepaint(covariant _WaxRipplePainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
