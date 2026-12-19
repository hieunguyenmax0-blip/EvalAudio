import 'dart:async';

import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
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
  });

  final DateTime? fixedTime;
  final bool showDate;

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

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: EvalColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isPlaying ? EvalColors.accent.withAlpha(90) : EvalColors.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          DotMatrixDisplay(
            text: hh,
            dotRadius: 1.2,
            dotSpacing: 3.0,
            charSpacing: 4.0,
            activeColor: EvalColors.textPrimary,
            showInactiveDots: false,
          ),
          const SizedBox(width: 3),
          DotMatrixDisplay(
            text: ':',
            dotRadius: 1.2,
            dotSpacing: 3.0,
            charSpacing: 2.5,
            activeColor: colonLit ? EvalColors.accent : EvalColors.border,
            showInactiveDots: false,
          ),
          const SizedBox(width: 3),
          DotMatrixDisplay(
            text: mm,
            dotRadius: 1.2,
            dotSpacing: 3.0,
            charSpacing: 4.0,
            activeColor: EvalColors.textPrimary,
            showInactiveDots: false,
          ),
          const SizedBox(width: 5),
          DotMatrixDisplay(
            text: ss,
            dotRadius: 0.95,
            dotSpacing: 2.4,
            charSpacing: 3.0,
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
