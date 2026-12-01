import 'package:flutter/material.dart';

/// Isolated Editorial Travel Palette for Kith v3.
/// - `#000000` Black: Primary bold CTAs & headers (`#111827` for long-form body text)
/// - `#FFFFFC` Porcelain & `#F5F4EE` Warm Canvas + `#FFFFFF` elevated cards
/// - `#BEB7A4` Khaki Beige: Hairline card borders (25–40% opacity) & warm travel journal tags
/// - `#3C6E71` Stormy Teal: Destination pins, active highlight rings, tab indicators, travel links
/// - `#415D43` Hunter Green: `+₹` positive balances, paid progress bars, visited checkmarks
abstract final class V3Palette {
  static const Color porcelain = Color(0xFFFFFFFC);
  static const Color canvas = Color(0xFFF5F4EE);
  static const Color card = Color(0xFFFFFFFF);
  static const Color surfaceSubtle = porcelain;

  static const Color khakiBeige = Color(0xFFBEB7A4);
  static const Color border = Color(0x4DBEB7A4); // 30% Khaki Beige hairline border
  static const Color borderStrong = Color(0x66BEB7A4); // 40% Khaki Beige tag/border

  static const Color black = Color(0xFF000000);
  static const Color obsidian = black;
  static const Color bodyInk = Color(0xFF111827);
  static const Color slateInk = bodyInk;
  static const Color mutedInk = Color(0xFF4B5563);
  static const Color dimInk = Color(0xFF6B7280);

  static const Color stormyTeal = Color(0xFF3C6E71);
  static const Color oceanTeal = stormyTeal;
  static const Color oceanTealSoft = Color(0x1F3C6E71);
  static const Color stormyTealLight = Color(0xFF7FB3B6);

  static const Color hunterGreen = Color(0xFF415D43);
  static const Color emerald = hunterGreen;
  static const Color emeraldSoft = Color(0x1F415D43);

  static const Color crimsonDebt = Color(0xFFB91C1C);
  static const Color crimsonSoft = Color(0xFFFEE2E2);
  static const Color amber = Color(0xFFB45309);
  static const Color amberSoft = Color(0xFFFEF3C7);

  static ThemeData buildLightTheme() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: canvas,
      colorScheme: const ColorScheme.light(
        primary: black,
        secondary: stormyTeal,
        surface: card,
        error: crimsonDebt,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: bodyInk,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: canvas,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: black),
        titleTextStyle: TextStyle(
          color: black,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: border, width: 1),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
    );
  }
}
