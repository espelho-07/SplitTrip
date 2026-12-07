import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Device width size classes for the original Kith app.
enum KithSizeClass {
  /// Width < 360dp (e.g., 320dp compact phones).
  compactPhone,

  /// 360dp <= width < 600dp (standard & large phones).
  standardPhone,

  /// Width >= 600dp (foldables & tablets).
  tabletOrFoldable,
}

/// Centralized responsive breakpoints and layout constraints for Kith.
abstract final class KithBreakpoints {
  static const double compactPhoneMaxWidth = 360.0;
  static const double tabletMinWidth = 600.0;
  static const double maxContentWidth = 680.0;
  static const double maxSheetWidth = 560.0;

  static KithSizeClass sizeClassForWidth(double width) {
    if (width < compactPhoneMaxWidth) {
      return KithSizeClass.compactPhone;
    }
    if (width < tabletMinWidth) {
      return KithSizeClass.standardPhone;
    }
    return KithSizeClass.tabletOrFoldable;
  }

  /// Clamps extreme OS font scales gently to [0.85, 1.35] for dense UI regions.
  static TextScaler clampTextScaler(TextScaler scaler) {
    final factor = scaler.scale(1.0).clamp(0.85, 1.35);
    return TextScaler.linear(factor);
  }
}

/// Ergonomic responsive helpers on [BuildContext].
extension KithResponsiveContext on BuildContext {
  Size get kithScreenSize => MediaQuery.sizeOf(this);
  double get kithScreenWidth => kithScreenSize.width;
  double get kithScreenHeight => kithScreenSize.height;

  KithSizeClass get kithSizeClass =>
      KithBreakpoints.sizeClassForWidth(kithScreenWidth);

  bool get isCompactPhone => kithSizeClass == KithSizeClass.compactPhone;
  bool get isStandardPhone => kithSizeClass == KithSizeClass.standardPhone;
  bool get isTabletOrFoldable =>
      kithSizeClass == KithSizeClass.tabletOrFoldable;

  /// Horizontal page margin: 14dp on compact phones, 20dp on standard/tablet.
  double get kithHorizontalPadding {
    switch (kithSizeClass) {
      case KithSizeClass.compactPhone:
        return 14.0;
      case KithSizeClass.standardPhone:
        return 20.0;
      case KithSizeClass.tabletOrFoldable:
        return 24.0;
    }
  }

  /// Compact gap for badges & inline pills.
  double get kithCompactGap => isCompactPhone ? 6.0 : 10.0;

  /// Responsive grid columns (1 on phones, 2 on 600dp+ foldables/tablets).
  int get kithGridColumns => isTabletOrFoldable ? 2 : 1;

  /// Proportional QR frame size capped at 240dp and scaled to viewport.
  double get kithQrFrameSize =>
      math.min(kithScreenWidth * 0.62, 240.0).clamp(150.0, 240.0);

  /// Clamped text scaler [0.85, 1.35] for dense headers/badges.
  TextScaler get kithSafeTextScaler =>
      KithBreakpoints.clampTextScaler(MediaQuery.textScalerOf(this));
}

/// Centers content inside a [maxWidth] (680dp default) shell on 600dp+
/// foldables and tablets while passing through full-width on phones.
class KithResponsiveShell extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const KithResponsiveShell({
    super.key,
    required this.child,
    this.maxWidth = KithBreakpoints.maxContentWidth,
  });

  @override
  Widget build(BuildContext context) {
    if (!context.isTabletOrFoldable) {
      return child;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || constraints.maxWidth <= maxWidth) {
          return child;
        }
        final horizontalInset = (constraints.maxWidth - maxWidth) / 2;
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalInset),
          child: child,
        );
      },
    );
  }
}

/// Clamps [MediaQuery.textScaler] to [0.85, 1.35] around dense headers,
/// segmented controls, and badges so extreme OS font sizes never clip.
class KithSafeTextScale extends StatelessWidget {
  final Widget child;

  const KithSafeTextScale({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final clamped = KithBreakpoints.clampTextScaler(mq.textScaler);
    return MediaQuery(
      data: mq.copyWith(textScaler: clamped),
      child: child,
    );
  }
}
