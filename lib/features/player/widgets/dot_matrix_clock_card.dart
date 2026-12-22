import 'dart:async';

import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Glanceable, always-visible Dot-Matrix LED System Clock placed directly in
/// EvalAudio's top header bar so users see the time without scrolling.
class CompactDotMatrixClock extends ConsumerStatefulWidget {
  const CompactDotMatrixClock({
    super.key,
    this.fixedTime,
    this.showDate = true,
    this.compact = false,
  });

  final DateTime? fixedTime;
  final bool showDate;
  final bool compact;

  @override
  ConsumerState<CompactDotMatrixClock> createState() =>
      _CompactDotMatrixClockState();
}

class _CompactDotMatrixClockState extends ConsumerState<CompactDotMatrixClock> {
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
    final isPlaying = ref.watch(
      playerControllerProvider.select((s) => s.isPlaying),
    );
    final hh = _two(_now.hour);
    final mm = _two(_now.minute);
    final ss = _two(_now.second);
    final dateText = '${_two(_now.day)}/${_two(_now.month)}/${_now.year}';
    final colonLit = _now.second.isEven || !isPlaying;

    final ambient = AmbientSurfaceScope.maybeOf(context);
    final dotR = widget.compact ? 1.0 : 1.2;
    final dotSp = widget.compact ? 2.5 : 3.0;
    final charSp = widget.compact ? 3.2 : 4.0;
    final secR = widget.compact ? 0.8 : 0.95;
    final secSp = widget.compact ? 2.0 : 2.4;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 8 : 12,
        vertical: widget.compact ? 5 : 6,
      ),
      decoration: BoxDecoration(
        color: ambient?.enabled == true
            ? Colors.black.withAlpha(82)
            : (ambient?.chromeFill() ?? EvalColors.surface),
        borderRadius: BorderRadius.circular(widget.compact ? 9 : 12),
        border: Border.all(
          color: isPlaying
              ? EvalColors.accent.withAlpha(90)
              : (ambient?.borderColor() ?? EvalColors.border),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          DotMatrixDisplay(
            text: hh,
            dotRadius: dotR,
            dotSpacing: dotSp,
            charSpacing: charSp,
            activeColor: EvalColors.textPrimary,
            showInactiveDots: false,
          ),
          const SizedBox(width: 2.5),
          DotMatrixDisplay(
            text: ':',
            dotRadius: dotR,
            dotSpacing: dotSp,
            charSpacing: 2.2,
            activeColor: colonLit ? EvalColors.accent : EvalColors.border,
            showInactiveDots: false,
          ),
          const SizedBox(width: 2.5),
          DotMatrixDisplay(
            text: mm,
            dotRadius: dotR,
            dotSpacing: dotSp,
            charSpacing: charSp,
            activeColor: EvalColors.textPrimary,
            showInactiveDots: false,
          ),
          SizedBox(width: widget.compact ? 4 : 5),
          DotMatrixDisplay(
            text: ss,
            dotRadius: secR,
            dotSpacing: secSp,
            charSpacing: 2.6,
            activeColor:
                isPlaying ? EvalColors.accent : EvalColors.textSecondary,
            showInactiveDots: false,
          ),
          if (widget.showDate) ...[
            Container(
              width: 1,
              height: 14,
              margin: const EdgeInsets.symmetric(horizontal: 10),
              color: EvalColors.border,
            ),
            Text(
              dateText,
              style: EvalTheme.monoStyle(
                fontSize: 10,
                color: EvalColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
