import 'package:flutter/material.dart';

/// Tactile Matte Charcoal (#181A1B) + Tech Glyph Dot-Matrix design tokens for EvalAudio.
abstract final class EvalColors {
  static const Color background = Color(0xFF111315);
  static const Color surface = Color(0xFF181A1B);
  static const Color surfaceElevated = Color(0xFF212426);
  static const Color border = Color(0xFF2B2F32);
  static const Color borderActive = Color(0xFF3F4449);
  static const Color dotMatrix = Color(0xFF24282B);

  static const Color textPrimary = Color(0xFFF5F5F5);
  static const Color textSecondary = Color(0xFF94989E);
  static const Color textMuted = Color(0xFF5A5F66);

  static const Color accent = Color(0xFFFF3B30);
  static const Color accentSoft = Color(0x29FF3B30);
  static const Color hiResGold = Color(0xFFFFB800);
}

abstract final class EvalTheme {
  static const String monoFontFamily = 'Space Mono';
  static const List<String> monoFallbacks = [
    'Consolas',
    'JetBrains Mono',
    'IBM Plex Mono',
    'Courier New',
    'monospace',
  ];

  static const String sansFontFamily = 'Inter';
  static const List<String> sansFallbacks = [
    'Segoe UI',
    'Roboto',
    'Noto Sans',
    'sans-serif',
  ];

  static TextStyle monoStyle({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color color = EvalColors.textPrimary,
    double letterSpacing = 0.8,
  }) {
    return TextStyle(
      fontFamily: monoFontFamily,
      fontFamilyFallback: monoFallbacks,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static TextStyle lyricsStyle({
    double fontSize = 17,
    FontWeight fontWeight = FontWeight.w600,
    Color color = EvalColors.textPrimary,
    double height = 1.4,
    double letterSpacing = 0.1,
  }) {
    return TextStyle(
      fontFamily: sansFontFamily,
      fontFamilyFallback: const [
        'Space Mono',
        'Segoe UI',
        'Roboto',
        'sans-serif',
      ],
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: EvalColors.background,
      textTheme: base.textTheme.apply(
        fontFamily: sansFontFamily,
        fontFamilyFallback: sansFallbacks,
        bodyColor: EvalColors.textPrimary,
        displayColor: EvalColors.textPrimary,
      ),
      colorScheme: const ColorScheme.dark(
        surface: EvalColors.surface,
        primary: EvalColors.accent,
        onPrimary: Colors.white,
        secondary: EvalColors.textSecondary,
        onSurface: EvalColors.textPrimary,
        outline: EvalColors.border,
      ),
      dividerColor: EvalColors.border,
      sliderTheme: SliderThemeData(
        activeTrackColor: EvalColors.accent,
        inactiveTrackColor: EvalColors.border,
        thumbColor: EvalColors.textPrimary,
        overlayColor: EvalColors.accentSoft,
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
      ),
      iconTheme: const IconThemeData(color: EvalColors.textPrimary),
    );
  }
}
