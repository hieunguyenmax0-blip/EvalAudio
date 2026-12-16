import 'package:flutter/material.dart';

/// Tactile Dark Hardware + Dot-Matrix design tokens for EvalAudio.
abstract final class EvalColors {
  static const Color background = Color(0xFF0D0D0D);
  static const Color surface = Color(0xFF141414);
  static const Color surfaceElevated = Color(0xFF1C1C1E);
  static const Color border = Color(0xFF262626);
  static const Color borderActive = Color(0xFF3A3A3C);

  static const Color textPrimary = Color(0xFFF5F5F5);
  static const Color textSecondary = Color(0xFF8E8E93);
  static const Color textMuted = Color(0xFF525257);

  static const Color accent = Color(0xFFFF3B30);
  static const Color accentSoft = Color(0x29FF3B30);
  static const Color hiResGold = Color(0xFFFFB800);
}

abstract final class EvalTheme {
  static const String monoFontFamily = 'Consolas';
  static const List<String> monoFallbacks = [
    'JetBrains Mono',
    'IBM Plex Mono',
    'Courier New',
    'monospace',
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

  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: EvalColors.background,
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
