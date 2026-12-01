import 'package:flutter/material.dart';

/// Semantic design colors and color tokens for the Kith Design System.
/// Features a Master OLED Obsidian dark mode and calm, warm light mode.
class AppColors {
  AppColors._();

  // --- Brand Colors ---
  static const Color emeraldPrimary = Color(0xFF0F766E); // Deep Teal-Emerald
  static const Color emeraldLight = Color(0xFF14B8A6);   // Luminous Mint
  static const Color emeraldDark = Color(0xFF0D534D);    // Deep Forest
  static const Color emeraldContainer = Color(0xFFCCFBF1);
  static const Color emeraldGlow = Color(0x3314B8A6);
  static const Color emeraldGlowDark = Color(0x4014B8A6);

  static const Color indigoAccent = Color(0xFF6366F1);
  static const Color tealAccent = Color(0xFF14B8A6);
  static const Color amberAccent = Color(0xFFF59E0B);
  static const Color roseAccent = Color(0xFFF43F5E);
  static const Color violetAccent = Color(0xFF8B5CF6);

  // --- Semantic Financial Colors ---
  static const Color positiveGreenLight = Color(0xFF059669);
  static const Color positiveGreenDark = Color(0xFF34D399);
  static const Color negativeRedLight = Color(0xFFDC2626);
  static const Color negativeRedDark = Color(0xFFF87171);
  static const Color neutralPillLight = Color(0xFFF3F4F6);
  static const Color neutralPillDark = Color(0xFF161D24);

  // --- Light Theme Palette (Calm, Warm, Crisp Off-White Foundation) ---
  static const Color lightBackground = Color(0xFFF7F7F5);
  static const Color lightSurfaceCard = Color(0xFFFFFFFF);
  static const Color lightSurfaceSubtle = Color(0xFFEFEFEA);
  static const Color lightSurfaceElevated = Color(0xFFFFFFFF);
  static const Color lightBorderSubtle = Color(0x0F000000); // 6% black
  static const Color lightBorderStrong = Color(0x1F000000); // 12% black
  static const Color lightTextPrimary = Color(0xFF0F172A);  // Rich Slate Black
  static const Color lightTextSecondary = Color(0xFF475569);// Slate Grey
  static const Color lightTextMuted = Color(0xFF94A3B8);    // Soft Muted

  // --- Master Dark Theme Palette (OLED Obsidian Multi-layered Depth) ---
  static const Color darkBackground = Color(0xFF080C0E);        // True Deep Obsidian Canvas
  static const Color darkSurfaceCard = Color(0xFF0F1418);       // Deep Graphite Surface Card
  static const Color darkSurfaceSubtle = Color(0xFF161D24);     // Tactile Inner Container
  static const Color darkSurfaceElevated = Color(0xFF1E2630);   // Elevated Modals & Sheets
  static const Color darkBorderSubtle = Color(0x1FFFFFFF);      // 12% Luminous Glass Border
  static const Color darkBorderStrong = Color(0x33FFFFFF);      // 20% White for Active Rings
  static const Color darkTextPrimary = Color(0xFFFFFFFF);       // Pure High-Contrast White
  static const Color darkTextSecondary = Color(0xFF9EADC0);     // Readable Slate-Silver
  static const Color darkTextMuted = Color(0xFF6C7F93);         // Crisp Subtext & Metadata

  // --- Trip Gradient Palettes ---
  static const List<List<Color>> tripGradients = [
    [Color(0xFF0F766E), Color(0xFF042F2E)], // Emerald Canopy
    [Color(0xFF4338CA), Color(0xFF1E1B4B)], // Midnight Indigo
    [Color(0xFFB45309), Color(0xFF451A03)], // Sunset Amber
    [Color(0xFFBE185D), Color(0xFF500724)], // Velvet Berry
    [Color(0xFF0369A1), Color(0xFF082F49)], // Oceanic Abyss
    [Color(0xFF374151), Color(0xFF111827)], // Graphite Slate
  ];

  static List<Color> getGradient(int index) {
    return tripGradients[index % tripGradients.length];
  }

  // --- Compatibility Aliases (Classic Kith Teal-Emerald & Slate) ---
  static const Color rauschPrimary = emeraldPrimary;
  static const Color rauschPressed = emeraldDark;
  static const Color rauschGradientEnd = emeraldDark;
  static const Color rauschSoftTint = emeraldContainer;
  static const Color rauschBorder = emeraldPrimary;
  static const Color rauschHover = emeraldDark;
  static const Color babuTeal = emeraldLight;
  static const Color goldStar = Color(0xFFFFB400);
  static const Color inkPrimary = lightTextPrimary;
  static const Color inkSoft = Color(0xFF334155);
  static const Color inkSecondary = lightTextSecondary;
  static const Color inkMuted = lightTextSecondary;
  static const Color inkDim = lightTextMuted;
  static const Color canvasBackground = lightBackground;
  static const Color cardSurface = lightSurfaceCard;
  static const Color canvas = lightSurfaceCard;
  static const Color surface1 = lightBackground;
  static const Color surface2 = lightSurfaceSubtle;
  static const Color cardAlt = Color(0xFFFAFAFA);
  static const Color borderSubtle = Color(0xFFE2E8F0);
  static const Color borderSoft = Color(0xFFF1F5F9);
  static const Color borderStrong = Color(0xFFCBD5E1);
  static const Color divider = Color(0xFFE2E8F0);
  static const Color airbnbSuccess = positiveGreenLight;
  static const Color successSoftTint = Color(0xFFDCFCE7);
  static const Color airbnbNegative = negativeRedLight;
  static const Color shimmerBase = Color(0xFFE2E8F0);
  static const Color shimmerHighlight = Color(0xFFF1F5F9);
  static const LinearGradient rauschGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [emeraldPrimary, emeraldDark],
  );
}
