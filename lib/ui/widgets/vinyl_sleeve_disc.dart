import 'dart:io';
import 'dart:math' as math;

import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';

/// Tactile Nothing OS / Audiophile **Vinyl Album Sleeve + Sliding Rotating Disc**.
///
/// - Displays the song's cover art on the front square sleeve AND automatically
///   mirrors the exact same cover art onto the spinning vinyl disc's center label.
/// - When **paused**, the vinyl disc rests tucked inside the sleeve (peeking ~14%).
/// - When **playing**, the disc smoothly slides **halfway out (~52%)** with a
///   spring curve and spins smoothly at a speed proportional to [playbackRate].
class VinylSleeveDisc extends StatefulWidget {
  const VinylSleeveDisc({
    super.key,
    required this.isPlaying,
    this.coverPath,
    this.isRemoteCover = false,
    this.badge = 'EVAL',
    this.isLossless = false,
    this.playbackRate = 1.0,
    this.sleeveSize = 148,
    this.onTap,
  });

  final bool isPlaying;
  final String? coverPath;
  final bool isRemoteCover;
  final String badge;
  final bool isLossless;
  final double playbackRate;
  final double sleeveSize;
  final VoidCallback? onTap;

  @override
  State<VinylSleeveDisc> createState() => _VinylSleeveDiscState();
}

class _VinylSleeveDiscState extends State<VinylSleeveDisc>
    with TickerProviderStateMixin {
  late final AnimationController _slideController;
  late final AnimationController _spinController;
  bool _isHovered = false;

  Duration _spinDurationForRate(double rate) {
    final safeRate = rate.clamp(0.5, 3.0);
    return Duration(milliseconds: (9000 / safeRate).round());
  }

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
      reverseDuration: const Duration(milliseconds: 420),
      value: widget.isPlaying ? 1.0 : 0.0,
    );
    _spinController = AnimationController(
      vsync: this,
      duration: _spinDurationForRate(widget.playbackRate),
    );
    if (widget.isPlaying) {
      _spinController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant VinylSleeveDisc oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        _slideController.forward();
        if (!_spinController.isAnimating) {
          _spinController.repeat();
        }
      } else {
        _slideController.reverse();
        if (_spinController.isAnimating) {
          _spinController.stop(canceled: false);
        }
      }
    }

    if ((widget.playbackRate - oldWidget.playbackRate).abs() > 0.01) {
      final currentAngle = _spinController.value;
      _spinController.duration = _spinDurationForRate(widget.playbackRate);
      if (widget.isPlaying) {
        _spinController.repeat(min: 0.0, max: 1.0);
        _spinController.value = currentAngle;
      }
    }
  }

  @override
  void dispose() {
    _slideController.dispose();
    _spinController.dispose();
    super.dispose();
  }

  bool get _hasValidCover {
    final path = widget.coverPath;
    if (path == null || path.isEmpty) return false;
    if (widget.isRemoteCover) return true;
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  Widget _buildCoverImage({required Widget fallback, required String keyPrefix}) {
    final path = widget.coverPath;
    if (!_hasValidCover || path == null) return fallback;

    return widget.isRemoteCover
        ? Image.network(
            path,
            key: ValueKey('${keyPrefix}_net_$path'),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback,
          )
        : Image.file(
            File(path),
            key: ValueKey('${keyPrefix}_file_$path'),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback,
          );
  }

  @override
  Widget build(BuildContext context) {
    final sleeve = widget.sleeveSize;
    final discSize = sleeve * 0.92;
    final maxReveal = discSize * 0.52; // Half-open vinyl reveal (~52%)
    final totalWidth = sleeve + maxReveal;

    final slideCurve = CurvedAnimation(
      parent: _slideController,
      curve: Curves.easeOutBack,
      reverseCurve: Curves.easeInOutCubic,
    );

    final badgeColor = widget.isLossless
        ? EvalColors.hiResGold
        : (widget.isPlaying ? EvalColors.accent : EvalColors.textPrimary);

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: SizedBox(
          width: totalWidth,
          height: sleeve,
          child: AnimatedBuilder(
            animation: Listenable.merge([slideCurve, _spinController]),
            builder: (context, _) {
              final slideProgress = slideCurve.value.clamp(0.0, 1.08);
              final hoverPeek = (!widget.isPlaying && _isHovered) ? 8.0 : 0.0;

              // Resting tucked inside sleeve (~14% peek), sliding smoothly to ~52% out.
              final restingLeft = sleeve - discSize + (discSize * 0.14);
              final openLeft = sleeve - discSize + maxReveal;
              final discLeft = (restingLeft +
                      (openLeft - restingLeft) * slideProgress +
                      hoverPeek)
                  .clamp(restingLeft, totalWidth - discSize + 4);
              final discTop = (sleeve - discSize) / 2;
              final rotationRadians = _spinController.value * 2 * math.pi;

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // 1. Sliding & Spinning Vinyl Disc (behind the sleeve)
                  Positioned(
                    left: discLeft,
                    top: discTop,
                    width: discSize,
                    height: discSize,
                    child: _SpinningVinylDisc(
                      size: discSize,
                      rotationRadians: rotationRadians,
                      isPlaying: widget.isPlaying,
                      isLossless: widget.isLossless,
                      badge: widget.badge,
                      coverKey: widget.coverPath,
                      coverImage: _hasValidCover
                          ? _buildCoverImage(
                              keyPrefix: 'disc',
                              fallback: _DiscFallbackLabel(
                                badge: widget.badge,
                                isPlaying: widget.isPlaying,
                                isLossless: widget.isLossless,
                              ),
                            )
                          : null,
                    ),
                  ),

                  // 2. Front Album Sleeve (casts realistic depth shadow over the disc)
                  Positioned(
                    left: 0,
                    top: 0,
                    width: sleeve,
                    height: sleeve,
                    child: AnimatedScale(
                      scale: widget.isPlaying
                          ? 1.015
                          : (_isHovered ? 1.01 : 1.0),
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          color: EvalColors.background,
                          boxShadow: [
                            // Realistic depth shadow cast onto the emerging vinyl disc
                            BoxShadow(
                              color: Colors.black.withAlpha(175),
                              blurRadius: 18,
                              offset: const Offset(6, 5),
                            ),
                            BoxShadow(
                              color: Colors.black.withAlpha(90),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // Smooth crossfade whenever track or cover art updates
                              AnimatedSwitcher(
                                duration: const Duration(milliseconds: 320),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                child: _hasValidCover
                                    ? SizedBox.expand(
                                        key: ValueKey(
                                          'sleeve_${widget.coverPath}',
                                        ),
                                        child: _buildCoverImage(
                                          keyPrefix: 'sleeve',
                                          fallback: _SleeveFallbackJacket(
                                            badge: widget.badge,
                                            isPlaying: widget.isPlaying,
                                            isLossless: widget.isLossless,
                                          ),
                                        ),
                                      )
                                    : _SleeveFallbackJacket(
                                        key: ValueKey(
                                          'fallback_${widget.badge}_${widget.isLossless}',
                                        ),
                                        badge: widget.badge,
                                        isPlaying: widget.isPlaying,
                                        isLossless: widget.isLossless,
                                      ),
                              ),

                              // Subtle vinyl sleeve spine crease on the left edge
                              Positioned(
                                left: 0,
                                top: 0,
                                bottom: 0,
                                width: 10,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          Colors.white.withAlpha(16),
                                          Colors.black.withAlpha(36),
                                          Colors.transparent,
                                        ],
                                        stops: const [0.0, 0.35, 1.0],
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                              // Format pill badge at bottom-left
                              Positioned(
                                left: 8,
                                bottom: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withAlpha(155),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: Colors.white.withAlpha(28),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    widget.badge,
                                    style: EvalTheme.monoStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w700,
                                      color: badgeColor,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SpinningVinylDisc extends StatelessWidget {
  const _SpinningVinylDisc({
    required this.size,
    required this.rotationRadians,
    required this.isPlaying,
    required this.isLossless,
    required this.badge,
    this.coverKey,
    this.coverImage,
  });

  final double size;
  final double rotationRadians;
  final bool isPlaying;
  final bool isLossless;
  final String badge;
  final String? coverKey;
  final Widget? coverImage;

  @override
  Widget build(BuildContext context) {
    final labelSize = size * 0.48;
    final spindleSize = size * 0.105;
    final accentColor = isLossless ? EvalColors.hiResGold : EvalColors.accent;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(155),
            blurRadius: 14,
            offset: const Offset(2, 4),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Vinyl grooves + Nothing OS dot-matrix rotating strobe + specular sheen
          CustomPaint(
            size: Size(size, size),
            painter: _VinylDiscPainter(
              rotationRadians: rotationRadians,
              isPlaying: isPlaying,
              accentColor: accentColor,
            ),
          ),

          // Auto-synced track cover art spinning smoothly inside the center label
          Transform.rotate(
            angle: rotationRadians,
            child: ClipOval(
              child: Container(
                width: labelSize,
                height: labelSize,
                color: EvalColors.surface,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: coverImage != null
                      ? SizedBox.expand(
                          key: ValueKey('disc_art_${coverKey ?? "none"}'),
                          child: coverImage!,
                        )
                      : _DiscFallbackLabel(
                          key: ValueKey('disc_fallback_$badge'),
                          badge: badge,
                          isPlaying: isPlaying,
                          isLossless: isLossless,
                        ),
                ),
              ),
            ),
          ),

          // Realistic center spindle ring & hole
          Container(
            width: spindleSize,
            height: spindleSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF0A0A0D),
              border: Border.all(
                color: Colors.white.withAlpha(42),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(150),
                  blurRadius: 3,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VinylDiscPainter extends CustomPainter {
  const _VinylDiscPainter({
    required this.rotationRadians,
    required this.isPlaying,
    required this.accentColor,
  });

  final double rotationRadians;
  final bool isPlaying;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;

    // Obsidian matte vinyl disc body
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: const [
            Color(0xFF17171C),
            Color(0xFF0C0C0F),
            Color(0xFF15151A),
            Color(0xFF08080A),
          ],
          stops: const [0.0, 0.56, 0.84, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );

    // Subtle stationary diagonal specular vinyl sheen (realistic studio reflection)
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.transparent,
            Colors.white.withAlpha(isPlaying ? 26 : 16),
            Colors.transparent,
            Colors.white.withAlpha(isPlaying ? 18 : 10),
            Colors.transparent,
          ],
          stops: const [0.15, 0.34, 0.50, 0.72, 0.88],
        ).createShader(Offset.zero & size),
    );
    canvas.restore();

    // Fine concentric vinyl micro-grooves
    final groovePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..color = Colors.white.withAlpha(16);
    for (var frac = 0.54; frac <= 0.93; frac += 0.065) {
      canvas.drawCircle(center, radius * frac, groovePaint);
    }

    // Nothing OS rotating dot-matrix strobe ring around the vinyl perimeter
    final dotRingRadius = radius * 0.83;
    const dotCount = 32;
    final dotPaint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < dotCount; i++) {
      final angle = (2 * math.pi * i / dotCount) + rotationRadians;
      final dx = center.dx + dotRingRadius * math.cos(angle);
      final dy = center.dy + dotRingRadius * math.sin(angle);

      final isStrobe = isPlaying && (i == 0 || i == 1 || i == 16);
      final isMajor = i % 4 == 0;
      if (isStrobe) {
        dotPaint.color = accentColor;
      } else if (isMajor) {
        dotPaint.color =
            isPlaying ? EvalColors.textPrimary.withAlpha(170) : EvalColors.borderActive;
      } else {
        dotPaint.color = const Color(0xFF28282F);
      }
      canvas.drawCircle(
        Offset(dx, dy),
        isStrobe ? 1.9 : (isMajor ? 1.35 : 1.0),
        dotPaint,
      );
    }

    // Barely-there dark edge bevel (no bright chalky rim)
    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = Colors.black.withAlpha(120),
    );
  }

  @override
  bool shouldRepaint(covariant _VinylDiscPainter oldDelegate) {
    return oldDelegate.rotationRadians != rotationRadians ||
        oldDelegate.isPlaying != isPlaying ||
        oldDelegate.accentColor != accentColor;
  }
}

class _DiscFallbackLabel extends StatelessWidget {
  const _DiscFallbackLabel({
    super.key,
    required this.badge,
    required this.isPlaying,
    required this.isLossless,
  });

  final String badge;
  final bool isPlaying;
  final bool isLossless;

  @override
  Widget build(BuildContext context) {
    final accent = isLossless ? EvalColors.hiResGold : EvalColors.accent;
    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          colors: [
            accent.withAlpha(isPlaying ? 95 : 55),
            const Color(0xFF141418),
          ],
        ),
      ),
      alignment: Alignment.topCenter,
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        badge,
        style: EvalTheme.monoStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w700,
          color: EvalColors.textPrimary,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

class _SleeveFallbackJacket extends StatelessWidget {
  const _SleeveFallbackJacket({
    super.key,
    required this.badge,
    required this.isPlaying,
    required this.isLossless,
  });

  final String badge;
  final bool isPlaying;
  final bool isLossless;

  @override
  Widget build(BuildContext context) {
    final accent = isLossless ? EvalColors.hiResGold : EvalColors.accent;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF17171B),
            Color(0xFF0D0D10),
          ],
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: _SleeveDotGridPainter()),
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: isPlaying
                            ? accent.withAlpha(65)
                            : Colors.black.withAlpha(110),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.asset(
                      'assets/images/evalaudio_logo.png',
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: EvalColors.surfaceElevated,
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.album_rounded,
                          size: 24,
                          color: isPlaying ? accent : EvalColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'VINYL DECK',
                  style: EvalTheme.monoStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: EvalColors.textSecondary,
                    letterSpacing: 1.8,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SleeveDotGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white.withAlpha(14);
    const step = 12.0;
    for (double y = 10; y < size.height; y += step) {
      for (double x = 10; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.0, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
