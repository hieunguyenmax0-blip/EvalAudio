import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Collapsible Signal Telemetry strip:
/// - Collapsed by default into a sleek 1-line audiophile readout so Library &
///   Lyrics stay front-and-center with maximum vertical space.
/// - Tap to expand the full 6-tile Signal Telemetry hardware breakdown.
class AudioSpecsCard extends ConsumerStatefulWidget {
  const AudioSpecsCard({super.key, this.initiallyExpanded = false});

  final bool initiallyExpanded;

  @override
  ConsumerState<AudioSpecsCard> createState() => _AudioSpecsCardState();
}

class _AudioSpecsCardState extends ConsumerState<AudioSpecsCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final specs = state.techSpecs;

    final outputMode = state.exclusiveAudio
        ? 'WASAPI EXCL'
        : (state.crossfadeSeconds > 0
            ? 'FADE ${state.crossfadeSeconds}S'
            : (state.isPlaying ? 'GAPLESS' : 'IDLE'));

    final compactSummary =
        '${specs.formattedCodec}  •  ${specs.formattedBitDepth}  •  ${specs.formattedSampleRate}  •  ${specs.formattedBitrate}';

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      decoration: BoxDecoration(
        color: EvalColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (specs.isHiRes && state.isPlaying)
              ? EvalColors.hiResGold.withAlpha(115)
              : EvalColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: state.isPlaying
                          ? (specs.isHiRes
                              ? EvalColors.hiResGold
                              : EvalColors.accent)
                          : EvalColors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _expanded ? 'SIGNAL TELEMETRY' : compactSummary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: EvalTheme.monoStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: _expanded
                            ? EvalColors.textSecondary
                            : EvalColors.textPrimary,
                        letterSpacing: _expanded ? 1.5 : 0.8,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: EvalColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: specs.isHiRes
                            ? EvalColors.hiResGold
                            : EvalColors.border,
                      ),
                    ),
                    child: Text(
                      specs.isHiRes ? 'HI-RES' : outputMode,
                      style: EvalTheme.monoStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: specs.isHiRes
                            ? EvalColors.hiResGold
                            : EvalColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: EvalColors.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _SpecTile(label: 'CODEC', value: specs.formattedCodec),
                  _SpecTile(
                    label: 'SAMPLE RATE',
                    value: specs.formattedSampleRate,
                  ),
                  _SpecTile(label: 'DEPTH', value: specs.formattedBitDepth),
                  _SpecTile(label: 'BITRATE', value: specs.formattedBitrate),
                  _SpecTile(label: 'CHANNELS', value: specs.formattedChannels),
                  _SpecTile(
                    label: 'OUTPUT',
                    value: outputMode,
                    accentValue: state.isPlaying || state.exclusiveAudio,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SpecTile extends StatelessWidget {
  const _SpecTile({
    required this.label,
    required this.value,
    this.accentValue = false,
  });

  final String label;
  final String value;
  final bool accentValue;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 112,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
        color: EvalColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: EvalColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: EvalTheme.monoStyle(
              fontSize: 9,
              color: EvalColors.textMuted,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: EvalTheme.monoStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: accentValue ? EvalColors.accent : EvalColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
