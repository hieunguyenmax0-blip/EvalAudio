import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';

/// Harmonious cover-art ambient palette combining vibrant accent hues with
/// natural top-to-bottom atmospheric wash colors (like Symfonium / Apple Music).
class AmbientPalette {
  const AmbientPalette({
    required this.primary,
    required this.secondary,
    Color? topWash,
    Color? bottomWash,
  })  : _topWash = topWash,
        _bottomWash = bottomWash;

  static const AmbientPalette fallbackRed = AmbientPalette(
    primary: EvalColors.accent,
    secondary: Color(0xFF4A1B29),
    topWash: Color(0xFF33181C),
    bottomWash: Color(0xFF120C0E),
  );

  static const AmbientPalette fallbackGold = AmbientPalette(
    primary: EvalColors.hiResGold,
    secondary: Color(0xFF3B2C16),
    topWash: Color(0xFF322818),
    bottomWash: Color(0xFF13100C),
  );

  final Color primary;
  final Color secondary;
  final Color? _topWash;
  final Color? _bottomWash;

  /// Soft filmic atmospheric tint for the upper half of the screen.
  Color get topWash => _topWash ?? _deriveTopWash(primary);

  /// Deep grounding atmospheric tint for the lower half of the screen.
  Color get bottomWash => _bottomWash ?? _deriveBottomWash(secondary);

  static Color _deriveTopWash(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withSaturation((hsl.saturation * 0.58).clamp(0.10, 0.48))
        .withLightness(0.28)
        .toColor();
  }

  static Color _deriveBottomWash(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withSaturation((hsl.saturation * 0.50).clamp(0.08, 0.42))
        .withLightness(0.11)
        .toColor();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AmbientPalette &&
          other.primary == primary &&
          other.secondary == secondary &&
          other.topWash == topWash &&
          other.bottomWash == bottomWash);

  @override
  int get hashCode => Object.hash(primary, secondary, topWash, bottomWash);
}

/// Zero-dependency, ultra-fast (<2ms) cover art palette extractor using
/// Flutter's native `dart:ui` downsampled 24x24 codec.
class CoverColorExtractor {
  CoverColorExtractor._();

  static final Map<String, AmbientPalette> _cache = {};

  static AmbientPalette fallbackFor({required bool isLossless}) =>
      isLossless ? AmbientPalette.fallbackGold : AmbientPalette.fallbackRed;

  /// Extracts (and caches) a dark-UI-friendly [AmbientPalette] from a local
  /// cover image file. Returns [fallbackFor] cleanly if missing or unreadable.
  static Future<AmbientPalette> extractFromFile(
    String? coverPath, {
    required bool isLossless,
  }) async {
    if (coverPath == null ||
        coverPath.isEmpty ||
        coverPath.startsWith('http://') ||
        coverPath.startsWith('https://')) {
      return fallbackFor(isLossless: isLossless);
    }

    final cached = _cache[coverPath];
    if (cached != null) return cached;

    try {
      final file = File(coverPath);
      if (!file.existsSync()) {
        return fallbackFor(isLossless: isLossless);
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        return fallbackFor(isLossless: isLossless);
      }

      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 24,
        targetHeight: 24,
      );
      final frame = await codec.getNextFrame();
      final byteData = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      frame.image.dispose();
      codec.dispose();

      if (byteData == null) {
        return fallbackFor(isLossless: isLossless);
      }

      final palette = extractFromRgbaBytes(
        byteData.buffer.asUint8List(),
        isLossless: isLossless,
      );
      if (_cache.length > 200) {
        _cache.clear();
      }
      _cache[coverPath] = palette;
      return palette;
    } catch (_) {
      return fallbackFor(isLossless: isLossless);
    }
  }

  /// Pure deterministic RGBA bucket sampler (12 hue buckets + top/bottom
  /// spatial averages) so both vivid anime/pop covers and subtle painterly
  /// covers (like Van Gogh, indie, or jazz) produce authentic full-screen washes.
  static AmbientPalette extractFromRgbaBytes(
    Uint8List rgba, {
    bool isLossless = false,
  }) {
    if (rgba.length < 4) return fallbackFor(isLossless: isLossless);

    final totalPixels = rgba.length ~/ 4;
    final splitPixel = totalPixels ~/ 2;

    // 12 hue buckets (30 degrees each) accumulating weighted RGB.
    final weightSum = List<double>.filled(12, 0.0);
    final rSum = List<double>.filled(12, 0.0);
    final gSum = List<double>.filled(12, 0.0);
    final bSum = List<double>.filled(12, 0.0);

    var fallbackR = 0.0;
    var fallbackG = 0.0;
    var fallbackB = 0.0;
    var fallbackCount = 0;

    var topR = 0.0;
    var topG = 0.0;
    var topB = 0.0;
    var topCount = 0;

    var botR = 0.0;
    var botG = 0.0;
    var botB = 0.0;
    var botCount = 0;

    for (var px = 0; px < totalPixels; px++) {
      final i = px * 4;
      final r = rgba[i];
      final g = rgba[i + 1];
      final b = rgba[i + 2];
      final a = rgba[i + 3];
      if (a < 180) continue;

      final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));

      // Accumulate natural top & bottom spatial tones (skip only pure pitch-black).
      if (hsv.value >= 0.08) {
        if (px < splitPixel) {
          topR += r;
          topG += g;
          topB += b;
          topCount++;
        } else {
          botR += r;
          botG += g;
          botB += b;
          botCount++;
        }
      }

      // Skip near-black and blown-out white pixels for hue buckets.
      if (hsv.value < 0.14 || (hsv.value > 0.96 && hsv.saturation < 0.08)) {
        continue;
      }

      fallbackR += r;
      fallbackG += g;
      fallbackB += b;
      fallbackCount++;

      // Favor saturated, mid-bright hues for ambient accent.
      final vibrancy = (hsv.saturation * 0.78 + 0.22) *
          (1.0 - (hsv.value - 0.62).abs() * 0.55);
      final bucket = ((hsv.hue / 30.0).floor()) % 12;

      weightSum[bucket] += vibrancy;
      rSum[bucket] += r * vibrancy;
      gSum[bucket] += g * vibrancy;
      bSum[bucket] += b * vibrancy;
    }

    final ranked = List<int>.generate(12, (i) => i)
      ..sort((a, b) => weightSum[b].compareTo(weightSum[a]));

    Color? primary;
    Color? secondary;

    if (weightSum[ranked[0]] > 0.01) {
      final b0 = ranked[0];
      primary = _polishForDarkBackdrop(
        Color.fromARGB(
          255,
          (rSum[b0] / weightSum[b0]).round().clamp(0, 255),
          (gSum[b0] / weightSum[b0]).round().clamp(0, 255),
          (bSum[b0] / weightSum[b0]).round().clamp(0, 255),
        ),
      );

      // Choose a secondary bucket at least 2 hue steps (60 deg) away if available.
      for (final idx in ranked.skip(1)) {
        if (weightSum[idx] <= 0.01) break;
        final dist = (idx - b0).abs();
        final circularDist = dist > 6 ? 12 - dist : dist;
        if (circularDist >= 2) {
          secondary = _polishForDarkBackdrop(
            Color.fromARGB(
              255,
              (rSum[idx] / weightSum[idx]).round().clamp(0, 255),
              (gSum[idx] / weightSum[idx]).round().clamp(0, 255),
              (bSum[idx] / weightSum[idx]).round().clamp(0, 255),
            ),
          );
          break;
        }
      }
    }

    if (primary == null) {
      if (fallbackCount > 0) {
        primary = _polishForDarkBackdrop(
          Color.fromARGB(
            255,
            (fallbackR / fallbackCount).round().clamp(0, 255),
            (fallbackG / fallbackCount).round().clamp(0, 255),
            (fallbackB / fallbackCount).round().clamp(0, 255),
          ),
        );
      } else {
        return fallbackFor(isLossless: isLossless);
      }
    }

    secondary ??= _shiftHue(primary, 36.0);

    // Derive natural top/bottom atmospheric washes from spatial image halves.
    final rawTop = topCount > 0
        ? Color.fromARGB(
            255,
            (topR / topCount).round().clamp(0, 255),
            (topG / topCount).round().clamp(0, 255),
            (topB / topCount).round().clamp(0, 255),
          )
        : primary;
    final rawBottom = botCount > 0
        ? Color.fromARGB(
            255,
            (botR / botCount).round().clamp(0, 255),
            (botG / botCount).round().clamp(0, 255),
            (botB / botCount).round().clamp(0, 255),
          )
        : secondary;

    final topWash = _shapeAtmosphericWash(
      Color.lerp(rawTop, primary, 0.28) ?? rawTop,
      targetLightness: 0.30,
      maxSaturation: 0.50,
    );
    final bottomWash = _shapeAtmosphericWash(
      Color.lerp(rawBottom, secondary, 0.22) ?? rawBottom,
      targetLightness: 0.13,
      maxSaturation: 0.45,
    );

    return AmbientPalette(
      primary: primary,
      secondary: secondary,
      topWash: topWash,
      bottomWash: bottomWash,
    );
  }

  static Color _polishForDarkBackdrop(Color color) {
    final hsv = HSVColor.fromColor(color);
    // Keep subtly desaturated painterly covers authentic while enriching vivid art.
    final sat = hsv.saturation < 0.10
        ? hsv.saturation.clamp(0.05, 0.18)
        : hsv.saturation.clamp(0.32, 0.86);
    final val = hsv.value.clamp(0.48, 0.86);
    return hsv.withSaturation(sat).withValue(val).toColor();
  }

  static Color _shapeAtmosphericWash(
    Color color, {
    required double targetLightness,
    required double maxSaturation,
  }) {
    final hsl = HSLColor.fromColor(color);
    final sat = hsl.saturation.clamp(0.06, maxSaturation);
    final light = (hsl.lightness * 0.38 + targetLightness * 0.62)
        .clamp(targetLightness - 0.05, targetLightness + 0.08);
    return hsl.withSaturation(sat).withLightness(light).toColor();
  }

  static Color _shiftHue(Color color, double degrees) {
    final hsv = HSVColor.fromColor(color);
    final nextHue = (hsv.hue + degrees) % 360.0;
    return hsv
        .withHue(nextHue)
        .withValue((hsv.value * 0.78).clamp(0.32, 0.72))
        .toColor();
  }
}
