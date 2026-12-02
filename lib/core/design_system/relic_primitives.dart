import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'kith_motion.dart';

/// Locked Kith + Relic UI color tokens (zero pink `#FF385C` anywhere).
abstract final class RelicColors {
  static const Color canvas = Color(0xFFF8FAFC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color darkSurface = Color(0xFF111827);
  static const Color ink = Color(0xFF0F172A);
  static const Color mutedInk = Color(0xFF64748B);
  static const Color teal = Color(0xFF0D9488);
  static const Color emerald = Color(0xFF16A34A);
  static const Color border = Color(0xFFE2E8F0);
  static const Color darkBorder = Color(0xFF1E293B);
  static const Color ambientShadow = Color(0x08000000);
}

/// High-craft Relic-inspired elevated card surface with crisp `1px` hairline
/// border, ambient shadow, optional header divider, and `RepaintBoundary` isolation.
class RelicCard extends StatelessWidget {
  final Widget child;
  final Widget? header;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final Color? backgroundColor;
  final Color? borderColor;
  final VoidCallback? onTap;

  const RelicCard({
    super.key,
    required this.child,
    this.header,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.borderRadius = 18,
    this.backgroundColor,
    this.borderColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = backgroundColor ?? (isDark ? RelicColors.darkSurface : RelicColors.surface);
    final border = borderColor ?? (isDark ? RelicColors.darkBorder : RelicColors.border);

    Widget content = Container(
      margin: margin,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: border, width: 1),
        boxShadow: isDark
            ? const []
            : const [
                BoxShadow(
                  color: RelicColors.ambientShadow,
                  blurRadius: 16,
                  offset: Offset(0, 4),
                ),
              ],
      ),
      child: header == null
          ? Padding(padding: padding, child: child)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 12), child: header!),
                Divider(height: 1, thickness: 1, color: border),
                Padding(padding: padding, child: child),
              ],
            ),
    );

    if (onTap != null) {
      content = RelicTactileScale(onTap: onTap, child: content);
    }

    return RepaintBoundary(child: content);
  }
}

/// Tactile scale micro-interaction (`0.97` in `80ms`, spring release in `160ms`)
/// with subtle `HapticFeedback.selectionClick()`.
class RelicTactileScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final bool enabled;
  final bool enableHaptics;

  const RelicTactileScale({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.97,
    this.enabled = true,
    this.enableHaptics = true,
  });

  @override
  State<RelicTactileScale> createState() => _RelicTactileScaleState();
}

class _RelicTactileScaleState extends State<RelicTactileScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 80),
      reverseDuration: const Duration(milliseconds: 160),
      value: 0.0,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _interactive => widget.enabled && widget.onTap != null;

  void _onDown() {
    if (!mounted || !_interactive) return;
    _controller.animateTo(
      1.0,
      duration: const Duration(milliseconds: 80),
      curve: kithEaseOut,
    );
  }

  void _onUp() {
    if (!mounted) return;
    final sim = SpringSimulation(kithSnappySpring, _controller.value, 0.0, 0.0);
    _controller.animateWith(sim);
  }

  @override
  Widget build(BuildContext context) {
    final body = RepaintBoundary(child: widget.child);
    if (!_interactive) return body;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _onDown(),
      onTapCancel: _onUp,
      onTapUp: (_) => _onUp(),
      onTap: () {
        if (widget.enableHaptics) {
          HapticFeedback.selectionClick();
        }
        widget.onTap?.call();
      },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, child) {
          final scale = 1.0 - (_controller.value * (1.0 - widget.pressedScale));
          return Transform.scale(scale: scale, child: child);
        },
        child: body,
      ),
    );
  }
}

enum RelicButtonVariant { primary, secondary, outlined }

/// Crisp Relic-style tactile pill/rounded button.
class RelicButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final RelicButtonVariant variant;
  final bool isLoading;
  final double height;
  final double borderRadius;

  const RelicButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.variant = RelicButtonVariant.primary,
    this.isLoading = false,
    this.height = 48,
    this.borderRadius = 14,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final disabled = onPressed == null || isLoading;

    final Color bg;
    final Color fg;
    final BorderSide? border;

    switch (variant) {
      case RelicButtonVariant.primary:
        bg = disabled ? RelicColors.teal.withValues(alpha: 0.45) : RelicColors.teal;
        fg = Colors.white;
        border = null;
        break;
      case RelicButtonVariant.secondary:
        bg = isDark ? const Color(0xFF1E293B) : RelicColors.ink;
        fg = Colors.white;
        border = null;
        break;
      case RelicButtonVariant.outlined:
        bg = isDark ? RelicColors.darkSurface : RelicColors.surface;
        fg = isDark ? const Color(0xFFF8FAFC) : RelicColors.ink;
        border = BorderSide(
          color: isDark ? RelicColors.darkBorder : RelicColors.border,
          width: 1.2,
        );
        break;
    }

    return RelicTactileScale(
      enabled: !disabled,
      onTap: disabled ? null : onPressed,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: kithEaseOut,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(borderRadius),
          border: border != null ? Border.fromBorderSide(border) : null,
        ),
        child: Center(
          child: isLoading
              ? const RelicSkeletonShimmer(width: 72, height: 14, borderRadius: 8)
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 17, color: fg),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: fg,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Smooth top-sliding floating pill (`AnimatedSlide` + `AnimatedOpacity`, `240ms`,
/// `Cubic(0.2, 0.0, 0.0, 1.0)`).
class RelicFloatingToast extends StatelessWidget {
  final bool visible;
  final String message;
  final IconData icon;
  final Color accentColor;
  final Widget? trailing;

  const RelicFloatingToast({
    super.key,
    required this.visible,
    required this.message,
    this.icon = Icons.check_circle_rounded,
    this.accentColor = RelicColors.emerald,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return RepaintBoundary(
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : const Offset(0, -0.35),
          duration: const Duration(milliseconds: 240),
          curve: const Cubic(0.2, 0.0, 0.0, 1.0),
          child: AnimatedOpacity(
            opacity: visible ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 240),
            curve: const Cubic(0.2, 0.0, 0.0, 1.0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isDark ? RelicColors.darkSurface : RelicColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: accentColor.withValues(alpha: 0.35),
                  width: 1,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: RelicColors.ambientShadow,
                    blurRadius: 14,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 17, color: accentColor),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? const Color(0xFFF8FAFC) : RelicColors.ink,
                      ),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Smooth sliding-thumb segmented tabs (`220ms` springy easeOut).
class RelicSegmentedTabs<T> extends StatelessWidget {
  final List<T> items;
  final T selectedItem;
  final String Function(T item) labelBuilder;
  final IconData Function(T item)? iconBuilder;
  final Key? Function(T item)? itemKeyBuilder;
  final ValueChanged<T> onSelected;

  const RelicSegmentedTabs({
    super.key,
    required this.items,
    required this.selectedItem,
    required this.labelBuilder,
    required this.onSelected,
    this.iconBuilder,
    this.itemKeyBuilder,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackBg = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
    final thumbBg = isDark ? RelicColors.darkSurface : RelicColors.surface;
    final activeColor = isDark ? const Color(0xFFF8FAFC) : RelicColors.ink;
    final inactiveColor = isDark ? const Color(0xFF94A3B8) : RelicColors.mutedInk;

    final selectedIndex = items.indexOf(selectedItem).clamp(0, items.length - 1);

    return RepaintBoundary(
      child: Container(
        height: 44,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: trackBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark ? RelicColors.darkBorder : RelicColors.border,
            width: 1,
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final segmentWidth = constraints.maxWidth / items.length;
            return Stack(
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: kithEaseOut,
                  left: selectedIndex * segmentWidth,
                  top: 0,
                  bottom: 0,
                  width: segmentWidth,
                  child: Container(
                    decoration: BoxDecoration(
                      color: thumbBg,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: isDark
                          ? const []
                          : const [
                              BoxShadow(
                                color: RelicColors.ambientShadow,
                                blurRadius: 8,
                                offset: Offset(0, 2),
                              ),
                            ],
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (int i = 0; i < items.length; i++)
                      Expanded(
                        child: GestureDetector(
                          key: itemKeyBuilder?.call(items[i]),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            onSelected(items[i]);
                          },
                          child: Center(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (iconBuilder != null) ...[
                                  Icon(
                                    iconBuilder!(items[i]),
                                    size: 15,
                                    color: i == selectedIndex ? RelicColors.teal : inactiveColor,
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Flexible(
                                  child: Text(
                                    labelBuilder(items[i]),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: i == selectedIndex
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: i == selectedIndex ? activeColor : inactiveColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// GPU-composited skeleton shimmer placeholder (replaces raw spinners).
class RelicSkeletonShimmer extends StatefulWidget {
  final double width;
  final double height;
  final double borderRadius;

  const RelicSkeletonShimmer({
    super.key,
    required this.width,
    required this.height,
    this.borderRadius = 10,
  });

  @override
  State<RelicSkeletonShimmer> createState() => _RelicSkeletonShimmerState();
}

class _RelicSkeletonShimmerState extends State<RelicSkeletonShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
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
    final base = isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
    final highlight = isDark ? const Color(0xFF334155) : const Color(0xFFF8FAFC);

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (_, _) {
          final t = _controller.value;
          return Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              gradient: LinearGradient(
                begin: Alignment(-1.5 + (t * 3.0), 0),
                end: Alignment(-0.5 + (t * 3.0), 0),
                colors: [base, highlight, base],
              ),
            ),
          );
        },
      ),
    );
  }
}
