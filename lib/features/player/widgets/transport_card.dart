import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class TransportCard extends ConsumerWidget {
  const TransportCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    final loopIcon = switch (state.loopMode) {
      EvalLoopMode.off => Icons.repeat_rounded,
      EvalLoopMode.all => Icons.repeat_rounded,
      EvalLoopMode.one => Icons.repeat_one_rounded,
    };

    final fadeLabel = state.crossfadeSeconds == 0
        ? 'FADE: GAPLESS'
        : 'FADE: ${state.crossfadeSeconds}S';
    final rgLabel = 'RG: ${state.replayGainMode.name.toUpperCase()}';
    final exclusiveLabel =
        state.exclusiveAudio ? 'WASAPI: EXCL' : 'WASAPI: SHARED';

    return BentoCard(
      label: state.isShuffle ? 'Transport • Smart Shuffle' : 'Transport & Gain',
      isActive: state.isPlaying,
      trailing: Text(
        'VOL ${(state.volume * 100).round()}%',
        style: EvalTheme.monoStyle(
          fontSize: 11,
          color: EvalColors.textSecondary,
        ),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _HardwareButton(
                tooltip: 'Smart Shuffle (Ctrl+S)',
                icon: Icons.shuffle_rounded,
                isToggled: state.isShuffle,
                onPressed: controller.toggleShuffle,
              ),
              _HardwareButton(
                tooltip: 'Previous (Ctrl+Left)',
                icon: Icons.skip_previous_rounded,
                onPressed: state.hasTrack ? controller.previous : null,
              ),
              _PrimaryPlayButton(
                isPlaying: state.isPlaying,
                onPressed:
                    (state.hasTrack || state.filteredLibraryTracks.isNotEmpty)
                        ? controller.playOrPause
                        : null,
              ),
              _HardwareButton(
                tooltip: 'Next (Ctrl+Right)',
                icon: Icons.skip_next_rounded,
                onPressed: state.hasTrack ? controller.next : null,
              ),
              _HardwareButton(
                tooltip: 'Stop',
                icon: Icons.stop_rounded,
                onPressed: state.hasTrack ? controller.stop : null,
              ),
              _HardwareButton(
                tooltip: 'Repeat: ${state.loopMode.name} (Ctrl+L)',
                icon: loopIcon,
                isToggled: state.loopMode != EvalLoopMode.off,
                onPressed: controller.cycleLoopMode,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Icon(
                state.volume == 0
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                size: 18,
                color: EvalColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Slider(
                  value: state.volume,
                  onChanged: controller.setVolume,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _AudioModePill(
                tooltip: 'Toggle Gapless vs Smooth Mood Fade (2s / 4s)',
                label: fadeLabel,
                isHighlighted: state.crossfadeSeconds > 0,
                onTap: controller.cycleCrossfade,
              ),
              _AudioModePill(
                tooltip: 'ReplayGain loudness normalization (prevents volume jumps)',
                label: rgLabel,
                isHighlighted: state.replayGainMode != EvalReplayGainMode.off,
                onTap: controller.cycleReplayGain,
              ),
              _AudioModePill(
                tooltip: 'Windows WASAPI Exclusive bit-perfect audio mode',
                label: exclusiveLabel,
                isHighlighted: state.exclusiveAudio,
                goldAccent: true,
                onTap: controller.toggleExclusiveAudio,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AudioModePill extends StatelessWidget {
  const _AudioModePill({
    required this.tooltip,
    required this.label,
    required this.isHighlighted,
    required this.onTap,
    this.goldAccent = false,
  });

  final String tooltip;
  final String label;
  final bool isHighlighted;
  final VoidCallback onTap;
  final bool goldAccent;

  @override
  Widget build(BuildContext context) {
    final activeColor = goldAccent ? EvalColors.hiResGold : EvalColors.accent;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color:
                isHighlighted ? activeColor.withAlpha(28) : EvalColors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color:
                  isHighlighted ? activeColor.withAlpha(145) : EvalColors.border,
            ),
          ),
          child: Text(
            label,
            style: EvalTheme.monoStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: isHighlighted ? activeColor : EvalColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryPlayButton extends StatelessWidget {
  const _PrimaryPlayButton({
    required this.isPlaying,
    required this.onPressed,
  });

  final bool isPlaying;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Material(
      color: enabled ? EvalColors.accent : EvalColors.surfaceElevated,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 60,
          height: 52,
          child: Icon(
            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 30,
            color: enabled ? Colors.white : EvalColors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _HardwareButton extends StatelessWidget {
  const _HardwareButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.isToggled = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool isToggled;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final foreground = !enabled
        ? EvalColors.textMuted
        : (isToggled ? EvalColors.accent : EvalColors.textPrimary);

    return Tooltip(
      message: tooltip,
      child: Material(
        color: isToggled ? EvalColors.accentSoft : EvalColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: isToggled
                ? EvalColors.accent.withAlpha(140)
                : EvalColors.border,
          ),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, size: 20, color: foreground),
          ),
        ),
      ),
    );
  }
}
