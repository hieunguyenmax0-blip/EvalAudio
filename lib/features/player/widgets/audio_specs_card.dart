import 'package:eval_audio/core/platform/platform_capabilities.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Dedicated Signal Path & DAC Info Bento card for the Windows 3-Column
/// Dashboard Left Column (underneath Album Art / Vinyl Disc).
class SignalPathDacCard extends ConsumerWidget {
  const SignalPathDacCard({super.key, this.onOpenAudioSettings});

  final VoidCallback? onOpenAudioSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerControllerProvider);
    final caps = ref.watch(platformCapabilitiesProvider);
    final specs = state.techSpecs;
    final track = state.currentTrack;

    final codecLabel = track != null
        ? (specs.codec != '—' ? specs.formattedCodec : track.extension)
        : 'STANDBY';
    final rateDepthLabel = (specs.sampleRateHz != null || specs.sampleFormat != '—')
        ? '${specs.formattedBitDepth} / ${specs.formattedSampleRate}'
        : (track != null && track.isLossless ? 'LOSSLESS PCM' : 'AUTO PCM');
    final bitrateLabel = specs.bitrateBps != null ? specs.formattedBitrate : '—';
    final outputDeviceLabel = state.selectedAudioDevice.name == 'auto'
        ? (caps.isWindows ? 'System Default' : 'AudioTrack')
        : state.selectedAudioDevice.description;
    final outputModeLabel = caps.supportsWasapiExclusive
        ? (state.exclusiveAudio ? 'WASAPI EXCL' : 'WASAPI SHARED')
        : 'AUDIOTRACK';
    final dspChainLabel = state.eqEnabled
        ? 'EQ: ${state.eqPresetId.toUpperCase()}'
        : (state.exclusiveAudio ? 'BIT-PERFECT' : 'DIRECT PATH');

    final isHiRes = specs.isHiRes || (track?.isLossless ?? false);
    final signalAccent = isHiRes
        ? EvalColors.hiResGold
        : (state.isPlaying ? EvalColors.accent : EvalColors.textSecondary);
    final ambient = AmbientSurfaceScope.maybeOf(context);
    final tileBg = ambient?.enabled == true
        ? EvalColors.background.withAlpha(155)
        : EvalColors.background;

    return BentoCard(
      label: 'Signal Path • DAC',
      isActive: state.isPlaying,
      padding: const EdgeInsets.all(14),
      trailing: InkWell(
        onTap: onOpenAudioSettings ??
            () => AudioSpecsCard.showTelemetryDialog(context),
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: signalAccent.withAlpha(24),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: signalAccent.withAlpha(115)),
          ),
          child: Text(
            isHiRes ? 'HI-RES' : outputModeLabel,
            style: EvalTheme.monoStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              color: signalAccent,
              letterSpacing: 1.0,
            ),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Signal flow chain strip: SOURCE -> DSP -> DAC
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: tileBg,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: state.isPlaying
                    ? signalAccent.withAlpha(90)
                    : EvalColors.border,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SignalNodeRow(
                  step: 'SRC',
                  value: '$codecLabel • $rateDepthLabel',
                  accent: signalAccent,
                ),
                const SizedBox(height: 5),
                _SignalNodeRow(
                  step: 'DSP',
                  value: dspChainLabel,
                  accent: state.eqEnabled
                      ? EvalColors.hiResGold
                      : EvalColors.textSecondary,
                ),
                const SizedBox(height: 5),
                _SignalNodeRow(
                  step: 'DAC',
                  value: outputDeviceLabel,
                  accent: state.exclusiveAudio
                      ? EvalColors.hiResGold
                      : EvalColors.textPrimary,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // 2x2 crisp hardware telemetry readout
          Row(
            children: [
              Expanded(
                child: _CompactTelemetryBox(
                  label: 'BITRATE',
                  value: bitrateLabel,
                  bgColor: tileBg,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CompactTelemetryBox(
                  label: 'OUTPUT',
                  value: outputModeLabel,
                  bgColor: tileBg,
                  valueColor: state.exclusiveAudio
                      ? EvalColors.hiResGold
                      : EvalColors.accent,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SignalNodeRow extends StatelessWidget {
  const _SignalNodeRow({
    required this.step,
    required this.value,
    required this.accent,
  });

  final String step;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 30,
          padding: const EdgeInsets.symmetric(vertical: 1.5),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.withAlpha(24),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            step,
            style: EvalTheme.monoStyle(
              fontSize: 8,
              fontWeight: FontWeight.w700,
              color: accent,
              letterSpacing: 0.7,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: EvalTheme.monoStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: EvalColors.textPrimary,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactTelemetryBox extends StatelessWidget {
  const _CompactTelemetryBox({
    required this.label,
    required this.value,
    required this.bgColor,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color bgColor;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: EvalColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: EvalTheme.monoStyle(
              fontSize: 8.5,
              color: EvalColors.textMuted,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: EvalTheme.monoStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: valueColor ?? EvalColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Collapsible Signal Telemetry strip:
/// - Collapsed by default into a sleek 1-line audiophile readout so Library &
///   Lyrics stay front-and-center with maximum vertical space.
/// - Tap to expand the full 6-tile Signal Telemetry hardware breakdown.
class AudioSpecsCard extends ConsumerStatefulWidget {
  const AudioSpecsCard({super.key, this.initiallyExpanded = false});

  final bool initiallyExpanded;

  /// Opens Signal Telemetry cleanly on demand as a focused overlay dialog
  /// so it never clutters the Now Playing stage when not needed.
  static Future<void> showTelemetryDialog(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: EvalColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: EvalColors.borderActive),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.waves_rounded,
                      size: 16,
                      color: EvalColors.hiResGold,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'SIGNAL TELEMETRY',
                      style: EvalTheme.monoStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded, size: 17),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const AudioSpecsCard(initiallyExpanded: true),
              ],
            ),
          ),
        ),
      ),
    );
  }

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

    final ambient = AmbientSurfaceScope.maybeOf(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      decoration: BoxDecoration(
        color: ambient?.cardFill() ?? EvalColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (specs.isHiRes && state.isPlaying)
              ? EvalColors.hiResGold.withAlpha(115)
              : (ambient?.borderColor() ?? EvalColors.border),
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
