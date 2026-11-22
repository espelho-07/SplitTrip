import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_colors.dart';

/// Refined typographic hierarchy for Kith inspired by Airbnb's design system.
/// Uses Inter for crisp readability and tabular numerals for financial precision.
class AppTypography {
  AppTypography._();

  static const List<String> _fontFallbacks = [
    'Noto Sans',
    'Noto Sans Devanagari',
    'Noto Sans Tamil',
    'Noto Sans Telugu',
    'Noto Sans Kannada',
    'Noto Sans Bengali',
    'Noto Sans Gurmukhi',
    'Noto Sans Gujarati',
    'Noto Sans Oriya',
    'Noto Sans Malayalam',
    'Roboto',
    'sans-serif',
  ];

  // --- Display & Hero (Airbnb Display Spec: 28px/36px, 600 weight, -1.0 tracking) ---
  static TextStyle displayHero({required bool isDark}) => GoogleFonts.inter(
    fontSize: 32,
    fontWeight: FontWeight.w700,
    letterSpacing: -1.0,
    height: 1.15,
    color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle titleLarge({required bool isDark}) => GoogleFonts.inter(
    fontSize: 24,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.4,
    height: 1.25,
    color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle titleMedium({required bool isDark}) => GoogleFonts.inter(
    fontSize: 18,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
    height: 1.3,
    color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle titleSmall({required bool isDark}) => GoogleFonts.inter(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
    height: 1.35,
    color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  // --- Body Copy (Airbnb Body Spec: 14px / 400 weight, 1.5 line height) ---
  static TextStyle bodyLarge({required bool isDark}) => GoogleFonts.inter(
    fontSize: 16,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
    height: 1.5,
    color: isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary,
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle bodyMedium({required bool isDark}) => GoogleFonts.inter(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.0,
    height: 1.5,
    color: isDark ? AppColors.darkTextSecondary : AppColors.inkSoft,
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle bodySmall({required bool isDark}) => GoogleFonts.inter(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.0,
    height: 1.4,
    color: isDark ? AppColors.darkTextMuted : AppColors.inkMuted,
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  // --- Financial Figures & Tabular Amounts (Airbnb Price Spec: 700 weight, Tabular Figures) ---
  static TextStyle moneyHero({required bool isDark, Color? overrideColor}) => GoogleFonts.inter(
    fontSize: 32,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.8,
    fontFeatures: const [FontFeature.tabularFigures()],
    color: overrideColor ?? (isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary),
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle moneyLarge({required bool isDark, Color? overrideColor}) => GoogleFonts.inter(
    fontSize: 22,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    fontFeatures: const [FontFeature.tabularFigures()],
    color: overrideColor ?? (isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary),
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle moneyMedium({required bool isDark, Color? overrideColor}) => GoogleFonts.inter(
    fontSize: 16,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
    fontFeatures: const [FontFeature.tabularFigures()],
    color: overrideColor ?? (isDark ? AppColors.darkTextPrimary : AppColors.inkPrimary),
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle moneySmall({required bool isDark, Color? overrideColor}) => GoogleFonts.inter(
    fontSize: 13,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.0,
    fontFeatures: const [FontFeature.tabularFigures()],
    color: overrideColor ?? (isDark ? AppColors.darkTextSecondary : AppColors.inkMuted),
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  // --- Badges, Buttons & Labels ---
  static TextStyle buttonText({Color? color}) => GoogleFonts.inter(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
    color: color ?? Colors.white,
  ).copyWith(fontFamilyFallback: _fontFallbacks);

  static TextStyle badgeText({Color? color}) => GoogleFonts.inter(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.2,
    color: color ?? AppColors.rauschPrimary,
  ).copyWith(fontFamilyFallback: _fontFallbacks);
}
