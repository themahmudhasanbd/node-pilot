import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Ultra-refined sysadmin & developer grade design system (inspired by Linear & Raycast).
/// Clean, mature, deep depth with ambient shadows, zero-harsh-borders, stylish typography.
class AppColors {
  // ── Dark Palette (Obsidian Depth & Ambient Elevation) ──
  static const bgDark = Color(0xFF07090E);
  static const surfaceDark = Color(0xFF0E131E);
  static const cardDark = Color(0xFF131A29);
  static const cardElevatedDark = Color(0xFF1B2438);
  // Ultra-subtle border (6% opacity) that never creates harsh grey lines
  static const borderDark = Color(0x0FFFFFFF);
  static const textPrimaryDark = Color(0xFFF8FAFC);
  static const textSecondaryDark = Color(0xFF94A3B8);
  static const textMutedDark = Color(0xFF64748B);

  // ── Light Palette (Studio Paper & Soft Shadows) ──
  static const bgLight = Color(0xFFF8FAFC);
  static const surfaceLight = Color(0xFFFFFFFF);
  static const cardLight = Color(0xFFFFFFFF);
  static const cardElevatedLight = Color(0xFFF1F5F9);
  static const borderLight = Color(0x0D000000);
  static const textPrimaryLight = Color(0xFF0F172A);
  static const textSecondaryLight = Color(0xFF475569);
  static const textMutedLight = Color(0xFF94A3B8);

  // ── Static constants (Dark fallback for existing callers) ──
  static const bg = bgDark;
  static const surface = surfaceDark;
  static const card = cardDark;
  static const cardGlass = Color(0xE6131A29);
  static const border = borderDark;
  static const borderHighlight = Color(0xFF3B82F6);
  static const textPrimary = textPrimaryDark;
  static const textSecondary = textSecondaryDark;
  static const textMuted = textMutedDark;

  // ── Mature Semantic Colors (Strictly functional, no random rainbows) ──
  static const primary = Color(0xFF3B82F6); // Electric Blue
  static const primaryGlow = Color(0x263B82F6);
  static const accent = Color(0xFF0EA5E9); // Sky Cyan
  static const accentGlow = Color(0x260EA5E9);
  static const success = Color(0xFF10B981); // Emerald Active
  static const danger = Color(0xFFEF4444); // Crimson Error
  static const warning = Color(0xFFF59E0B); // Amber Alert

  // ── Contextual Theme Helpers ──
  static Color bgOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? bgDark : bgLight;

  static Color surfaceOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? surfaceDark : surfaceLight;

  static Color cardOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? cardDark : cardLight;

  static Color cardElevatedOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? cardElevatedDark : cardElevatedLight;

  static Color borderOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? borderDark : borderLight;

  static Color textPrimaryOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? textPrimaryDark : textPrimaryLight;

  static Color textSecondaryOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? textSecondaryDark : textSecondaryLight;

  static Color textMutedOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? textMutedDark : textMutedLight;

  /// High-end layered depth shadow (replaces harsh line borders with optical depth)
  static List<BoxShadow> shadowOf(BuildContext context, {double elevation = 1.0}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (isDark) {
      return [
        BoxShadow(
          color: Colors.black.withValues(alpha: (0.35 * elevation).clamp(0.0, 0.9)),
          blurRadius: 14 * elevation,
          offset: Offset(0, 4 * elevation),
          spreadRadius: 0,
        ),
      ];
    } else {
      return [
        BoxShadow(
          color: const Color(0xFF0F172A).withValues(alpha: (0.07 * elevation).clamp(0.0, 0.4)),
          blurRadius: 12 * elevation,
          offset: Offset(0, 3 * elevation),
          spreadRadius: 0,
        ),
      ];
    }
  }
}

class AppTheme {
  /// Dark Theme (Pro Developer Obsidian & Slate)
  static ThemeData get dark {
    final base = ThemeData.dark(useMaterial3: true);
    final textTheme = GoogleFonts.plusJakartaSansTextTheme(base.textTheme).apply(
      bodyColor: AppColors.textPrimaryDark,
      displayColor: AppColors.textPrimaryDark,
    );

    return base.copyWith(
      scaffoldBackgroundColor: AppColors.bgDark,
      colorScheme: base.colorScheme.copyWith(
        primary: AppColors.primary,
        secondary: AppColors.accent,
        surface: AppColors.surfaceDark,
        error: AppColors.danger,
        onPrimary: Colors.white,
        onSurface: AppColors.textPrimaryDark,
        outline: AppColors.borderDark,
      ),
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.bgDark,
        elevation: 0,
        centerTitle: false,
        scrolledUnderElevation: 0,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          fontSize: 18,
          letterSpacing: -0.3,
          color: AppColors.textPrimaryDark,
          fontFamily: 'PlusJakartaSans',
        ),
        iconTheme: const IconThemeData(color: AppColors.textPrimaryDark),
      ),
      cardTheme: CardThemeData(
        color: AppColors.cardDark,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide.none, // Ban harsh visible line borders
        ),
        margin: EdgeInsets.zero,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surfaceDark,
        hintStyle: const TextStyle(color: AppColors.textMutedDark, fontSize: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          minimumSize: const Size(64, 46),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimaryDark,
          minimumSize: const Size(64, 46),
          side: const BorderSide(color: Color(0x1AFFFFFF), width: 1),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      dividerColor: const Color(0x0FFFFFFF),
    );
  }

  /// Light Theme (Clean Studio Paper & Slate)
  static ThemeData get light {
    final base = ThemeData.light(useMaterial3: true);
    final textTheme = GoogleFonts.plusJakartaSansTextTheme(base.textTheme).apply(
      bodyColor: AppColors.textPrimaryLight,
      displayColor: AppColors.textPrimaryLight,
    );

    return base.copyWith(
      scaffoldBackgroundColor: AppColors.bgLight,
      colorScheme: base.colorScheme.copyWith(
        primary: const Color(0xFF2563EB),
        secondary: const Color(0xFF0284C7),
        surface: AppColors.surfaceLight,
        error: const Color(0xFFDC2626),
        onPrimary: Colors.white,
        onSurface: AppColors.textPrimaryLight,
        outline: AppColors.borderLight,
      ),
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.bgLight,
        elevation: 0,
        centerTitle: false,
        scrolledUnderElevation: 0,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          fontSize: 18,
          letterSpacing: -0.3,
          color: AppColors.textPrimaryLight,
          fontFamily: 'PlusJakartaSans',
        ),
        iconTheme: const IconThemeData(color: AppColors.textPrimaryLight),
      ),
      cardTheme: CardThemeData(
        color: AppColors.cardLight,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide.none, // Ban harsh visible line borders
        ),
        margin: EdgeInsets.zero,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFF1F5F9),
        hintStyle: const TextStyle(color: AppColors.textMutedLight, fontSize: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF2563EB),
          foregroundColor: Colors.white,
          minimumSize: const Size(64, 46),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimaryLight,
          minimumSize: const Size(64, 46),
          side: const BorderSide(color: Color(0x14000000), width: 1),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      dividerColor: const Color(0x0D000000),
    );
  }
}
