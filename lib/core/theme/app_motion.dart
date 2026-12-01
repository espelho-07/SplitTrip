import 'package:flutter/material.dart';
import '../utils/haptic_feedback_helper.dart';
import 'app_colors.dart';

/// Centralized motion tokens, curves, and accessibility-aware helpers
/// inspired by Airbnb's mobile interaction engineering principles.
///
/// Guidelines:
/// - Only animate compositor-friendly properties (transform, opacity).
/// - Never animate layout-triggering properties (width, height, margin, padding).
/// - Default to [Curves.easeOutCubic] for incoming/expanding motion.
/// - Never exceed 240ms for standard interactions.
/// - Respect user-level reduced motion accessibility preferences.
abstract final class AppMotion {
  // --- Duration Tokens ---
  /// 120ms: Instant tactile micro-interactions (press down, bounce back, toggles).
  static const Duration micro = Duration(milliseconds: 120);

  /// 180ms: State switches, chip selections, checkmark reveals, pill highlights.
  static const Duration fast = Duration(milliseconds: 180);

  /// 240ms: Screen transitions, dialogs, expanding cards, cross-fades.
  static const Duration standard = Duration(milliseconds: 240);

  /// 280ms: Modal bottom sheets entrance and dismissal.
  static const Duration sheet = Duration(milliseconds: 280);

  /// 360ms: Complex multi-element stagger or ambient status indicator loops.
  static const Duration long = Duration(milliseconds: 360);

  // --- Easing Curves ---
  /// Signature Airbnb ease-out cubic curve: sharp deceleration, smooth rest.
  static const Curve easeOut = Curves.easeOutCubic;

  /// Symmetrical ease-in cubic curve for smooth dismissals.
  static const Curve easeIn = Curves.easeInCubic;

  /// Smooth bidirectional cubic curve.
  static const Curve easeInOut = Curves.easeInOutCubic;

  /// Subtle elastic overshoot for selection pops and checkmark bursts.
  static const Curve spring = Curves.easeOutBack;

  // --- Accessibility Helpers ---
  /// Checks whether the user has requested reduced motion at the OS/device level.
  static bool prefersReducedMotion(BuildContext context) {
    return MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  }

  /// Returns [Duration.zero] if the user prefers reduced motion, otherwise returns [duration].
  static Duration duration(BuildContext context, Duration duration) {
    return prefersReducedMotion(context) ? Duration.zero : duration;
  }
}

/// Reusable tactile pressable wrapper.
/// Applies a spring scale (0.97 by default) on tap down and releases on tap up,
/// with light haptic feedback and reduced-motion compliance.
class KithPressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final Duration duration;
  final Curve curve;
  final HitTestBehavior behavior;

  const KithPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.duration = AppMotion.micro,
    this.curve = AppMotion.easeOut,
    this.behavior = HitTestBehavior.opaque,
  });

  @override
  State<KithPressable> createState() => _KithPressableState();
}

class _KithPressableState extends State<KithPressable> {
  bool _isPressed = false;

  void _handleTapDown(TapDownDetails _) {
    if (widget.onTap == null && widget.onLongPress == null) return;
    setState(() => _isPressed = true);
  }

  void _handleTapUp(TapUpDetails _) {
    if (widget.onTap == null && widget.onLongPress == null) return;
    setState(() => _isPressed = false);
    HapticHelper.light();
    widget.onTap?.call();
  }

  void _handleTapCancel() {
    if (_isPressed) {
      setState(() => _isPressed = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null && widget.onLongPress == null) {
      return widget.child;
    }

    final isReduced = AppMotion.prefersReducedMotion(context);
    final targetScale = (_isPressed && !isReduced) ? widget.pressedScale : 1.0;

    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: _handleTapDown,
      onTapUp: _handleTapUp,
      onTapCancel: _handleTapCancel,
      onLongPress: widget.onLongPress != null
          ? () {
              HapticHelper.medium();
              widget.onLongPress?.call();
            }
          : null,
      child: AnimatedScale(
        scale: targetScale,
        duration: isReduced ? Duration.zero : widget.duration,
        curve: widget.curve,
        child: widget.child,
      ),
    );
  }
}

/// Subtle breathing pulsation animation used for active mic recording,
/// BLE nearby scanning, or pending background synchronization.
class KithPulseGlow extends StatefulWidget {
  final Widget child;
  final bool isPulsing;
  final Color glowColor;
  final double minScale;
  final double maxScale;
  final Duration period;

  const KithPulseGlow({
    super.key,
    required this.child,
    this.isPulsing = true,
    this.glowColor = AppColors.rauschPrimary,
    this.minScale = 1.0,
    this.maxScale = 1.10,
    this.period = const Duration(milliseconds: 1400),
  });

  @override
  State<KithPulseGlow> createState() => _KithPulseGlowState();
}

class _KithPulseGlowState extends State<KithPulseGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnimation;
  late final Animation<double> _opacityAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.period,
    );

    _scaleAnimation = Tween<double>(
      begin: widget.minScale,
      end: widget.maxScale,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutSine,
    ));

    _opacityAnimation = Tween<double>(
      begin: 0.35,
      end: 0.0,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
    ));

    if (widget.isPulsing) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(KithPulseGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPulsing != oldWidget.isPulsing) {
      if (widget.isPulsing) {
        _controller.repeat(reverse: true);
      } else {
        _controller.animateTo(0.0, duration: AppMotion.fast);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppMotion.prefersReducedMotion(context) || !widget.isPulsing) {
      return widget.child;
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            // Outer radiant breathing halo
            Transform.scale(
              scale: _scaleAnimation.value * 1.15,
              child: Opacity(
                opacity: _opacityAnimation.value,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: widget.glowColor,
                        blurRadius: 24,
                        spreadRadius: 8,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Breathing core child
            Transform.scale(
              scale: _scaleAnimation.value,
              child: child,
            ),
          ],
        );
      },
      child: widget.child,
    );
  }
}

/// Animated receipt/document scanner laser sweep line.
/// Sweeps vertically across a target preview viewfinder with zero layout reflow.
class KithScannerLaser extends StatefulWidget {
  final double height;
  final Color laserColor;
  final bool isScanning;

  const KithScannerLaser({
    super.key,
    this.height = 180.0,
    this.laserColor = const Color(0xFF00A699), // Airbnb Babu Teal
    this.isScanning = true,
  });

  @override
  State<KithScannerLaser> createState() => _KithScannerLaserState();
}

class _KithScannerLaserState extends State<KithScannerLaser>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _positionAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );

    _positionAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutQuad,
    ));

    if (widget.isScanning) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(KithScannerLaser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isScanning != oldWidget.isScanning) {
      if (widget.isScanning) {
        _controller.repeat(reverse: true);
      } else {
        _controller.stop();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AppMotion.prefersReducedMotion(context) || !widget.isScanning) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final topOffset = _positionAnimation.value * (widget.height - 4);
        return SizedBox(
          height: widget.height,
          child: Stack(
            children: [
              Positioned(
                top: topOffset,
                left: 0,
                right: 0,
                child: Container(
                  height: 2.5,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        widget.laserColor.withValues(alpha: 0.0),
                        widget.laserColor,
                        widget.laserColor.withValues(alpha: 0.0),
                      ],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: widget.laserColor.withValues(alpha: 0.6),
                        blurRadius: 10,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
