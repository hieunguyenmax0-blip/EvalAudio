import 'dart:math' as math;

import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Bespoke Nothing OS / Teenage Engineering tactile hardware slider.
///
/// Features:
/// - Signature translucent pill fill + 3-row LED dot-matrix meter via [CustomPainter]
/// - Silky spring-interpolated visual fill, knob morph & proximity ripple
/// - Optional magnetic reference detent notch (e.g. `1.0x` on speed control)
/// - Tap, horizontal drag, and mouse-wheel fine adjustment
/// - Optional `embedded` mode + `trailing` slot for dual-mode Nothing OS pods
class NothingDotSlider extends StatefulWidget {
  const NothingDotSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.leadingIcon,
    required this.valueLabel,
    this.onLeadingTap,
    this.leadingTooltip,
    this.activeColor = EvalColors.accent,
    this.detentValue,
    this.wheelStep,
    this.height = 46,
    this.embedded = false,
    this.trailing,
    this.onDragStateChanged,
    this.enableHaptics = false,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final IconData leadingIcon;
  final String valueLabel;
  final VoidCallback? onLeadingTap;
  final String? leadingTooltip;
  final Color activeColor;
  final double? detentValue;
  final double? wheelStep;
  final double height;
  final bool embedded;
  final Widget? trailing;
  final ValueChanged<bool>? onDragStateChanged;
  final bool enableHaptics;

  @override
  State<NothingDotSlider> createState() => _NothingDotSliderState();
}

class _NothingDotSliderState extends State<NothingDotSlider> {
  bool _isHovered = false;
  bool _isDragging = false;
  int _lastHapticBucket = -1;
  bool _wasAtDetent = false;

  double get _normalized {
    final span = widget.max - widget.min;
    if (span <= 0) return 0.0;
    return ((widget.value - widget.min) / span).clamp(0.0, 1.0);
  }

  double? get _detentNormalized {
    final d = widget.detentValue;
    final span = widget.max - widget.min;
    if (d == null || span <= 0) return null;
    return ((d - widget.min) / span).clamp(0.0, 1.0);
  }

  void _setDragging(bool dragging) {
    if (_isDragging == dragging) return;
    setState(() => _isDragging = dragging);
    if (dragging && widget.enableHaptics) {
      HapticFeedback.selectionClick();
    }
    widget.onDragStateChanged?.call(dragging);
  }

  void _updateFromLocalX(double dx, double trackWidth) {
    if (trackWidth <= 0) return;
    final ratio = (dx / trackWidth).clamp(0.0, 1.0);
    final raw = widget.min + ratio * (widget.max - widget.min);

    // Subtle magnetic snap when within 2.5% of the reference detent (e.g. 1.0x).
    final detent = widget.detentValue;
    if (detent != null) {
      final snapRadius = (widget.max - widget.min) * 0.025;
      if ((raw - detent).abs() <= snapRadius) {
        if (!_wasAtDetent && widget.enableHaptics) {
          HapticFeedback.lightImpact();
        }
        _wasAtDetent = true;
        widget.onChanged(detent);
        return;
      }
    }
    _wasAtDetent = false;

    final bucket = (ratio * 20).round();
    if (bucket != _lastHapticBucket) {
      _lastHapticBucket = bucket;
      if (widget.enableHaptics) {
        HapticFeedback.selectionClick();
      }
    }
    widget.onChanged(raw);
  }

  @override
  Widget build(BuildContext context) {
    final activeBorder = _isDragging
        ? widget.activeColor.withAlpha(190)
        : (_isHovered ? EvalColors.borderActive : EvalColors.border);
    final targetInteraction = _isDragging ? 1.0 : (_isHovered ? 0.5 : 0.0);

    final rowContent = Row(
      children: [
        Tooltip(
          message: widget.leadingTooltip ?? '',
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onLeadingTap,
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: _isDragging
                      ? widget.activeColor.withAlpha(32)
                      : EvalColors.surfaceElevated.withAlpha(160),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  transitionBuilder: (child, anim) =>
                      ScaleTransition(scale: anim, child: child),
                  child: Icon(
                    widget.leadingIcon,
                    key: ValueKey(widget.leadingIcon),
                    size: 16,
                    color: _isDragging
                        ? widget.activeColor
                        : EvalColors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final trackWidth = constraints.maxWidth;
              return MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) =>
                      _updateFromLocalX(d.localPosition.dx, trackWidth),
                  onHorizontalDragStart: (d) {
                    _setDragging(true);
                    _updateFromLocalX(d.localPosition.dx, trackWidth);
                  },
                  onHorizontalDragUpdate: (d) =>
                      _updateFromLocalX(d.localPosition.dx, trackWidth),
                  onHorizontalDragEnd: (_) => _setDragging(false),
                  onHorizontalDragCancel: () => _setDragging(false),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: _normalized),
                    duration: Duration(
                      milliseconds: _isDragging ? 38 : 260,
                    ),
                    curve: Curves.easeOutCubic,
                    builder: (context, animatedRatio, _) {
                      return TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: targetInteraction),
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        builder: (context, interaction, _) {
                          return CustomPaint(
                            size: Size(trackWidth, widget.height),
                            painter: _NothingDotTrackPainter(
                              ratio: animatedRatio,
                              activeColor: widget.activeColor,
                              interaction: interaction,
                              detentRatio: _detentNormalized,
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 42,
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            style: EvalTheme.monoStyle(
              fontSize: _isDragging ? 11.5 : 10.5,
              fontWeight: FontWeight.w700,
              color: _isDragging ? widget.activeColor : EvalColors.textPrimary,
              letterSpacing: 0.3,
            ),
            child: Text(
              widget.valueLabel,
              textAlign: TextAlign.right,
            ),
          ),
        ),
        if (widget.trailing != null) ...[
          const SizedBox(width: 8),
          widget.trailing!,
        ],
      ],
    );

    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent && widget.wheelStep != null) {
          final delta =
              event.scrollDelta.dy < 0 ? widget.wheelStep! : -widget.wheelStep!;
          widget.onChanged(
            (widget.value + delta).clamp(widget.min, widget.max),
          );
        }
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: widget.embedded
            ? SizedBox(
                height: widget.height,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: rowContent,
                ),
              )
            : AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                height: widget.height,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: EvalColors.background,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: activeBorder, width: 1),
                ),
                child: rowContent,
              ),
      ),
    );
  }
}

class _NothingDotTrackPainter extends CustomPainter {
  const _NothingDotTrackPainter({
    required this.ratio,
    required this.activeColor,
    required this.interaction,
    this.detentRatio,
  });

  final double ratio;
  final Color activeColor;
  final double interaction;
  final double? detentRatio;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    const padX = 5.0;
    final usableW = (size.width - padX * 2).clamp(1.0, double.infinity);
    final centerY = size.height / 2;
    final colCount = (usableW / 7.2).floor().clamp(14, 42);
    final stepX = colCount <= 1 ? usableW : usableW / (colCount - 1);
    final activeX = padX + ratio * usableW;

    // Signature Nothing OS recessed track capsule + smooth active pill fill.
    final railHeight = 20.0 + interaction * 3.0;
    final fullRailRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(size.width / 2, centerY),
        width: size.width,
        height: railHeight,
      ),
      Radius.circular(railHeight / 2),
    );
    canvas.drawRRect(
      fullRailRect,
      Paint()..color = const Color(0xFF141418),
    );

    if (ratio > 0.005) {
      final fillWidth = (activeX + 3.0).clamp(railHeight * 0.65, size.width);
      final fillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, centerY - railHeight / 2, fillWidth, railHeight),
        Radius.circular(railHeight / 2),
      );
      canvas.save();
      canvas.clipRRect(fullRailRect);
      canvas.drawRRect(
        fillRect,
        Paint()
          ..color = activeColor.withAlpha((22 + interaction * 22).round()),
      );
      canvas.restore();
    }

    final litPaint = Paint()..color = activeColor;
    final dimPaint = Paint()..color = const Color(0xFF313138);
    final detentPaint = Paint()..color = EvalColors.textSecondary;

    // Tactile 3-row Nothing OS LED dot-matrix rail.
    for (var i = 0; i < colCount; i++) {
      final cx = padX + i * stepX;
      final isLit = cx <= activeX + 1.0;
      final distToKnob = (cx - activeX).abs();

      // Smooth proximity ripple near the thumb proportional to hover/drag.
      final proximityBoost = interaction > 0.01
          ? math.max(0.0, 1.0 - distToKnob / 26.0) * 0.75 * interaction
          : 0.0;

      final paint = isLit ? litPaint : dimPaint;
      final centerRadius = (isLit ? 1.8 : 1.25) + proximityBoost;
      final sideRadius = (isLit ? 1.15 : 0.85) + proximityBoost * 0.5;

      canvas.drawCircle(Offset(cx, centerY), centerRadius, paint);
      canvas.drawCircle(Offset(cx, centerY - 5.0), sideRadius, paint);
      canvas.drawCircle(Offset(cx, centerY + 5.0), sideRadius, paint);
    }

    // Optional reference detent tick (e.g. 1.0x marker on speed lane).
    if (detentRatio != null) {
      final dx = padX + detentRatio! * usableW;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(dx, centerY - railHeight / 2 - 2.5),
            width: 2.2,
            height: 3.2,
          ),
          const Radius.circular(1),
        ),
        detentPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(dx, centerY + railHeight / 2 + 2.5),
            width: 2.2,
            height: 3.2,
          ),
          const Radius.circular(1),
        ),
        detentPaint,
      );
    }

    // Smoothly morphing Nothing OS vertical pill thumb.
    final knobHeight = 16.0 + interaction * 6.5;
    final knobWidth = 3.8 + interaction * 1.4;
    final knobCenterX = activeX.clamp(padX, size.width - padX);
    final knobRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(knobCenterX, centerY),
        width: knobWidth,
        height: knobHeight,
      ),
      const Radius.circular(99),
    );

    if (interaction > 0.05) {
      canvas.drawRRect(
        knobRect.inflate(2.5 * interaction),
        Paint()..color = activeColor.withAlpha((55 * interaction).round()),
      );
    }
    canvas.drawRRect(knobRect, Paint()..color = EvalColors.textPrimary);
  }

  @override
  bool shouldRepaint(covariant _NothingDotTrackPainter oldDelegate) {
    return oldDelegate.ratio != ratio ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.interaction != interaction ||
        oldDelegate.detentRatio != detentRatio;
  }
}

