import 'dart:math' as math;

import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:flutter/material.dart';

/// Interactive 60fps Tech Glyph Matrix Red Waveform scrubber.
///
/// - Renders symmetric vertical columns of circular LED dots over a Matte
///   Charcoal surface with subtle translucent ambient adaptation.
/// - Played columns glow in signature LED Red (`#FF3B30`) with a crisp
///   playhead halo; upcoming columns remain tactile charcoal gray.
/// - Supports tap & horizontal drag scrubbing.
/// - Runs a subtle 60fps harmonic pulse around the playhead ONLY while playing
///   (immediately stops ticker when paused/idle to save CPU & battery).
class DotMatrixWaveform extends StatefulWidget {
  const DotMatrixWaveform({
    super.key,
    required this.progress,
    required this.isPlaying,
    required this.enabled,
    required this.trackSeed,
    this.amplitudes,
    this.onSeekRatio,
    this.height = 58,
    this.rows = 7,
  });

  final double progress;
  final bool isPlaying;
  final bool enabled;
  final String trackSeed;
  final List<double>? amplitudes;
  final ValueChanged<double>? onSeekRatio;
  final double height;
  final int rows;

  /// Generates a deterministic, musically shaped waveform envelope in [0.15, 1.0].
  static List<double> generateEnvelope(String seed, int barCount) {
    final hash = seed.codeUnits.fold<int>(
      17,
      (acc, unit) => (acc * 31 + unit) & 0x7fffffff,
    );
    final rng = math.Random(hash);
    final phaseA = rng.nextDouble() * math.pi * 2;
    final phaseB = rng.nextDouble() * math.pi * 2;

    return List<double>.generate(barCount, (i) {
      final t = barCount <= 1 ? 0.5 : i / (barCount - 1);
      // Musical intro/outro taper.
      final edgeTaper = math.sin(t * math.pi).clamp(0.28, 1.0);
      final macroWave = 0.55 + 0.30 * math.sin(t * math.pi * 5.0 + phaseA);
      final microWave = 0.15 * math.cos(t * math.pi * 17.0 + phaseB);
      final jitter = (rng.nextDouble() - 0.5) * 0.28;
      return ((macroWave + microWave + jitter) * edgeTaper).clamp(0.16, 1.0);
    }, growable: false);
  }

  @override
  State<DotMatrixWaveform> createState() => _DotMatrixWaveformState();
}

class _DotMatrixWaveformState extends State<DotMatrixWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  double? _dragRatio;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.isPlaying) {
      _pulseController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant DotMatrixWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_pulseController.isAnimating) {
      _pulseController.repeat();
    } else if (!widget.isPlaying && _pulseController.isAnimating) {
      _pulseController.stop();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  double _ratioForLocalX(double dx, double width) {
    if (width <= 0) return 0.0;
    return (dx / width).clamp(0.0, 1.0);
  }

  void _commitSeek(double ratio) {
    if (!widget.enabled || widget.onSeekRatio == null) return;
    widget.onSeekRatio!(ratio.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final effectiveProgress = (_dragRatio ?? widget.progress).clamp(0.0, 1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 280.0;
        final barCount = (width / 7.5).floor().clamp(28, 72);
        final bars = widget.amplitudes != null && widget.amplitudes!.isNotEmpty
            ? _resample(widget.amplitudes!, barCount)
            : DotMatrixWaveform.generateEnvelope(widget.trackSeed, barCount);

        return MouseRegion(
          cursor: widget.enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.enabled
                ? (details) {
                    final ratio = _ratioForLocalX(details.localPosition.dx, width);
                    _commitSeek(ratio);
                  }
                : null,
            onHorizontalDragStart: widget.enabled
                ? (details) {
                    setState(() {
                      _dragRatio = _ratioForLocalX(details.localPosition.dx, width);
                    });
                  }
                : null,
            onHorizontalDragUpdate: widget.enabled
                ? (details) {
                    setState(() {
                      _dragRatio = _ratioForLocalX(details.localPosition.dx, width);
                    });
                  }
                : null,
            onHorizontalDragEnd: widget.enabled
                ? (_) {
                    final target = _dragRatio;
                    setState(() => _dragRatio = null);
                    if (target != null) _commitSeek(target);
                  }
                : null,
            onHorizontalDragCancel: () => setState(() => _dragRatio = null),
            child: Container(
              height: widget.height,
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              decoration: BoxDecoration(
                color: AmbientSurfaceScope.maybeOf(context)?.enabled == true
                    ? EvalColors.background.withAlpha(168)
                    : EvalColors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _dragRatio != null
                      ? EvalColors.accent.withAlpha(185)
                      : (widget.isPlaying
                          ? EvalColors.accent.withAlpha(78)
                          : EvalColors.border),
                ),
                boxShadow: [
                  if (_dragRatio != null || widget.isPlaying)
                    BoxShadow(
                      color: EvalColors.accent
                          .withAlpha(_dragRatio != null ? 36 : 16),
                      blurRadius: _dragRatio != null ? 16 : 10,
                    ),
                ],
              ),
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, _) {
                  return CustomPaint(
                    painter: _DotMatrixWaveformPainter(
                      bars: bars,
                      progress: effectiveProgress,
                      isPlaying: widget.isPlaying,
                      enabled: widget.enabled,
                      pulsePhase: _pulseController.value * 2 * math.pi,
                      rows: widget.rows,
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  List<double> _resample(List<double> source, int targetCount) {
    if (source.length == targetCount) return source;
    return List<double>.generate(targetCount, (i) {
      final idx = ((i / targetCount) * source.length)
          .floor()
          .clamp(0, source.length - 1);
      return source[idx].clamp(0.15, 1.0);
    }, growable: false);
  }
}

class _DotMatrixWaveformPainter extends CustomPainter {
  const _DotMatrixWaveformPainter({
    required this.bars,
    required this.progress,
    required this.isPlaying,
    required this.enabled,
    required this.pulsePhase,
    required this.rows,
  });

  final List<double> bars;
  final double progress;
  final bool isPlaying;
  final bool enabled;
  final double pulsePhase;
  final int rows;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || size.width <= 0 || size.height <= 0) return;

    final colCount = bars.length;
    final rowCount = rows.clamp(5, 11);
    final colStep = size.width / colCount;
    final rowStep = size.height / rowCount;
    final centerRow = (rowCount - 1) / 2.0;
    final dotRadius = math.min(colStep, rowStep) * 0.29;
    final playheadCol = (progress * (colCount - 1)).round();

    final playedPaint = Paint()..color = EvalColors.accent;
    final headGlowPaint = Paint()
      ..color = EvalColors.accent.withAlpha(90)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5);
    final headPaint = Paint()..color = EvalColors.textPrimary;
    final unplayedPaint = Paint()..color = EvalColors.borderActive;
    final dimPaint = Paint()..color = const Color(0xFF1F2225);

    for (var col = 0; col < colCount; col++) {
      final cx = (col + 0.5) * colStep;
      var amp = bars[col];

      // Live 60fps harmonic motion localized near the active playhead.
      if (isPlaying && enabled) {
        final distFromHead = (col - playheadCol).abs();
        final ripple = math.sin(pulsePhase + col * 0.55) * 0.14;
        final proximityBoost = distFromHead <= 3
            ? (1.0 - distFromHead / 4.0) * 0.18 * (0.5 + 0.5 * math.sin(pulsePhase * 2 + col))
            : 0.0;
        amp = (amp + ripple + proximityBoost).clamp(0.16, 1.0);
      }

      // Half-height in rows around the vertical center line.
      final activeHalfSpan = (amp * centerRow).clamp(0.4, centerRow);
      final isPlayed = enabled && col < playheadCol;
      final isHead = enabled && col == playheadCol;

      for (var row = 0; row < rowCount; row++) {
        final cy = (row + 0.5) * rowStep;
        final distFromCenter = (row - centerRow).abs();
        final lit = distFromCenter <= activeHalfSpan + 0.15;

        if (isHead && lit) {
          canvas.drawCircle(Offset(cx, cy), dotRadius * 1.9, headGlowPaint);
        }

        Paint paint;
        if (!lit) {
          paint = dimPaint;
        } else if (isHead) {
          paint = headPaint;
        } else if (isPlayed) {
          paint = playedPaint;
        } else {
          paint = unplayedPaint;
        }

        canvas.drawCircle(Offset(cx, cy), dotRadius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotMatrixWaveformPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isPlaying != isPlaying ||
        oldDelegate.enabled != enabled ||
        oldDelegate.pulsePhase != pulsePhase ||
        oldDelegate.rows != rows ||
        oldDelegate.bars != bars;
  }
}
