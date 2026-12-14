import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_motion.dart';

/// Standard Kith decelerating curve: fast initial response, cushioned settle.
const Curve kithEaseOut = Cubic(0.2, 0.0, 0.0, 1.0);

/// Snappy spring physics for tactile release and modal sheet entrances.
const SpringDescription kithSnappySpring = SpringDescription(
  mass: 1.0,
  stiffness: 420.0,
  damping: 30.0,
);

/// Shared Kith motion durations.
abstract final class KithMotionDurations {
  static const Duration pressIn = Duration(milliseconds: 90);
  static const Duration pressOut = Duration(milliseconds: 160);
  static const Duration routeTransition = Duration(milliseconds: 300);
  static const Duration sheetEntrance = Duration(milliseconds: 260);
  static const Duration navMorph = Duration(milliseconds: 220);
  static const Duration segmentSwitch = Duration(milliseconds: 200);
  static const Duration listItemStagger = Duration(milliseconds: 35);
  static const Duration listItemReveal = Duration(milliseconds: 220);
  static const Duration panelExpand = Duration(milliseconds: 240);
  static const Duration skeletonSweep = Duration(milliseconds: 1100);
  static const Duration currencySlide = Duration(milliseconds: 200);
}

/// Tactile press wrapper: scales smoothly to [pressedScale] (0.97) in 85ms
/// and springs back on release (160ms) with subtle selection haptic feedback.
///
/// Uses a single [AnimationController] + GPU-composited [Transform.scale]
/// inside a [RepaintBoundary] with zero timers.
class TactilePressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool enabled;
  final bool enableHaptics;
  final HitTestBehavior behavior;

  const TactilePressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.enabled = true,
    this.enableHaptics = true,
    this.behavior = HitTestBehavior.opaque,
  });

  @override
  State<TactilePressable> createState() => _TactilePressableState();
}

class _TactilePressableState extends State<TactilePressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: KithMotionDurations.pressIn,
      reverseDuration: KithMotionDurations.pressOut,
      value: 0.0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = AppMotion.prefersReducedMotion(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _isInteractive =>
      widget.enabled && (widget.onTap != null || widget.onLongPress != null);

  void _pressIn() {
    if (!mounted || !_isInteractive) return;
    if (_reducedMotion) {
      _controller.value = 1.0;
      return;
    }
    _controller.animateTo(
      1.0,
      duration: KithMotionDurations.pressIn,
      curve: kithEaseOut,
    );
  }

  void _pressOut() {
    if (!mounted) return;
    if (_reducedMotion) {
      _controller.value = 0.0;
      return;
    }
    _controller.animateBack(
      0.0,
      duration: KithMotionDurations.pressOut,
      curve: kithEaseOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final child = RepaintBoundary(child: widget.child);
    if (!_isInteractive) {
      return child;
    }

    return GestureDetector(
      behavior: widget.behavior,
      onTapDown: (_) => _pressIn(),
      onTapUp: (_) => _pressOut(),
      onTapCancel: _pressOut,
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.enableHaptics) {
                HapticFeedback.selectionClick();
              }
              widget.onTap?.call();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              if (widget.enableHaptics) {
                HapticFeedback.mediumImpact();
              }
              widget.onLongPress?.call();
            },
      child: AnimatedBuilder(
        animation: _controller,
        child: child,
        builder: (context, builtChild) {
          final t = _controller.value.clamp(0.0, 1.0);
          final scale = 1.0 - ((1.0 - widget.pressedScale) * t);
          return Transform.scale(
            scale: scale,
            child: builtChild,
          );
        },
      ),
    );
  }
}

/// Animated currency text using [AnimatedSwitcher] + vertical digit slide
/// with tabular numerals inside a [RepaintBoundary].
class AnimatedCurrencyText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign? textAlign;
  final Duration duration;

  const AnimatedCurrencyText(
    this.text, {
    super.key,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign,
    this.duration = KithMotionDurations.currencySlide,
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
        switchInCurve: kithEaseOut,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.24),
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

/// GPU-composited staggered list item entrance (35ms per item, capped at first
/// 6 items; 220ms fade + 12px upward slide). Uses a single [AnimationController]
/// with zero pending timers.
class KithStaggeredItem extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration staggerStep;
  final Duration revealDuration;
  final double initialOffsetY;

  const KithStaggeredItem({
    super.key,
    required this.child,
    this.index = 0,
    this.staggerStep = KithMotionDurations.listItemStagger,
    this.revealDuration = KithMotionDurations.listItemReveal,
    this.initialOffsetY = 12.0,
  });

  @override
  State<KithStaggeredItem> createState() => _KithStaggeredItemState();
}

class _KithStaggeredItemState extends State<KithStaggeredItem>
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
    final cappedIndex = widget.index.clamp(0, 5);
    final delayMs = cappedIndex * widget.staggerStep.inMilliseconds;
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
      curve: Interval(startRatio, 1.0, curve: kithEaseOut),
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
        final t = _progress.value.clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, widget.initialOffsetY * (1.0 - t)),
            child: builtChild,
          ),
        );
      },
    );
  }
}

/// Crisp `#E2E8F0` -> `#F1F5F9` shimmer placeholder (`1100ms` sweep) for
/// zero-spinner loading states.
class KithSkeletonLoader extends StatefulWidget {
  final double? width;
  final double height;
  final BorderRadius borderRadius;

  const KithSkeletonLoader({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
  });

  @override
  State<KithSkeletonLoader> createState() => _KithSkeletonLoaderState();
}

class _KithSkeletonLoaderState extends State<KithSkeletonLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: KithMotionDurations.skeletonSweep,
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
    final baseColor =
        isDark ? const Color(0xFF161D24) : const Color(0xFFE2E8F0);
    final highlightColor =
        isDark ? const Color(0xFF222B34) : const Color(0xFFF8FAFC);

    if (reducedMotion) {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: baseColor,
          borderRadius: widget.borderRadius,
        ),
      );
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final slide = (_controller.value * 3.0) - 1.0;
          return Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              borderRadius: widget.borderRadius,
              gradient: LinearGradient(
                begin: Alignment(slide - 1.0, -0.15),
                end: Alignment(slide + 1.0, 0.15),
                colors: [baseColor, highlightColor, baseColor],
                stops: const [0.1, 0.5, 0.9],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Tactile drag handle bar for Kith modal bottom sheets.
class KithSheetDragHandle extends StatelessWidget {
  final EdgeInsetsGeometry margin;

  const KithSheetDragHandle({
    super.key,
    this.margin = const EdgeInsets.only(top: 10, bottom: 6),
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: Container(
        margin: margin,
        width: 38,
        height: 4,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
          borderRadius: BorderRadius.circular(99),
        ),
      ),
    );
  }
}

/// Shows a Kith modal bottom sheet with a smooth 260ms spring-like entrance,
/// automatically respecting system reduced-motion preferences.
Future<T?> showKithModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool useSafeArea = true,
  bool isDismissible = true,
  bool enableDrag = true,
  Color? backgroundColor,
  ShapeBorder? shape,
}) {
  final reducedMotion = AppMotion.prefersReducedMotion(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: backgroundColor ?? Colors.transparent,
    shape: shape,
    sheetAnimationStyle: reducedMotion
        ? const AnimationStyle(
            duration: Duration.zero,
            reverseDuration: Duration.zero,
          )
        : const AnimationStyle(
            duration: KithMotionDurations.sheetEntrance,
            reverseDuration: Duration(milliseconds: 210),
            curve: kithEaseOut,
            reverseCurve: Curves.easeInCubic,
          ),
    builder: builder,
  );
}

/// Preserves [IndexedStack] child state while adding a crisp GPU-composited
/// fade + subtle upward micro-slide whenever [index] changes.
class KithIndexedTabSwitcher extends StatefulWidget {
  final int index;
  final List<Widget> children;
  final Duration duration;

  const KithIndexedTabSwitcher({
    super.key,
    required this.index,
    required this.children,
    this.duration = const Duration(milliseconds: 190),
  });

  @override
  State<KithIndexedTabSwitcher> createState() => _KithIndexedTabSwitcherState();
}

class _KithIndexedTabSwitcherState extends State<KithIndexedTabSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1.0,
    );
    final curved = CurvedAnimation(parent: _controller, curve: kithEaseOut);
    _fade = Tween<double>(begin: 0.72, end: 1.0).animate(curved);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.012),
      end: Offset.zero,
    ).animate(curved);
  }

  @override
  void didUpdateWidget(covariant KithIndexedTabSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      if (AppMotion.prefersReducedMotion(context)) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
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
    final stack = IndexedStack(
      index: widget.index,
      children: widget.children,
    );
    if (AppMotion.prefersReducedMotion(context)) {
      return RepaintBoundary(child: stack);
    }
    return RepaintBoundary(
      child: FadeTransition(
        opacity: _fade,
        child: SlideTransition(
          position: _slide,
          child: stack,
        ),
      ),
    );
  }
}
