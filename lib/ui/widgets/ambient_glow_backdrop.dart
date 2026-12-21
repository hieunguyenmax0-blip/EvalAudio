import 'dart:io';
import 'dart:ui' as ui;

import 'package:eval_audio/ui/theme/cover_color_extractor.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';

/// Inherited ambient theme scope exposed by [AmbientGlowBackdrop] so Bento cards,
/// sidebars, and nav bars smoothly shift from opaque obsidian to translucent
/// tinted glass whenever Ambient Glow is active.
class AmbientSurfaceScope extends InheritedWidget {
  const AmbientSurfaceScope({
    super.key,
    required this.enabled,
    required this.palette,
    this.pureOledBlack = false,
    required super.child,
  });

  final bool enabled;
  final AmbientPalette palette;
  final bool pureOledBlack;

  static AmbientSurfaceScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AmbientSurfaceScope>();
  }

  /// Translucent atmospheric glass fill for Bento cards (hero card is lighter
  /// so the blurred album art breathes visibly behind the vinyl disc).
  Color cardFill({bool hero = false}) {
    if (!enabled) {
      return pureOledBlack ? const Color(0xFF070709) : EvalColors.surface;
    }
    final tintedBase = Color.lerp(
          const Color(0xFF0B0C10),
          palette.bottomWash,
          0.36,
        ) ??
        const Color(0xFF0B0C10);
    return tintedBase.withAlpha(hero ? 104 : 138);
  }

  /// Translucent chrome surface for desktop sidebar, mini-player & bottom nav.
  Color chromeFill() {
    if (!enabled) {
      return pureOledBlack ? const Color(0xFF050507) : EvalColors.surface;
    }
    final tintedBase = Color.lerp(
          const Color(0xFF0A0B0E),
          palette.bottomWash,
          0.32,
        ) ??
        const Color(0xFF0A0B0E);
    return tintedBase.withAlpha(156);
  }

  /// Luminous hairline border that catches the cover's ambient tint cleanly.
  Color borderColor({bool isActive = false}) {
    if (!enabled) {
      return isActive
          ? EvalColors.accent.withAlpha(115)
          : (pureOledBlack ? const Color(0xFF1A1A1E) : EvalColors.border);
    }
    if (isActive) {
      return Color.lerp(palette.primary, Colors.white, 0.20)!.withAlpha(150);
    }
    return Colors.white.withAlpha(30);
  }

  /// Subtle dot-grid color that shimmers delicately over the blurred cover art.
  Color dotGridColor() {
    if (!enabled) {
      return pureOledBlack ? const Color(0xFF0F0F12) : const Color(0xFF19191C);
    }
    return Colors.white.withAlpha(17);
  }

  @override
  bool updateShouldNotify(AmbientSurfaceScope oldWidget) {
    return enabled != oldWidget.enabled ||
        palette != oldWidget.palette ||
        pureOledBlack != oldWidget.pureOledBlack;
  }
}

/// Full-bleed atmospheric cover-art backdrop inspired by Symfonium / Apple Music
/// fused with Nothing OS dark hardware legibility.
///
/// Combines:
/// 1. Smoothly animated 3-stop vertical palette wash (`topWash` -> `bottomWash`)
/// 2. Real zoomed, heavily blurred `96px` downsampled cover art inside a
///    `RepaintBoundary` (ultra-lightweight on GPU, captures authentic sky/moss/
///    neon/painterly gradients directly from the album cover!)
/// 3. Balanced cinematic contrast scrim keeping white text razor sharp.
class AmbientGlowBackdrop extends StatelessWidget {
  const AmbientGlowBackdrop({
    super.key,
    required this.palette,
    required this.enabled,
    required this.child,
    this.coverPath,
    this.isRemoteCover = false,
    this.isPlaying = false,
    this.immersive = false,
    this.pureOledBlack = false,
  });

  final AmbientPalette palette;
  final bool enabled;
  final String? coverPath;
  final bool isRemoteCover;
  final bool isPlaying;
  final bool immersive;
  final bool pureOledBlack;
  final Widget child;

  bool get _hasLocalCover {
    if (!enabled || isRemoteCover) return false;
    final path = coverPath;
    if (path == null || path.isEmpty) return false;
    if (path.startsWith('http://') || path.startsWith('https://')) return false;
    return File(path).existsSync();
  }

  @override
  Widget build(BuildContext context) {
    final offBase = pureOledBlack ? Colors.black : EvalColors.background;
    final targetTop = enabled ? palette.topWash : offBase;
    final targetMid = enabled
        ? (Color.lerp(palette.topWash, palette.bottomWash, 0.52) ??
            palette.bottomWash)
        : offBase;
    final targetBottom = enabled ? palette.bottomWash : offBase;
    final targetAccent = enabled
        ? palette.primary.withAlpha(
            immersive
                ? (isPlaying ? 96 : 74)
                : (isPlaying ? 74 : 56),
          )
        : Colors.transparent;

    final hasLocalCover = _hasLocalCover;

    return AmbientSurfaceScope(
      enabled: enabled,
      palette: palette,
      pureOledBlack: pureOledBlack,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: targetTop),
        duration: const Duration(milliseconds: 750),
        curve: Curves.easeOutCubic,
        builder: (context, topColor, _) {
          return TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: targetBottom),
            duration: const Duration(milliseconds: 850),
            curve: Curves.easeOutCubic,
            builder: (context, bottomColor, _) {
              final resolvedTop = topColor ?? EvalColors.background;
              final resolvedBottom = bottomColor ?? EvalColors.background;
              final resolvedMid =
                  Color.lerp(resolvedTop, resolvedBottom, 0.52) ?? targetMid;

              return DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [resolvedTop, resolvedMid, resolvedBottom],
                    stops: const [0.0, 0.48, 1.0],
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Real blurred cover-art wash (downsampled to 96px for 60fps GPU speed).
                    if (enabled)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: RepaintBoundary(
                            child: ClipRect(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 750),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                child: hasLocalCover
                                    ? _BlurredCoverLayer(
                                        key: ValueKey('blur_$coverPath'),
                                        coverPath: coverPath!,
                                        opacity: immersive ? 0.82 : 0.72,
                                      )
                                    : const SizedBox.expand(
                                        key: ValueKey('blur_none'),
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),

                    // Soft radial color bloom tying cover tone to top-left stage.
                    if (enabled)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: TweenAnimationBuilder<Color?>(
                            tween: ColorTween(end: targetAccent),
                            duration: const Duration(milliseconds: 800),
                            curve: Curves.easeOutCubic,
                            builder: (context, accentBloom, _) {
                              return DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: RadialGradient(
                                    center: const Alignment(-0.35, -0.45),
                                    radius: 1.25,
                                    colors: [
                                      accentBloom ?? Colors.transparent,
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),

                    // Balanced filmic scrim ensuring crisp white typography & LEDs.
                    if (enabled)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: immersive
                                    ? [
                                        Colors.black.withAlpha(78),
                                        Colors.black.withAlpha(108),
                                        Colors.black.withAlpha(176),
                                      ]
                                    : [
                                        Colors.black.withAlpha(92),
                                        Colors.black.withAlpha(118),
                                        Colors.black.withAlpha(168),
                                      ],
                                stops: const [0.0, 0.50, 1.0],
                              ),
                            ),
                          ),
                        ),
                      ),

                    child,
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _BlurredCoverLayer extends StatelessWidget {
  const _BlurredCoverLayer({
    super.key,
    required this.coverPath,
    required this.opacity,
  });

  final String coverPath;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: Opacity(
        opacity: opacity,
        child: Transform.scale(
          scale: 1.26,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 44,
              sigmaY: 44,
              tileMode: TileMode.clamp,
            ),
            child: Image(
              image: ResizeImage(
                FileImage(File(coverPath)),
                width: 96,
              ),
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
  }
}
