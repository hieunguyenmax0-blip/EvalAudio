import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_disc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class NowPlayingCard extends ConsumerWidget {
  const NowPlayingCard({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = state.currentTrack;

    return BentoCard(
      label: 'Now Playing',
      isActive: state.isPlaying,
      trailing: _StatusBadge(
        isPlaying: state.isPlaying,
        isLossless: track?.isLossless ?? false,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact)
            Column(
              children: [
                DotMatrixDisc(
                  isPlaying: state.isPlaying,
                  size: 152,
                  centerLabel: track?.extension ?? 'EVAL',
                ),
                const SizedBox(height: 16),
                _TrackIdentity(state: state, centered: true),
              ],
            )
          else
            Row(
              children: [
                DotMatrixDisc(
                  isPlaying: state.isPlaying,
                  size: 168,
                  centerLabel: track?.extension ?? 'EVAL',
                ),
                const SizedBox(width: 24),
                Expanded(child: _TrackIdentity(state: state, centered: false)),
              ],
            ),
          const SizedBox(height: 20),
          _SeekSection(state: state, controller: controller),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.isPlaying,
    required this.isLossless,
  });

  final bool isPlaying;
  final bool isLossless;

  @override
  Widget build(BuildContext context) {
    final text = isLossless
        ? 'LOSSLESS'
        : (isPlaying ? 'ACTIVE' : 'STANDBY');
    final color = isLossless
        ? EvalColors.hiResGold
        : (isPlaying ? EvalColors.accent : EvalColors.textSecondary);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(28),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withAlpha(110)),
      ),
      child: Text(
        text,
        style: EvalTheme.monoStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
          letterSpacing: 1.4,
        ),
      ),
    );
  }
}

class _TrackIdentity extends StatelessWidget {
  const _TrackIdentity({required this.state, required this.centered});

  final EvalPlayerState state;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final align = centered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.left;

    return Column(
      crossAxisAlignment: align,
      children: [
        Text(
          track?.title ?? 'NO TRACK LOADED',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: EvalColors.textPrimary,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          track?.artist ?? 'Import local FLAC, WAV, or MP3 to start',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: const TextStyle(
            fontSize: 14,
            color: EvalColors.textSecondary,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: EvalColors.surfaceElevated,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: EvalColors.border),
          ),
          child: Text(
            track != null
                ? '${track.album.toUpperCase()}  •  TRACK ${state.currentIndex + 1}/${state.queue.length}'
                : 'ONE CORE  •  ADAPTIVE SKINS',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: EvalTheme.monoStyle(
              fontSize: 10.5,
              color: EvalColors.textSecondary,
              letterSpacing: 1.1,
            ),
          ),
        ),
      ],
    );
  }
}

class _SeekSection extends StatelessWidget {
  const _SeekSection({required this.state, required this.controller});

  final EvalPlayerState state;
  final PlayerController controller;

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
    }
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = state.duration.inMilliseconds;
    final posMs = state.position.inMilliseconds.clamp(0, totalMs > 0 ? totalMs : 0);

    return Column(
      children: [
        Slider(
          value: totalMs > 0 ? posMs / totalMs : 0.0,
          onChanged: state.hasTrack && totalMs > 0
              ? (value) {
                  controller.seek(
                    Duration(milliseconds: (value * totalMs).round()),
                  );
                }
              : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _formatDuration(state.position),
                style: EvalTheme.monoStyle(
                  fontSize: 11,
                  color: EvalColors.textSecondary,
                ),
              ),
              Text(
                _formatDuration(state.duration),
                style: EvalTheme.monoStyle(
                  fontSize: 11,
                  color: EvalColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
