import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../theme/app_colors.dart';
import '../theme/app_motion.dart';
import '../utils/haptic_feedback_helper.dart';

export '../theme/app_motion.dart';

/// Physics-first motion curves, spring specs, and durations matching the
/// flagship Airbnb-inspired Kith interaction model.
abstract final class KithMotionTokens {
  /// Standard decelerating easing curve: fast initial response, cushioned rest.
  static const Curve standardCurve = Cubic(0.2, 0.0, 0.0, 1.0);

  /// Emphasized entrance curve for accordions and route slides.
  static const Curve emphasizedCurve = Cubic(0.2, 0.0, 0.0, 1.0);

  /// Pop spring curve for date pills and numeric steppers.
  static const Curve popCurve = Curves.easeOutBack;

  /// Crisp spring physics for tactile tap-to-release bounce.
  static const SpringDescription crispSpring = SpringDescription(
    mass: 1.0,
    stiffness: 320.0,
    damping: 24.0,
  );

  /// Gentle spring physics for sheet settle and card expansion.
  static const SpringDescription gentleSpring = SpringDescription(
    mass: 1.0,
    stiffness: 220.0,
    damping: 22.0,
  );

  static const Duration pageTransitionDuration = Duration(milliseconds: 280);
  static const Duration heroMorphDuration = Duration(milliseconds: 320);
  static const Duration accordionDuration = Duration(milliseconds: 280);
  static const Duration stepperScaleDuration = Duration(milliseconds: 120);
  static const Duration datePopDuration = Duration(milliseconds: 200);
  static const Duration shimmerDuration = Duration(milliseconds: 1200);
  static const Duration dotCycleDuration = Duration(milliseconds: 900);
  static const Duration dotStagger = Duration(milliseconds: 150);
}

/// Tactile stepper/pill spring wrapper: compresses smoothly to 0.92 on press
/// and springs back to 1.0 in 120ms with light haptic feedback.
class KithTactileScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final bool enabled;
  final HitTestBehavior behavior;

  const KithTactileScale({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.92,
    this.enabled = true,
    this.behavior = HitTestBehavior.opaque,
  });

  @override
  State<KithTactileScale> createState() => _KithTactileScaleState();
}

class _KithTactileScaleState extends State<KithTactileScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(
      vsync: this,
      value: 1.0,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    if (AppMotion.prefersReducedMotion(context)) {
      _controller.value = target;
      return;
    }
    final sim = SpringSimulation(
      KithMotionTokens.crispSpring,
      _controller.value,
      target,
      0.0,
    );
    _controller.animateWith(sim);
  }

  void _handleTapDown(TapDownDetails _) {
    if (!widget.enabled || widget.onTap == null) return;
    _animateTo(widget.pressedScale);
  }

  void _handleTapUp(TapUpDetails _) {
    _animateTo(1.0);
  }

  void _handleTapCancel() {
    _animateTo(1.0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: _handleTapDown,
      onTapUp: _handleTapUp,
      onTapCancel: _handleTapCancel,
      onTap: !widget.enabled || widget.onTap == null
          ? null
          : () {
              HapticHelper.selection();
              widget.onTap?.call();
            },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => Transform.scale(
          scale: _controller.value.clamp(0.85, 1.06),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Floating Airbnb-style 3-dot sine-wave loader inside a crisp elevated pill.
///
/// Renders 3 dots (6dp diameter) in `#222222` (or white in dark mode) bouncing
/// vertically with a 150ms staggered phase wave inside a floating `#FFFFFF`
/// pill (`BorderRadius.circular(24)`).
class KithBouncingDotsLoader extends StatefulWidget {
  final double dotSize;
  final double spacing;
  final EdgeInsetsGeometry padding;
  final Color? pillColor;
  final Color? dotColor;
  final bool elevatedPill;

  const KithBouncingDotsLoader({
    super.key,
    this.dotSize = 6.0,
    this.spacing = 6.0,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    this.pillColor,
    this.dotColor,
    this.elevatedPill = true,
  });

  @override
  State<KithBouncingDotsLoader> createState() => _KithBouncingDotsLoaderState();
}

class _KithBouncingDotsLoaderState extends State<KithBouncingDotsLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: KithMotionTokens.dotCycleDuration,
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reducedMotion = AppMotion.prefersReducedMotion(context);
    final resolvedDotColor =
        widget.dotColor ?? (isDark ? Colors.white : AppColors.inkPrimary);
    final resolvedPillColor = widget.pillColor ??
        (isDark ? AppColors.darkSurfaceElevated : AppColors.cardSurface);

    if (reducedMotion && _controller.isAnimating) {
      _controller.stop();
    } else if (!reducedMotion && !_controller.isAnimating) {
      _controller.repeat();
    }

    final dots = Semantics(
      label: 'Loading',
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(3, (index) {
              double dy = 0.0;
              double opacity = 0.85;
              if (!reducedMotion) {
                // 150ms stagger across a 900ms wave (0.167 phase shift each)
                final phase = (_controller.value - (index * 0.167)) % 1.0;
                final wave = math.sin(phase * math.pi * 2);
                final lift = wave > 0 ? wave : 0.0;
                dy = -lift * 5.0;
                opacity = 0.45 + (lift * 0.55);
              }
              return Padding(
                padding: EdgeInsets.only(
                  right: index == 2 ? 0 : widget.spacing,
                ),
                child: Transform.translate(
                  offset: Offset(0, dy),
                  child: Opacity(
                    opacity: opacity,
                    child: Container(
                      width: widget.dotSize,
                      height: widget.dotSize,
                      decoration: BoxDecoration(
                        color: resolvedDotColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );

    if (!widget.elevatedPill) {
      return dots;
    }

    return Container(
      padding: widget.padding,
      decoration: BoxDecoration(
        color: resolvedPillColor,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark ? const Color(0x40000000) : const Color(0x14000000),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: dots,
    );
  }
}

/// Overlays a floating [KithBouncingDotsLoader] centered near the top or middle
/// of a screen while an async action refreshes without replacing the existing view.
class KithBouncingDotsOverlay extends StatelessWidget {
  final bool isLoading;
  final Widget child;
  final Alignment alignment;

  const KithBouncingDotsOverlay({
    super.key,
    required this.isLoading,
    required this.child,
    this.alignment = const Alignment(0, -0.78),
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        if (isLoading)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedSwitcher(
                duration: AppMotion.duration(context, AppMotion.fast),
                switchInCurve: KithMotionTokens.standardCurve,
                child: Align(
                  key: const ValueKey('kith-dots-overlay-active'),
                  alignment: alignment,
                  child: const KithBouncingDotsLoader(),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// GPU-composited staggered list/card entrance using a single Ticker-driven
/// [Interval] (zero pending timers, zero layout-pass mutations).
class KithStaggeredEntrance extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration staggerStep;
  final Duration revealDuration;
  final double initialOffsetY;

  const KithStaggeredEntrance({
    super.key,
    required this.child,
    this.index = 0,
    this.staggerStep = const Duration(milliseconds: 36),
    this.revealDuration = const Duration(milliseconds: 220),
    this.initialOffsetY = 12.0,
  });

  @override
  State<KithStaggeredEntrance> createState() => _KithStaggeredEntranceState();
}

class _KithStaggeredEntranceState extends State<KithStaggeredEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  late Animation<double> _progress;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    final reducedMotion = AppMotion.prefersReducedMotion(context);
    final delayMs = widget.index.clamp(0, 5) * widget.staggerStep.inMilliseconds;
    final revealMs = widget.revealDuration.inMilliseconds;
    final totalMs = delayMs + revealMs;

    final ctrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: reducedMotion ? 1 : totalMs),
      value: reducedMotion ? 1.0 : 0.0,
    );
    _controller = ctrl;

    final startRatio = totalMs > 0 ? (delayMs / totalMs).clamp(0.0, 0.7) : 0.0;
    _progress = CurvedAnimation(
      parent: ctrl,
      curve: Interval(
        startRatio,
        1.0,
        curve: KithMotionTokens.standardCurve,
      ),
    );

    if (!reducedMotion) {
      ctrl.forward();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = RepaintBoundary(child: widget.child);
    final ctrl = _controller;
    if (ctrl == null || AppMotion.prefersReducedMotion(context)) {
      return child;
    }

    return AnimatedBuilder(
      animation: _progress,
      child: child,
      builder: (context, builtChild) {
        final t = _progress.value;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, widget.initialOffsetY * (1.0 - t)),
            child: builtChild,
          ),
        );
      },
    );
  }
}

/// Smooth vertical rolling digit transition for formatted currency strings.
/// Enforces tabular numerals inside a [RepaintBoundary] and respects
/// [AppMotion.prefersReducedMotion].
class KithRollingCurrencyText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign? textAlign;
  final Duration duration;

  const KithRollingCurrencyText(
    this.text, {
    super.key,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign,
    this.duration = const Duration(milliseconds: 200),
  });

  @override
  Widget build(BuildContext context) {
    final baseStyle = style ?? DefaultTextStyle.of(context).style;
    final effectiveStyle = baseStyle.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final textWidget = Text(
      text,
      key: ValueKey<String>(text),
      style: effectiveStyle,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
    );

    if (AppMotion.prefersReducedMotion(context)) {
      return textWidget;
    }

    return RepaintBoundary(
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: KithMotionTokens.standardCurve,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.22),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: textWidget,
      ),
    );
  }
}
