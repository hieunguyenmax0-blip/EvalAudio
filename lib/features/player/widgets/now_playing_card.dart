import 'dart:io';

import 'package:eval_audio/core/platform/platform_capabilities.dart';
import 'package:eval_audio/features/lyrics/fullscreen_lyrics_screen.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/features/player/widgets/audio_specs_card.dart';
import 'package:eval_audio/features/player/widgets/tag_editor_dialog.dart';
import 'package:eval_audio/features/settings/settings_models.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_waveform.dart';
import 'package:eval_audio/ui/widgets/vinyl_sleeve_disc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class NowPlayingCard extends ConsumerWidget {
  const NowPlayingCard({
    super.key,
    this.compact = false,
    this.showSeekSection = true,
    this.dashboardLeftMode = false,
  });

  final bool compact;
  final bool showSeekSection;
  final bool dashboardLeftMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerControllerProvider);
    final caps = ref.watch(platformCapabilitiesProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = state.currentTrack;

    final tapAction = (state.hasTrack || state.filteredLibraryTracks.isNotEmpty)
        ? controller.playOrPause
        : null;
    final sleeveSize = dashboardLeftMode ? 112.0 : (compact ? 128.0 : 148.0);

    final Widget artworkWidget = switch (state.albumArtStyle) {
      EvalAlbumArtStyle.vinylDisc => VinylSleeveDisc(
          isPlaying: state.isPlaying,
          coverPath: track?.coverArtPath,
          isRemoteCover: track?.isRemoteCoverArt ?? false,
          badge: track?.extension ?? 'EVAL',
          isLossless: track?.isLossless ?? false,
          playbackRate: state.playbackRate,
          sleeveSize: sleeveSize,
          onTap: tapAction,
        ),
      EvalAlbumArtStyle.staticCover => _StaticCoverArt(
          size: sleeveSize,
          coverPath: track?.coverArtPath,
          isRemoteCover: track?.isRemoteCoverArt ?? false,
          badge: track?.extension ?? 'EVAL',
          isLossless: track?.isLossless ?? false,
          onTap: tapAction,
        ),
      EvalAlbumArtStyle.minimal => _MinimalDeckBadge(
          isPlaying: state.isPlaying,
          badge: track?.extension ?? 'EVAL',
          isLossless: track?.isLossless ?? false,
          onTap: tapAction,
        ),
    };

    final quickActions = <Widget>[
      if (track != null && !track.isRemoteStream) ...[
        Tooltip(
          message: track.isFavorite
              ? 'Remove Favorite (synced via LAN)'
              : 'Mark Favorite (synced via LAN)',
          child: InkWell(
            onTap: () => controller.toggleFavorite(track),
            borderRadius: BorderRadius.circular(8),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: track.isFavorite
                    ? EvalColors.accentSoft
                    : EvalColors.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: track.isFavorite
                      ? EvalColors.accent.withAlpha(155)
                      : EvalColors.border,
                ),
              ),
              child: Icon(
                track.isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: 13,
                color: track.isFavorite
                    ? EvalColors.accent
                    : EvalColors.textSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: 'Auto-Tag, Fix Title/Artist & Cover Art',
          child: InkWell(
            onTap: () => QuickTagEditorDialog.show(context, track),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: EvalColors.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: EvalColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.auto_fix_high_rounded,
                    size: 12,
                    color: EvalColors.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'TAG',
                    style: EvalTheme.monoStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
      ],
      if (track != null) ...[
        Tooltip(
          message: 'Fullscreen Immersive Lyrics',
          child: InkWell(
            onTap: () => FullscreenLyricsScreen.open(context),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: EvalColors.surfaceElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: EvalColors.border),
              ),
              child: const Icon(
                Icons.open_in_full_rounded,
                size: 13,
                color: EvalColors.textSecondary,
              ),
            ),
          ),
        ),
      ],
    ];

    final statusBadge = _StatusBadge(
      isPlaying: state.isPlaying,
      isLossless: track?.isLossless ?? false,
      isStream: track?.isRemoteStream ?? false,
      onTapTelemetry: () => AudioSpecsCard.showTelemetryDialog(context),
    );

    return BentoCard(
      label: dashboardLeftMode ? 'Deck' : 'Now Playing',
      isActive: state.isPlaying,
      transparentHero: true,
      padding: EdgeInsets.all(dashboardLeftMode ? 15 : 18),
      trailing: dashboardLeftMode
          ? statusBadge
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...quickActions,
                if (track != null) const SizedBox(width: 8),
                statusBadge,
              ],
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact || dashboardLeftMode)
            Column(
              children: [
                artworkWidget,
                SizedBox(height: dashboardLeftMode ? 14 : 16),
                _TrackIdentity(
                  state: state,
                  caps: caps,
                  centered: true,
                  showInlineSpecsStrip: !dashboardLeftMode,
                  onTapTelemetry: () =>
                      AudioSpecsCard.showTelemetryDialog(context),
                ),
                if (dashboardLeftMode && quickActions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: quickActions,
                  ),
                ],
              ],
            )
          else
            Row(
              children: [
                artworkWidget,
                const SizedBox(width: 20),
                Expanded(
                  child: _TrackIdentity(
                    state: state,
                    caps: caps,
                    centered: false,
                    showInlineSpecsStrip: true,
                    onTapTelemetry: () =>
                        AudioSpecsCard.showTelemetryDialog(context),
                  ),
                ),
              ],
            ),
          if (showSeekSection) ...[
            const SizedBox(height: 18),
            NowPlayingSeekWaveform(state: state, controller: controller),
          ],
        ],
      ),
    );
  }
}

class _StaticCoverArt extends StatelessWidget {
  const _StaticCoverArt({
    required this.size,
    required this.coverPath,
    required this.isRemoteCover,
    required this.badge,
    required this.isLossless,
    this.onTap,
  });

  final double size;
  final String? coverPath;
  final bool isRemoteCover;
  final String badge;
  final bool isLossless;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hasFile = coverPath != null &&
        coverPath!.isNotEmpty &&
        !isRemoteCover &&
        File(coverPath!).existsSync();
    final accent = isLossless ? EvalColors.hiResGold : EvalColors.accent;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: EvalColors.background,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(165),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasFile)
                Image.file(File(coverPath!), fit: BoxFit.cover)
              else if (isRemoteCover &&
                  coverPath != null &&
                  coverPath!.isNotEmpty)
                Image.network(coverPath!, fit: BoxFit.cover)
              else
                Center(
                  child: Icon(
                    Icons.album_rounded,
                    size: size * 0.36,
                    color: accent,
                  ),
                ),
              Positioned(
                left: 8,
                bottom: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha(155),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badge,
                    style: EvalTheme.monoStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MinimalDeckBadge extends StatelessWidget {
  const _MinimalDeckBadge({
    required this.isPlaying,
    required this.badge,
    required this.isLossless,
    this.onTap,
  });

  final bool isPlaying;
  final String badge;
  final bool isLossless;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = isLossless ? EvalColors.hiResGold : EvalColors.accent;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: EvalColors.background.withAlpha(185),
          border: Border.all(
            color: isPlaying ? accent : EvalColors.borderActive,
            width: 1.5,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isPlaying ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
              size: 24,
              color: accent,
            ),
            const SizedBox(height: 2),
            Text(
              badge,
              style: EvalTheme.monoStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
                color: EvalColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.isPlaying,
    required this.isLossless,
    required this.isStream,
    this.onTapTelemetry,
  });

  final bool isPlaying;
  final bool isLossless;
  final bool isStream;
  final VoidCallback? onTapTelemetry;

  @override
  Widget build(BuildContext context) {
    final text = isStream
        ? (isLossless ? 'LIVE FLAC' : 'LIVE STREAM')
        : (isLossless ? 'LOSSLESS' : (isPlaying ? 'ACTIVE' : 'STANDBY'));
    final color = isLossless
        ? EvalColors.hiResGold
        : (isPlaying ? EvalColors.accent : EvalColors.textSecondary);

    return Tooltip(
      message: 'Signal Telemetry (Click for Codec, Sample Rate & Bitrate)',
      child: InkWell(
        onTap: onTapTelemetry,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: color.withAlpha(28),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withAlpha(110)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.waves_rounded, size: 11, color: color),
              const SizedBox(width: 4),
              Text(
                text,
                style: EvalTheme.monoStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: color,
                  letterSpacing: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrackIdentity extends StatelessWidget {
  const _TrackIdentity({
    required this.state,
    required this.caps,
    required this.centered,
    required this.showInlineSpecsStrip,
    required this.onTapTelemetry,
  });

  final EvalPlayerState state;
  final PlatformCapabilities caps;
  final bool centered;
  final bool showInlineSpecsStrip;
  final VoidCallback onTapTelemetry;

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final specs = state.techSpecs;
    final align = centered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.left;
    final ambient = AmbientSurfaceScope.maybeOf(context);

    final formatPart = track != null
        ? (specs.codec != '—' ? specs.formattedCodec : track.extension)
        : 'FLAC / PCM';
    final bitratePart = specs.bitrateBps != null
        ? specs.formattedBitrate
        : (specs.sampleRateHz != null
            ? specs.formattedSampleRate
            : (track != null && track.isLossless ? 'LOSSLESS' : 'STANDBY'));
    final outputPart = caps.supportsWasapiExclusive
        ? (state.exclusiveAudio ? 'WASAPI EXCL' : 'WASAPI')
        : (state.selectedAudioDevice.name == 'auto'
            ? 'AUDIOTRACK'
            : state.selectedAudioDevice.description.toUpperCase());
    final isHiRes = specs.isHiRes || (track?.isLossless ?? false);
    final stripAccent = isHiRes
        ? EvalColors.hiResGold
        : (state.isPlaying ? EvalColors.accent : EvalColors.textSecondary);

    return Column(
      crossAxisAlignment: align,
      children: [
        Text(
          track?.title ?? 'NO TRACK LOADED',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: const TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            color: EvalColors.textPrimary,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          track?.artist ?? 'Drop local FLAC, WAV, or MP3 files anywhere to start',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: const TextStyle(
            fontSize: 13.5,
            color: EvalColors.textSecondary,
          ),
        ),
        const SizedBox(height: 9),
        if (showInlineSpecsStrip)
          Tooltip(
            message: 'Signal Path Telemetry — Tap for full DAC & Codec readout',
            child: InkWell(
              onTap: onTapTelemetry,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: ambient?.enabled == true
                      ? EvalColors.background.withAlpha(155)
                      : EvalColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: state.isPlaying
                        ? stripAccent.withAlpha(110)
                        : EvalColors.border,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 5.5,
                      height: 5.5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: stripAccent,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        '$formatPart  •  $bitratePart  •  $outputPart',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: EvalTheme.monoStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: isHiRes
                              ? EvalColors.hiResGold
                              : EvalColors.textPrimary,
                          letterSpacing: 0.9,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: ambient?.enabled == true
                  ? EvalColors.background.withAlpha(145)
                  : EvalColors.surfaceElevated,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: EvalColors.border),
            ),
            child: Text(
              track != null
                  ? '${track.album.toUpperCase()}  •  ${track.isRemoteStream ? 'LIVE STREAM' : 'TRK ${state.currentIndex + 1}/${state.queue.length}'}'
                  : 'ONE CORE  •  ADAPTIVE SKINS',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: EvalTheme.monoStyle(
                fontSize: 9.5,
                color: EvalColors.textSecondary,
                letterSpacing: 1.0,
              ),
            ),
          ),
      ],
    );
  }
}

/// Interactive Red Dot-Matrix Waveform + LED Timestamps, shared between
/// Mobile/2-Column `NowPlayingCard` and the 3-Column Windows Center Deck.
class NowPlayingSeekWaveform extends StatelessWidget {
  const NowPlayingSeekWaveform({
    super.key,
    required this.state,
    required this.controller,
    this.waveformHeight = 58,
    this.waveformRows = 7,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final double waveformHeight;
  final int waveformRows;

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
    final canSeek = state.hasTrack &&
        totalMs > 0 &&
        !(state.currentTrack?.isRemoteStream ?? false);
    final trackSeed = state.currentTrack?.id ?? 'eval_audio_standby';

    return Column(
      children: [
        DotMatrixWaveform(
          progress: state.progress,
          isPlaying: state.isPlaying,
          enabled: canSeek || state.isPlaying,
          trackSeed: trackSeed,
          height: waveformHeight,
          rows: waveformRows,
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
                text: totalMs > 0 ? _formatDuration(state.duration) : 'LIVE',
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
