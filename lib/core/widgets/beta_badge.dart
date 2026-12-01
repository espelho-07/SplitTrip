import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../config/feature_flags.dart';

/// Subtle pill badge shown in UI headers and settings strictly when [AppFlavor.beta] is active.
class BetaBadge extends StatelessWidget {
  final bool? forceShow;
  final EdgeInsetsGeometry margin;

  const BetaBadge({
    super.key,
    this.forceShow,
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final isBeta = forceShow ??
        (AppConfig.isBeta || FeatureFlags.watchOrDefault(context).isBeta);
    if (!isBeta) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF0D9488),
        borderRadius: BorderRadius.circular(10),
        boxShadow: isDark
            ? [
                BoxShadow(
                  color: const Color(0xFF0D9488).withValues(alpha: 0.25),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: const Text(
        'BETA',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          height: 1.1,
          color: Colors.white,
        ),
      ),
    );
  }
}
