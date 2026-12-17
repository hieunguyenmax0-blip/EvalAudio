import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AudioSpecsCard extends ConsumerWidget {
  const AudioSpecsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerControllerProvider);
    final specs = state.techSpecs;

    final outputMode = state.exclusiveAudio
        ? 'WASAPI EXCL'
        : (state.crossfadeSeconds > 0
            ? 'FADE ${state.crossfadeSeconds}S'
            : (state.isPlaying ? 'GAPLESS' : 'IDLE'));

    return BentoCard(
      label: 'Signal Telemetry',
      isActive: specs.isHiRes && state.isPlaying,
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: EvalColors.surfaceElevated,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: specs.isHiRes ? EvalColors.hiResGold : EvalColors.border,
          ),
        ),
        child: Text(
          specs.isHiRes ? 'HI-RES' : 'LIBMPV',
          style: EvalTheme.monoStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: specs.isHiRes
                ? EvalColors.hiResGold
                : EvalColors.textSecondary,
          ),
        ),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          _SpecTile(label: 'CODEC', value: specs.formattedCodec),
          _SpecTile(label: 'SAMPLE RATE', value: specs.formattedSampleRate),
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
      width: 118,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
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
              fontSize: 9.5,
              color: EvalColors.textMuted,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: EvalTheme.monoStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: accentValue ? EvalColors.accent : EvalColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
