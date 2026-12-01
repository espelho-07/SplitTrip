import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_colors.dart';

/// Official Kith brand logo mark.
///
/// Renders the official high-resolution brand logo asset with support for
/// scaling, rounded clip, and smooth fallback rendering.
class KithLogoMark extends StatelessWidget {
  final double size;
  final bool isDark;
  final BorderRadius? borderRadius;

  const KithLogoMark({
    super.key,
    this.size = 72,
    required this.isDark,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveRadius = borderRadius ?? BorderRadius.circular(size * 0.22);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: effectiveRadius,
        boxShadow: isDark
            ? [
                BoxShadow(
                  color: AppColors.emeraldLight.withValues(alpha: 0.25),
                  blurRadius: size * 0.2,
                  offset: Offset(0, size * 0.05),
                ),
              ]
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: size * 0.15,
                  offset: Offset(0, size * 0.04),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: effectiveRadius,
        child: Image.asset(
          'assets/images/app_logo.png',
          width: size,
          height: size,
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) {
            return CustomPaint(
              size: Size(size, size),
              painter: _KithMarkPainter(isDark: isDark),
            );
          },
        ),
      ),
    );
  }
}

class _KithMarkPainter extends CustomPainter {
  final bool isDark;
  _KithMarkPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.width;
    final double r = s * 0.22;

    // Outer branded gradient background
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF14B8A6), Color(0xFF0F766E)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(Rect.fromLTWH(0, 0, s, s));

    final bgRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, s, s),
      Radius.circular(r),
    );
    canvas.drawRRect(bgRect, bgPaint);

    // Dynamic Companion Arc 1 (Emerald/Teal Companion)
    final head1Paint = Paint()..color = const Color(0xFF065F46);
    canvas.drawCircle(Offset(s * 0.35, s * 0.30), s * 0.12, head1Paint);

    // Companion Arc 2 (Amber/Orange Companion)
    final head2Paint = Paint()..color = const Color(0xFFF59E0B);
    canvas.drawCircle(Offset(s * 0.65, s * 0.30), s * 0.12, head2Paint);

    // Flowing Trip Ribbon Arc
    final ribbonPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = s * 0.10
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final path = Path();
    path.moveTo(s * 0.22, s * 0.72);
    path.cubicTo(s * 0.35, s * 0.85, s * 0.65, s * 0.45, s * 0.78, s * 0.48);
    canvas.drawPath(path, ribbonPaint);
  }

  @override
  bool shouldRepaint(_KithMarkPainter old) => old.isDark != isDark;
}

/// The complete Kith brand lockup: official logo mark + wordmark + creator credit.
class KithBrandLockup extends StatelessWidget {
  final bool isDark;
  final double logoSize;

  const KithBrandLockup({
    super.key,
    required this.isDark,
    this.logoSize = 88,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        KithLogoMark(size: logoSize, isDark: isDark),
        const SizedBox(height: 20),
        Text(
          'Kith',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 44,
            fontWeight: FontWeight.w800,
            letterSpacing: -2.0,
            height: 1.0,
            color: isDark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'by Nirniq',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.8,
            height: 1.0,
            color: isDark
                ? AppColors.darkTextMuted.withValues(alpha: 0.7)
                : AppColors.lightTextMuted.withValues(alpha: 0.75),
          ),
        ),
      ],
    );
  }
}

/// Minimalist line-art Kith Center Brand Emblem (`28dp` default) for the
/// 5-tab flagship bottom navigation bar.
class KithBottomBarBrandEmblem extends StatelessWidget {
  final double size;
  final bool isActive;
  final Color activeColor;
  final Color inactiveColor;

  const KithBottomBarBrandEmblem({
    super.key,
    this.size = 26,
    this.isActive = false,
    this.activeColor = AppColors.rauschPrimary,
    this.inactiveColor = AppColors.inkSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final stroke = isActive ? activeColor : inactiveColor;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _BottomBrandEmblemPainter(
          strokeColor: stroke,
          filled: isActive,
        ),
      ),
    );
  }
}

class _BottomBrandEmblemPainter extends CustomPainter {
  final Color strokeColor;
  final bool filled;

  _BottomBrandEmblemPainter({
    required this.strokeColor,
    required this.filled,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.08, s * 0.08, s * 0.84, s * 0.84),
      Radius.circular(s * 0.28),
    );

    if (filled) {
      canvas.drawRRect(
        rect,
        Paint()..color = strokeColor.withValues(alpha: 0.14),
      );
    }

    final framePaint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75;
    canvas.drawRRect(rect, framePaint);

    // Dual companion arcs + horizon ribbon in crisp line-art
    canvas.drawCircle(
      Offset(s * 0.37, s * 0.36),
      s * 0.09,
      Paint()
        ..color = strokeColor
        ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawCircle(
      Offset(s * 0.63, s * 0.36),
      s * 0.09,
      Paint()
        ..color = strokeColor
        ..style = filled ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    final arcPath = Path()
      ..moveTo(s * 0.25, s * 0.69)
      ..cubicTo(s * 0.36, s * 0.78, s * 0.62, s * 0.50, s * 0.75, s * 0.56);
    canvas.drawPath(
      arcPath,
      Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.85
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_BottomBrandEmblemPainter old) =>
      old.strokeColor != strokeColor || old.filled != filled;
}
