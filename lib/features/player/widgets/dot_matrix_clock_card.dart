import 'dart:async';

import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tactile Dot-Matrix hardware clock & live session monitor Bento card.
class DotMatrixClockCard extends ConsumerStatefulWidget {
  const DotMatrixClockCard({
    super.key,
    this.fixedTime,
  });

  /// Optional fixed timestamp for deterministic widget testing.
  final DateTime? fixedTime;

  @override
  ConsumerState<DotMatrixClockCard> createState() => _DotMatrixClockCardState();
}

class _DotMatrixClockCardState extends ConsumerState<DotMatrixClockCard> {
  Timer? _timer;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    _now = widget.fixedTime ?? DateTime.now();
    if (widget.fixedTime == null) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() => _now = DateTime.now());
        }
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final hh = _two(_now.hour);
    final mm = _two(_now.minute);
    final ss = _two(_now.second);
    final dateText = '${_now.year}.${_two(_now.month)}.${_two(_now.day)}';

    final colonVisible = _now.second.isEven || !state.isPlaying;

    return BentoCard(
      label: 'System Clock',
      isActive: state.isPlaying,
      trailing: Text(
        dateText,
        style: EvalTheme.monoStyle(
          fontSize: 10.5,
          color: EvalColors.textSecondary,
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 12,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: EvalColors.background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: EvalColors.border),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  DotMatrixDisplay(
                    text: hh,
                    dotRadius: 1.9,
                    dotSpacing: 4.8,
                    charSpacing: 6.5,
                    activeColor: EvalColors.textPrimary,
                  ),
                  const SizedBox(width: 5),
                  DotMatrixDisplay(
                    text: ':',
                    dotRadius: 1.9,
                    dotSpacing: 4.8,
                    charSpacing: 4,
                    activeColor: colonVisible
                        ? EvalColors.accent
                        : EvalColors.border,
                  ),
                  const SizedBox(width: 5),
                  DotMatrixDisplay(
                    text: mm,
                    dotRadius: 1.9,
                    dotSpacing: 4.8,
                    charSpacing: 6.5,
                    activeColor: EvalColors.textPrimary,
                  ),
                  const SizedBox(width: 8),
                  DotMatrixDisplay(
                    text: ss,
                    dotRadius: 1.35,
                    dotSpacing: 3.4,
                    charSpacing: 4.5,
                    activeColor: state.isPlaying
                        ? EvalColors.accent
                        : EvalColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    state.isPlaying
                        ? Icons.graphic_eq_rounded
                        : Icons.bedtime_outlined,
                    size: 14,
                    color: state.isPlaying
                        ? EvalColors.accent
                        : EvalColors.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    state.isPlaying ? 'ENGINE ACTIVE' : 'ENGINE STANDBY',
                    style: EvalTheme.monoStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: state.isPlaying
                          ? EvalColors.accent
                          : EvalColors.textSecondary,
                      letterSpacing: 1.3,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${state.libraryTracks.length} TRACKS  •  ${state.losslessCount} LOSSLESS',
                style: EvalTheme.monoStyle(
                  fontSize: 10,
                  color: EvalColors.textMuted,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
