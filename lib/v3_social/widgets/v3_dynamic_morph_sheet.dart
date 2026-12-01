import 'package:flutter/material.dart';
import '../theme/v3_palette.dart';

/// Family-style dynamic morphing container for quick actions
/// (`+ Drop Moment`, `+ Travel Post`, `Add Expense`, `Trip Details`).
/// Morphs smoothly upward (`280ms`, `Curves.easeOutQuart`) with corner-radius
/// interpolation when revealing extra details, and folds back on collapse.
class V3DynamicMorphSheet extends StatelessWidget {
  final Widget compactChild;
  final Widget? expandedChild;
  final bool isExpanded;
  final Duration duration;

  const V3DynamicMorphSheet({
    super.key,
    required this.compactChild,
    this.expandedChild,
    this.isExpanded = false,
    this.duration = const Duration(milliseconds: 280),
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: isExpanded ? 1.0 : 0.0),
        duration: duration,
        curve: Curves.easeOutQuart,
        builder: (context, t, child) {
          final radius = 22.0 + (t * 6.0);
          return Container(
            decoration: BoxDecoration(
              color: V3Palette.porcelain,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: Color.lerp(
                  V3Palette.border,
                  V3Palette.stormyTeal.withValues(alpha: 0.45),
                  t,
                )!,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.06 + (t * 0.08)),
                  blurRadius: 14 + (t * 10),
                  offset: Offset(0, 4 + (t * 4)),
                ),
              ],
            ),
            child: child,
          );
        },
        child: AnimatedSize(
          duration: duration,
          curve: Curves.easeOutQuart,
          alignment: Alignment.bottomCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              compactChild,
              if (isExpanded && expandedChild != null) ...[
                const Divider(height: 1, color: V3Palette.border),
                expandedChild!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
