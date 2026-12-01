import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Compact dark pill badge (`NEW`, `POPULAR`, etc.) matching the tactile
/// Airbnb profile bento card chrome (`#222222` background, `BorderRadius(10)`).
class KithNewPillBadge extends StatelessWidget {
  final String label;
  final Color? backgroundColor;
  final Color? textColor;

  const KithNewPillBadge({
    super.key,
    this.label = 'NEW',
    this.backgroundColor,
    this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = backgroundColor ??
        (isDark ? Colors.white : AppColors.inkPrimary);
    final fg = textColor ??
        (isDark ? AppColors.inkPrimary : Colors.white);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label.toUpperCase(),
        style: AppTypography.microBadge(color: fg),
      ),
    );
  }
}

/// 3D dimensional passport / travel suitcase icon (`56dp` default) for Bento
/// cards like "Past trips", crafted with layered CustomPainter depth & shadow.
class KithIllustratedPassportBadge extends StatelessWidget {
  final double size;

  const KithIllustratedPassportBadge({
    super.key,
    this.size = 56.0,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _PassportBagPainter(),
      ),
    );
  }
}

class _PassportBagPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;

    // Ground soft contact shadow
    final shadowPaint = Paint()
      ..color = const Color(0x22000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.50, s * 0.88),
        width: s * 0.66,
        height: s * 0.14,
      ),
      shadowPaint,
    );

    // Handle loop at top
    final handlePaint = Paint()
      ..color = const Color(0xFF4B5563)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.065
      ..strokeCap = StrokeCap.round;
    final handlePath = Path()
      ..moveTo(s * 0.36, s * 0.27)
      ..lineTo(s * 0.36, s * 0.16)
      ..quadraticBezierTo(s * 0.36, s * 0.12, s * 0.41, s * 0.12)
      ..lineTo(s * 0.59, s * 0.12)
      ..quadraticBezierTo(s * 0.64, s * 0.12, s * 0.64, s * 0.16)
      ..lineTo(s * 0.64, s * 0.27);
    canvas.drawPath(handlePath, handlePaint);

    // Back tilted boarding ticket stub (cream paper)
    canvas.save();
    canvas.translate(s * 0.55, s * 0.42);
    canvas.rotate(0.18);
    final stubPaint = Paint()..color = const Color(0xFFFDF2F4);
    final stubBorder = Paint()
      ..color = const Color(0xFFE5E7EB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    final stubRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: s * 0.42, height: s * 0.54),
      Radius.circular(s * 0.08),
    );
    canvas.drawRRect(stubRect, stubPaint);
    canvas.drawRRect(stubRect, stubBorder);
    canvas.restore();

    // Main 3D Coral Suitcase / Trip Folio body
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.17, s * 0.26, s * 0.66, s * 0.56),
      Radius.circular(s * 0.13),
    );
    final bodyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF334155),
          Color(0xFF0F172A),
          Color(0xFF020617),
        ],
      ).createShader(bodyRect.outerRect);
    canvas.drawRRect(bodyRect, bodyPaint);

    // Top-edge specular gloss
    final highlightPaint = Paint()
      ..color = const Color(0x38FFFFFF);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.21, s * 0.285, s * 0.58, s * 0.10),
        Radius.circular(s * 0.05),
      ),
      highlightPaint,
    );

    // Tactile luggage straps (warm sand)
    final strapPaint = Paint()..color = const Color(0xFFFDE68A);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.30, s * 0.26, s * 0.075, s * 0.56),
        Radius.circular(s * 0.02),
      ),
      strapPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.625, s * 0.26, s * 0.075, s * 0.56),
        Radius.circular(s * 0.02),
      ),
      strapPaint,
    );

    // Center globe / circular crest sticker
    canvas.drawCircle(
      Offset(s * 0.50, s * 0.54),
      s * 0.115,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      Offset(s * 0.50, s * 0.54),
      s * 0.07,
      Paint()..color = const Color(0xFF00A699),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 3D dimensional companion avatars icon (`56dp` default) for "Connections" / "Trip Mates".
class KithIllustratedConnectionsBadge extends StatelessWidget {
  final double size;

  const KithIllustratedConnectionsBadge({
    super.key,
    this.size = 56.0,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ConnectionsPainter(),
      ),
    );
  }
}

class _ConnectionsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;

    // Ground soft contact shadow
    final shadowPaint = Paint()
      ..color = const Color(0x20000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.50, s * 0.87),
        width: s * 0.72,
        height: s * 0.13,
      ),
      shadowPaint,
    );

    // Back Companion Bust (Babu Teal depth gradient)
    final backTorso = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.45, s * 0.51, s * 0.40, s * 0.29),
      Radius.circular(s * 0.14),
    );
    canvas.drawRRect(
      backTorso,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1CC5B7), Color(0xFF008A7E)],
        ).createShader(backTorso.outerRect),
    );
    canvas.drawCircle(
      Offset(s * 0.65, s * 0.35),
      s * 0.13,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF5EEAD4), Color(0xFF0F9D91)],
        ).createShader(
          Rect.fromCircle(center: Offset(s * 0.65, s * 0.35), radius: s * 0.13),
        ),
    );

    // Front Companion Card / Bubble Backdrop (white halo separation)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.13, s * 0.49, s * 0.47, s * 0.35),
        Radius.circular(s * 0.16),
      ),
      Paint()..color = Colors.white,
    );

    // Front Companion Torso (Deep Obsidian Slate depth gradient)
    final frontTorso = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.16, s * 0.52, s * 0.42, s * 0.30),
      Radius.circular(s * 0.14),
    );
    canvas.drawRRect(
      frontTorso,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF334155), Color(0xFF0F172A), Color(0xFF020617)],
        ).createShader(frontTorso.outerRect),
    );

    // Front Companion Head with halo outline
    canvas.drawCircle(
      Offset(s * 0.37, s * 0.36),
      s * 0.155,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      Offset(s * 0.37, s * 0.36),
      s * 0.132,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF475569), Color(0xFF0F172A)],
        ).createShader(
          Rect.fromCircle(center: Offset(s * 0.37, s * 0.36), radius: s * 0.132),
        ),
    );

    // Small golden connection sparkle at top center
    canvas.drawCircle(
      Offset(s * 0.51, s * 0.18),
      s * 0.05,
      Paint()..color = const Color(0xFFFFB400),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 3D dimensional wallet / UPI settlement card illustration (`48dp` default)
/// for wide Profile banner card ("Settle & UPI Preferences").
class KithIllustratedUpiBannerIcon extends StatelessWidget {
  final double size;

  const KithIllustratedUpiBannerIcon({
    super.key,
    this.size = 48.0,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _UpiWalletPainter(),
      ),
    );
  }
}

class _UpiWalletPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;

    // Ground soft shadow
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.50, s * 0.87),
        width: s * 0.70,
        height: s * 0.13,
      ),
      Paint()
        ..color = const Color(0x20000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
    );

    // Back tilted emerald/mint card
    canvas.save();
    canvas.translate(s * 0.48, s * 0.42);
    canvas.rotate(-0.14);
    final backCard = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: s * 0.60, height: s * 0.40),
      Radius.circular(s * 0.09),
    );
    canvas.drawRRect(
      backCard,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF14B8A6), Color(0xFF0F766E)],
        ).createShader(backCard.outerRect),
    );
    canvas.restore();

    // Front Sleek Wallet Envelope (Deep Charcoal 3D shading)
    final walletRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(s * 0.14, s * 0.34, s * 0.72, s * 0.48),
      Radius.circular(s * 0.12),
    );
    canvas.drawRRect(
      walletRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A3A3A), Color(0xFF222222)],
        ).createShader(walletRect.outerRect),
    );

    // Top specular rim
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.17, s * 0.365, s * 0.66, s * 0.06),
        Radius.circular(s * 0.03),
      ),
      Paint()..color = const Color(0x28FFFFFF),
    );

    // Floating Ocean Teal Coin / Settlement Seal
    final coinCenter = Offset(s * 0.68, s * 0.58);
    canvas.drawCircle(
      coinCenter,
      s * 0.14,
      Paint()..color = const Color(0xFF0D9488),
    );
    canvas.drawCircle(
      coinCenter,
      s * 0.08,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 3D dimensional paper receipt / notification illustration for empty states.
class KithIllustratedBellOrReceiptBadge extends StatelessWidget {
  final double size;

  const KithIllustratedBellOrReceiptBadge({
    super.key,
    this.size = 64.0,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _BellBadgePainter(),
      ),
    );
  }
}

class _BellBadgePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.50, s * 0.87),
        width: s * 0.56,
        height: s * 0.12,
      ),
      Paint()
        ..color = const Color(0x1E000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );

    // Soft slate mist circular backdrop
    canvas.drawCircle(
      Offset(s * 0.50, s * 0.48),
      s * 0.36,
      Paint()..color = const Color(0xFFF1F5F9),
    );

    // 3D Bell Silhouette
    final bellPath = Path()
      ..moveTo(s * 0.32, s * 0.62)
      ..quadraticBezierTo(s * 0.34, s * 0.30, s * 0.50, s * 0.28)
      ..quadraticBezierTo(s * 0.66, s * 0.30, s * 0.68, s * 0.62)
      ..close();
    canvas.drawPath(
      bellPath,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF334155), Color(0xFF0F172A), Color(0xFF020617)],
        ).createShader(Rect.fromLTWH(s * 0.3, s * 0.28, s * 0.4, s * 0.35)),
    );

    // Bell rim pill
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(s * 0.27, s * 0.59, s * 0.46, s * 0.08),
        Radius.circular(s * 0.04),
      ),
      Paint()..color = const Color(0xFF0F172A),
    );

    // Clapper dot
    canvas.drawCircle(
      Offset(s * 0.50, s * 0.71),
      s * 0.055,
      Paint()..color = const Color(0xFF222222),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
