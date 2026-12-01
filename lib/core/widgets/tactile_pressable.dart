import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../design_system/motion.dart';
import '../theme/app_colors.dart';

/// Unified tactile tap and haptic feedback wrapper across Kith interactive elements
/// (cards, pills, category chips, stepper buttons, and list tiles).
///
/// Compresses smoothly to [pressedScale] (`0.97` by default) over [pressDuration]
/// (`90ms`), springs back to `1.0` over [releaseDuration] (`160ms`), and fires
/// subtle [HapticFeedback] on tap.
class TactilePressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final Duration pressDuration;
  final Duration releaseDuration;
  final bool isPrimaryAction;
  final bool enableHaptics;
  final bool enabled;
  final HitTestBehavior behavior;
  final BorderRadius? borderRadius;
  final String? semanticsLabel;

  const TactilePressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.pressDuration = const Duration(milliseconds: 85),
    this.releaseDuration = const Duration(milliseconds: 160),
    this.isPrimaryAction = true,
    this.enableHaptics = true,
    this.enabled = true,
    this.behavior = HitTestBehavior.opaque,
    this.borderRadius,
    this.semanticsLabel,
  });

  @override
  State<TactilePressable> createState() => _TactilePressableState();
}

class _TactilePressableState extends State<TactilePressable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Animation<double> _scaleAnim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.pressDuration,
      reverseDuration: widget.releaseDuration,
    );
    _buildTween();
  }

  void _buildTween() {
    _scaleAnim = Tween<double>(begin: 1.0, end: widget.pressedScale).animate(
      CurvedAnimation(
        parent: _controller,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeOutBack,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant TactilePressable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pressedScale != widget.pressedScale) {
      _buildTween();
    }
    _controller.duration = widget.pressDuration;
    _controller.reverseDuration = widget.releaseDuration;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _isInteractive =>
      widget.enabled && (widget.onTap != null || widget.onLongPress != null);

  void _handleTapDown(TapDownDetails _) {
    if (!_isInteractive) return;
    if (AppMotion.prefersReducedMotion(context)) return;
    _controller.forward();
  }

  void _handleRelease() {
    if (_controller.value > 0) {
      _controller.reverse();
    }
  }

  void _triggerHaptic() {
    if (!widget.enableHaptics) return;
    if (widget.isPrimaryAction) {
      HapticFeedback.lightImpact();
    } else {
      HapticFeedback.selectionClick();
    }
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = AppMotion.prefersReducedMotion(context);

    Widget content = widget.child;
    if (widget.borderRadius != null) {
      content = ClipRRect(
        borderRadius: widget.borderRadius!,
        child: content,
      );
    }

    Widget interactive = GestureDetector(
      behavior: widget.behavior,
      onTapDown: _isInteractive ? _handleTapDown : null,
      onTapUp: _isInteractive ? (_) => _handleRelease() : null,
      onTapCancel: _isInteractive ? _handleRelease : null,
      onTap: widget.enabled && widget.onTap != null
          ? () {
              _triggerHaptic();
              widget.onTap!();
            }
          : null,
      onLongPress: widget.enabled && widget.onLongPress != null
          ? () {
              if (widget.enableHaptics) {
                HapticFeedback.mediumImpact();
              }
              widget.onLongPress!();
            }
          : null,
      child: reducedMotion
          ? content
          : RepaintBoundary(
              child: ScaleTransition(
                scale: _scaleAnim,
                child: content,
              ),
            ),
    );

    if (widget.semanticsLabel != null) {
      interactive = Semantics(
        button: widget.onTap != null,
        enabled: _isInteractive,
        label: widget.semanticsLabel,
        child: interactive,
      );
    }

    return interactive;
  }
}

/// Top-left `36dp` circular elevated white back button matching Airbnb/iOS
/// flagship navigation chrome inside a `48dp` accessible hit target.
class KithCircularBackButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String tooltip;

  const KithCircularBackButton({
    super.key,
    this.onPressed,
    this.tooltip = 'Back',
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.darkSurfaceCard : AppColors.cardSurface;
    final hairline = isDark ? AppColors.darkBorderSubtle : AppColors.borderSubtle;
    final ink = isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary;

    return Tooltip(
      message: tooltip,
      child: TactilePressable(
        semanticsLabel: tooltip,
        pressedScale: 0.94,
        onTap: onPressed ??
            () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/home');
              }
            },
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: bg,
                shape: BoxShape.circle,
                border: Border.all(color: hairline, width: 1.0),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.arrow_back_rounded,
                size: 18,
                color: ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
