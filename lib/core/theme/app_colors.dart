import 'package:flutter/material.dart';

/// Semantic design colors and color tokens for the Kith Design System.
/// Features a Master OLED Obsidian dark mode and calm, warm light mode.
class AppColors {
  AppColors._();

  // --- Brand Colors (Original Signature Teal-Emerald Palette Restored) ---
  static const Color emeraldPrimary = Color(0xFF0F766E); // Deep Teal-Emerald (Original Kith Brand)
  static const Color emeraldLight = Color(0xFF14B8A6);   // Luminous Mint
  static const Color emeraldDark = Color(0xFF0D534D);    // Deep Forest
  static const Color emeraldContainer = Color(0xFFCCFBF1); // Soft Emerald Container
  static const Color emeraldGlow = Color(0x3314B8A6);
  static const Color emeraldGlowDark = Color(0x4014B8A6);

  // Primary Brand Accent Tokens (Restored to Original Deep Teal-Emerald)
  static const Color rauschPrimary = emeraldPrimary; // Restored from Coral-Pink back to Deep Teal-Emerald
  static const Color rauschGradientEnd = emeraldLight; // Restored from Sunset Tangerine back to Mint
  static const Color rauschBorder = emeraldDark; // Deep Forest #0D534D
  static const Color rauschHover = Color(0xFF115E59);
  static const Color babuTeal = Color(0xFF00A699); // Babu Confirmation Accent
  static const Color goldStar = Color(0xFFFFB400); // Rating & Star Highlights

  // Ink Typography Scale
  static const Color inkPrimary = Color(0xFF222222); // Deep rich charcoal primary text
  static const Color inkSoft = Color(0xFF363636); // Secondary headings & labels
  static const Color inkMuted = Color(0xFF717171); // Subtitles, captions, metadata
  static const Color inkDim = Color(0xFFB0B0B0); // Disabled & subtle placeholder

  // Surfaces & Backgrounds
  static const Color canvas = Color(0xFFFFFFFF);
  static const Color surface1 = Color(0xFFF7F7F7); // Subtle container fill
  static const Color surface2 = Color(0xFFF0F0F0); // Pill & button container
  static const Color cardAlt = Color(0xFFFAFAFA); // Card alternative fill

  // Borders
  static const Color borderSubtle = Color(0xFFEBEBEB); // 1px structural subtle border
  static const Color borderSoft = Color(0xFFF0F0F0);
  static const Color borderStrong = Color(0xFFDDDDDD); // Active/focus border

  // Semantic
  static const Color airbnbSuccess = Color(0xFF008A05);
  static const Color airbnbNegative = Color(0xFFC13515);

  // Gradient Helper
  static const LinearGradient rauschGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [emeraldPrimary, emeraldLight],
    transform: GradientRotation(95 * 3.141592653589793 / 180),
  );

  static const Color indigoAccent = Color(0xFF6366F1);
  static const Color tealAccent = Color(0xFF00A699);
  static const Color amberAccent = Color(0xFFFFB400);
  static const Color roseAccent = Color(0xFFF43F5E); // Original Rose Accent
  static const Color violetAccent = Color(0xFF8B5CF6);

  // --- Semantic Financial Colors ---
  static const Color positiveGreenLight = Color(0xFF008A05); // Aligned with Airbnb Success
  static const Color positiveGreenDark = Color(0xFF34D399);
  static const Color negativeRedLight = Color(0xFFC13515); // Aligned with Airbnb Negative
  static const Color negativeRedDark = Color(0xFFF87171);
  static const Color neutralPillLight = Color(0xFFF7F7F7);
  static const Color neutralPillDark = Color(0xFF1E1E1E);

  // --- Light Theme Palette (Crisp Pure White Foundation with Airbnb Tokens) ---
  static const Color lightBackground = Color(0xFFFFFFFF);
  static const Color lightSurfaceCard = Color(0xFFFFFFFF);
  static const Color lightSurfaceSubtle = Color(0xFFF7F7F7);
  static const Color lightSurfaceElevated = Color(0xFFFFFFFF);
  static const Color lightBorderSubtle = Color(0xFFEBEBEB); // 1px Airbnb border
  static const Color lightBorderStrong = Color(0xFFDDDDDD);
  static const Color lightTextPrimary = Color(0xFF222222);  // Rich Ink Primary
  static const Color lightTextSecondary = Color(0xFF484848);// Soft Ink
  static const Color lightTextMuted = Color(0xFF717171);    // Airbnb Muted Text

  // --- Master Dark Theme Palette (OLED Obsidian Multi-layered Depth) ---
  static const Color darkBackground = Color(0xFF080C0E);        // Deep Obsidian Canvas
  static const Color darkSurfaceCard = Color(0xFF12161A);       // Card Surface
  static const Color darkSurfaceSubtle = Color(0xFF1A2026);     // Tactile Inner Container
  static const Color darkSurfaceElevated = Color(0xFF222B34);   // Elevated Modals & Sheets
  static const Color darkBorderSubtle = Color(0x24FFFFFF);      // Luminous Glass Border
  static const Color darkBorderStrong = Color(0x40FFFFFF);      // Active Rings
  static const Color darkTextPrimary = Color(0xFFFFFFFF);       // Pure High-Contrast White
  static const Color darkTextSecondary = Color(0xFFB0B0B0);     // Readable Silver
  static const Color darkTextMuted = Color(0xFF717171);         // Crisp Subtext & Metadata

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
}
