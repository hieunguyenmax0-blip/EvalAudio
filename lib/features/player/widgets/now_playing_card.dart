import 'dart:io';

import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_disc.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_waveform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class NowPlayingCard extends ConsumerStatefulWidget {
  const NowPlayingCard({super.key, this.compact = false});

  final bool compact;

  @override
  ConsumerState<NowPlayingCard> createState() => _NowPlayingCardState();
}

class _NowPlayingCardState extends ConsumerState<NowPlayingCard> {
  bool _preferDotDisc = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = state.currentTrack;
    final coverPath = track?.coverArtPath;
    final hasValidCover =
        coverPath != null && coverPath.isNotEmpty && File(coverPath).existsSync();

    final artworkWidget = GestureDetector(
      onTap: hasValidCover
          ? () => setState(() => _preferDotDisc = !_preferDotDisc)
          : null,
      child: Tooltip(
        message: hasValidCover
            ? (_preferDotDisc
                ? 'Tap to show Cover Art'
                : 'Tap to show Dot-Matrix Disc')
            : 'Dot-Matrix Turntable',
        child: hasValidCover && !_preferDotDisc
            ? _CoverArtFrame(
                coverPath: coverPath,
                size: widget.compact ? 152 : 168,
                isPlaying: state.isPlaying,
                badge: track!.extension,
              )
            : DotMatrixDisc(
                isPlaying: state.isPlaying,
                size: widget.compact ? 152 : 168,
                centerLabel: track?.extension ?? 'EVAL',
              ),
      ),
    );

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
          if (widget.compact)
            Column(
              children: [
                artworkWidget,
                const SizedBox(height: 16),
                _TrackIdentity(state: state, centered: true),
              ],
            )
          else
            Row(
              children: [
                artworkWidget,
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

class _CoverArtFrame extends StatelessWidget {
  const _CoverArtFrame({
    required this.coverPath,
    required this.size,
    required this.isPlaying,
    required this.badge,
  });

  final String coverPath;
  final double size;
  final bool isPlaying;
  final String badge;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isPlaying ? EvalColors.accent : EvalColors.borderActive,
          width: 1.5,
        ),
        color: EvalColors.background,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            File(coverPath),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => DotMatrixDisc(
              isPlaying: isPlaying,
              size: size,
              centerLabel: badge,
            ),
          ),
          Positioned(
            right: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: EvalColors.background.withAlpha(210),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: EvalColors.borderActive),
              ),
              child: Text(
                badge,
                style: EvalTheme.monoStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: isPlaying ? EvalColors.accent : EvalColors.textPrimary,
                ),
              ),
            ),
          ),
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
          track?.artist ?? 'Drop FLAC, WAV, or MP3 files anywhere to start',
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
    final canSeek = state.hasTrack && totalMs > 0;
    final trackSeed = state.currentTrack?.id ?? 'eval_audio_standby';

    return Column(
      children: [
        DotMatrixWaveform(
          progress: state.progress,
          isPlaying: state.isPlaying,
          enabled: canSeek,
          trackSeed: trackSeed,
          onSeekRatio: canSeek
              ? (ratio) {
                  controller.seek(
                    Duration(milliseconds: (ratio * totalMs).round()),
                  );
                }
              : null,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              DotMatrixDisplay(
                text: _formatDuration(state.position),
                dotRadius: 1.15,
                dotSpacing: 2.9,
                charSpacing: 4.0,
                activeColor: state.isPlaying
                    ? EvalColors.accent
                    : EvalColors.textPrimary,
                showInactiveDots: false,
              ),
              DotMatrixDisplay(
                text: _formatDuration(state.duration),
                dotRadius: 1.15,
                dotSpacing: 2.9,
                charSpacing: 4.0,
                activeColor: EvalColors.textSecondary,
                showInactiveDots: false,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
