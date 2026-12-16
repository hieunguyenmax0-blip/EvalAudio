import 'dart:math' as math;

import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';

/// Dot-Matrix rotating turntable disc inspired by Nothing OS hardware UI.
class DotMatrixDisc extends StatefulWidget {
  const DotMatrixDisc({
    super.key,
    required this.isPlaying,
    this.size = 164,
    this.centerLabel = 'EVAL',
  });

  final bool isPlaying;
  final double size;
  final String centerLabel;

  @override
  State<DotMatrixDisc> createState() => _DotMatrixDiscState();
}

class _DotMatrixDiscState extends State<DotMatrixDisc>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant DotMatrixDisc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isPlaying && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _DotMatrixDiscPainter(
              rotationRadians: _controller.value * 2 * math.pi,
              isPlaying: widget.isPlaying,
            ),
            child: Center(
              child: Container(
                width: widget.size * 0.30,
                height: widget.size * 0.30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: EvalColors.background,
                  border: Border.all(
                    color: widget.isPlaying
                        ? EvalColors.accent
                        : EvalColors.borderActive,
                    width: 1.5,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  widget.centerLabel,
                  style: EvalTheme.monoStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: widget.isPlaying
                        ? EvalColors.accent
                        : EvalColors.textSecondary,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DotMatrixDiscPainter extends CustomPainter {
  const _DotMatrixDiscPainter({
    required this.rotationRadians,
    required this.isPlaying,
  });

  final double rotationRadians;
  final bool isPlaying;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.shortestSide / 2 - 4;

    final baseDotPaint = Paint()..style = PaintingStyle.fill;
    final rings = <({double radiusFactor, int count, double dotRadius})>[
      (radiusFactor: 0.44, count: 16, dotRadius: 1.8),
      (radiusFactor: 0.58, count: 24, dotRadius: 2.0),
      (radiusFactor: 0.72, count: 32, dotRadius: 2.1),
      (radiusFactor: 0.86, count: 40, dotRadius: 2.2),
      (radiusFactor: 0.98, count: 48, dotRadius: 1.9),
    ];

    for (var rIdx = 0; rIdx < rings.length; rIdx++) {
      final ring = rings[rIdx];
      final radius = maxRadius * ring.radiusFactor;

      for (var i = 0; i < ring.count; i++) {
        final angle = (2 * math.pi * i / ring.count) + rotationRadians;
        final dx = center.dx + radius * math.cos(angle);
        final dy = center.dy + radius * math.sin(angle);

        // Highlight a subtle rotating radial strobe sector when playing.
        final isAccentDot = isPlaying && (i == 0 || (rIdx >= 2 && i == 1));
        final isBrightDot = i % 4 == 0;

        if (isAccentDot) {
          baseDotPaint.color = EvalColors.accent;
        } else if (isBrightDot) {
          baseDotPaint.color =
              isPlaying ? EvalColors.textPrimary : EvalColors.textSecondary;
        } else {
          baseDotPaint.color = EvalColors.borderActive;
        }

        canvas.drawCircle(Offset(dx, dy), ring.dotRadius, baseDotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotMatrixDiscPainter oldDelegate) {
    return oldDelegate.rotationRadians != rotationRadians ||
        oldDelegate.isPlaying != isPlaying;
  }
}
