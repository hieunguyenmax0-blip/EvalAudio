import 'dart:async';
import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/lyrics/lrc_parser.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/features/settings/settings_models.dart';
import 'package:eval_audio/ui/theme/cover_color_extractor.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/ambient_glow_backdrop.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_waveform.dart';
import 'package:eval_audio/ui/widgets/vinyl_sleeve_disc.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Apple Music × Nothing OS **Fullscreen Immersive Lyrics Stage**.
///
/// Features:
/// - Dynamic cover-art [AmbientGlowBackdrop] morphing smoothly between albums
/// - Huge, smooth-scaling synced lyrics with top/bottom cinematic `ShaderMask`
/// - Tap any line to seek, strictly-scoped internal scroll, user-scroll lock
/// - Adaptive Desktop (2-column Vinyl + Huge Lyrics) & Mobile layouts
class FullscreenLyricsScreen extends ConsumerStatefulWidget {
  const FullscreenLyricsScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => const FullscreenLyricsScreen(),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  ConsumerState<FullscreenLyricsScreen> createState() =>
      _FullscreenLyricsScreenState();
}

class _FullscreenLyricsScreenState
    extends ConsumerState<FullscreenLyricsScreen> {
  final ScrollController _scrollController = ScrollController();

  String? _loadedTrackSignature;
  bool _isLoading = false;
  bool _showTranslation = true;
  bool _isUserScrolling = false;
  ParsedLyrics? _lyrics;
  List<GlobalKey> _lineKeys = const [];
  int _lastActiveIndex = -1;
  Timer? _resumeAutoScrollTimer;

  @override
  void dispose() {
    _resumeAutoScrollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _setLyricsState(ParsedLyrics? next) {
    _lyrics = next;
    _lineKeys = next == null
        ? const []
        : List<GlobalKey>.generate(next.lines.length, (_) => GlobalKey());
    _lastActiveIndex = -1;
    _isUserScrolling = false;
    _resumeAutoScrollTimer?.cancel();
  }

  String _signatureFor(AudioTrack track) =>
      '${track.id}|${track.title.trim()}|${track.artist.trim()}';

  Future<void> _loadLyrics(AudioTrack track) async {
    final signature = _signatureFor(track);
    setState(() {
      _loadedTrackSignature = signature;
      _isLoading = true;
    });
    final service = ref.read(lyricsServiceProvider);
    final result = await service.getLyricsForTrack(track);
    if (!mounted || _loadedTrackSignature != signature) return;
    setState(() {
      _setLyricsState(result);
      _isLoading = false;
    });
  }

  Future<void> _nudgeOffset(AudioTrack track, int deltaMs) async {
    final current = _lyrics;
    if (current == null || current.isEmpty || current.isInstrumental) return;
    final service = ref.read(lyricsServiceProvider);
    final updated = await service.updateOffsetMs(
      track.id,
      current,
      current.offsetMs + deltaMs,
    );
    if (!mounted) return;
    setState(() => _lyrics = updated);
  }

  Future<void> _alignLineToNow(AudioTrack track, LyricLine line) async {
    final current = _lyrics;
    if (current == null || !current.isSynced) return;
    final pos = ref.read(playerControllerProvider).position;
    final service = ref.read(lyricsServiceProvider);
    final updated = await service.alignLineToPosition(
      trackId: track.id,
      current: current,
      line: line,
      position: pos,
    );
    if (!mounted) return;
    setState(() => _lyrics = updated);
  }

  void _onUserScrolled() {
    if (!mounted) return;
    if (!_isUserScrolling) {
      setState(() => _isUserScrolling = true);
    }
    _resumeAutoScrollTimer?.cancel();
    _resumeAutoScrollTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && _isUserScrolling) {
        setState(() => _isUserScrolling = false);
        _scrollToLine(_lastActiveIndex, force: true);
      }
    });
  }

  void _snapBackToActiveLine() {
    _resumeAutoScrollTimer?.cancel();
    setState(() => _isUserScrolling = false);
    _scrollToLine(_lastActiveIndex, force: true);
  }

  void _scrollToLine(int index, {bool force = false}) {
    if (!force && (_isUserScrolling || index == _lastActiveIndex)) return;
    _lastActiveIndex = index;
    if (index < 0 || index >= _lineKeys.length) return;
    if (!_scrollController.hasClients) return;

    final ctx = _lineKeys[index].currentContext;
    if (ctx == null) return;
    final renderObject = ctx.findRenderObject();
    if (renderObject == null || !renderObject.attached) return;

    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) return;
    final revealed = viewport.getOffsetToReveal(renderObject, 0.36);
    final targetOffset = revealed.offset.clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    if ((targetOffset - _scrollController.offset).abs() < 1.5) return;

    unawaited(
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final controller = ref.read(playerControllerProvider.notifier);
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      unawaited(controller.playOrPause());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      unawaited(controller.next());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      unawaited(controller.previous());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds;
    final mins = (total ~/ 60).toString().padLeft(2, '0');
    final secs = (total % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = state.currentTrack;

    final paletteAsync = ref.watch(ambientPaletteProvider);
    final palette = paletteAsync.asData?.value ??
        CoverColorExtractor.fallbackFor(isLossless: track?.isLossless ?? false);

    if (track != null && _signatureFor(track) != _loadedTrackSignature) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _signatureFor(track) != _loadedTrackSignature) {
          unawaited(_loadLyrics(track));
        }
      });
    } else if (track == null && _loadedTrackSignature != null) {
      _loadedTrackSignature = null;
      _setLyricsState(null);
    }

    final lyrics = _lyrics;
    final isInstrumental = lyrics?.isInstrumental ?? false;
    final activeIndex = lyrics?.activeLineIndexAt(state.position) ?? -1;

    if (activeIndex >= 0 && !_isUserScrolling) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToLine(activeIndex);
      });
    } else if (activeIndex >= 0) {
      _lastActiveIndex = activeIndex;
    }

    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: const Color(0xFF070709),
        body: AmbientGlowBackdrop(
          palette: palette,
          enabled: state.ambientGlowEnabled,
          pureOledBlack:
              state.themeSurfaceMode == EvalThemeSurfaceMode.oledBlack,
          coverPath: track?.coverArtPath,
          isRemoteCover: track?.isRemoteCoverArt ?? false,
          isPlaying: state.isPlaying,
          immersive: true,
          child: DotGridBackdrop(
            dotColor: state.ambientGlowEnabled
                ? Colors.white.withAlpha(15)
                : const Color(0xFF19191C),
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 860;
                  return Padding(
                    padding: EdgeInsets.all(isWide ? 26 : 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _TopImmersiveBar(
                          state: state,
                          lyrics: lyrics,
                          isWide: isWide,
                          showTranslation: _showTranslation,
                          onToggleGlow: controller.toggleAmbientGlow,
                          onToggleTranslation: () => setState(
                            () => _showTranslation = !_showTranslation,
                          ),
                          onNudgeOffset: track != null
                              ? (delta) => _nudgeOffset(track, delta)
                              : null,
                          onClose: () => Navigator.of(context).pop(),
                        ),
                        SizedBox(height: isWide ? 24 : 14),
                        Expanded(
                          child: isWide
                              ? Row(
                                  children: [
                                    Expanded(
                                      flex: 42,
                                      child: _DesktopVinylColumn(
                                        state: state,
                                        controller: controller,
                                        formatDuration: _formatDuration,
                                      ),
                                    ),
                                    const SizedBox(width: 36),
                                    Expanded(
                                      flex: 58,
                                      child: _buildLyricsStage(
                                        track: track,
                                        lyrics: lyrics,
                                        isInstrumental: isInstrumental,
                                        activeIndex: activeIndex,
                                        isWide: true,
                                        glowColor: palette.primary,
                                        controller: controller,
                                      ),
                                    ),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (track != null)
                                      _MobileTrackHeader(
                                        track: track,
                                        onToggleFav: () =>
                                            controller.toggleFavorite(track),
                                      ),
                                    const SizedBox(height: 12),
                                    Expanded(
                                      child: _buildLyricsStage(
                                        track: track,
                                        lyrics: lyrics,
                                        isInstrumental: isInstrumental,
                                        activeIndex: activeIndex,
                                        isWide: false,
                                        glowColor: palette.primary,
                                        controller: controller,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    _CompactTransportFooter(
                                      state: state,
                                      controller: controller,
                                      formatDuration: _formatDuration,
                                    ),
                                  ],
                                ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLyricsStage({
    required AudioTrack? track,
    required ParsedLyrics? lyrics,
    required bool isInstrumental,
    required int activeIndex,
    required bool isWide,
    required Color glowColor,
    required PlayerController controller,
  }) {
    if (track == null) {
      return Center(
        child: Text(
          'NO TRACK PLAYING',
          style: EvalTheme.monoStyle(
            fontSize: 13,
            color: EvalColors.textSecondary,
            letterSpacing: 2.0,
          ),
        ),
      );
    }

    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: EvalColors.accent,
        ),
      );
    }

    if (isInstrumental) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.piano_rounded,
              size: 46,
              color: glowColor.withAlpha(220),
            ),
            const SizedBox(height: 14),
            Text(
              'PURE INSTRUMENTAL',
              style: EvalTheme.monoStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: EvalColors.hiResGold,
                letterSpacing: 2.2,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              track.title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                color: EvalColors.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    if (lyrics == null || lyrics.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.lyrics_outlined,
              size: 42,
              color: EvalColors.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              'NO SYNCED LYRICS AVAILABLE',
              style: EvalTheme.monoStyle(
                fontSize: 12,
                color: EvalColors.textSecondary,
                letterSpacing: 1.6,
              ),
            ),
          ],
        ),
      );
    }

    return Stack(
      children: [
        ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
            stops: [0.0, 0.10, 0.88, 1.0],
          ).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) _onUserScrolled();
            },
            child: NotificationListener<UserScrollNotification>(
              onNotification: (n) {
                if (n.direction != ScrollDirection.idle) {
                  _onUserScrolled();
                }
                return false;
              },
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final alignment =
                      ref.read(playerControllerProvider).lyricsAlignment;
                  final isCentered = alignment == EvalLyricsAlignment.center ||
                      (alignment == EvalLyricsAlignment.auto && !isWide);
                  final sidePad = isWide
                      ? (constraints.maxWidth * 0.06).clamp(16.0, 42.0)
                      : (constraints.maxWidth * 0.06).clamp(12.0, 28.0);
                  final textAlign =
                      isCentered ? TextAlign.center : TextAlign.left;
                  final crossAlign = isCentered
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start;
                  final scalePivot =
                      isCentered ? Alignment.center : Alignment.centerLeft;

                  return SingleChildScrollView(
                    controller: _scrollController,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.symmetric(
                      vertical: isWide ? 84 : 52,
                      horizontal: sidePad,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 660),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: List<Widget>.generate(lyrics.lines.length,
                              (idx) {
                            final line = lyrics.lines[idx];
                            final isActive =
                                lyrics.isSynced && idx == activeIndex;
                            final isPast = lyrics.isSynced &&
                                activeIndex >= 0 &&
                                idx < activeIndex;
                            final translation = _showTranslation
                                ? lyrics.translationForIndex(idx)
                                : null;

                            return Container(
                              key: idx < _lineKeys.length
                                  ? _lineKeys[idx]
                                  : null,
                              margin:
                                  EdgeInsets.only(bottom: isWide ? 20 : 16),
                              child: InkWell(
                                onTap: lyrics.isSynced
                                    ? () {
                                        final target = line.timestamp -
                                            Duration(
                                              milliseconds: lyrics.offsetMs,
                                            );
                                        controller.seek(
                                          target.isNegative
                                              ? Duration.zero
                                              : target,
                                        );
                                        _snapBackToActiveLine();
                                      }
                                    : null,
                                onLongPress: lyrics.isSynced
                                    ? () => _alignLineToNow(track, line)
                                    : null,
                                onSecondaryTap: lyrics.isSynced
                                    ? () => _alignLineToNow(track, line)
                                    : null,
                                borderRadius: BorderRadius.circular(14),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  child: AnimatedScale(
                                    scale: isActive ? 1.03 : 1.0,
                                    alignment: scalePivot,
                                    duration:
                                        const Duration(milliseconds: 280),
                                    curve: Curves.easeOutCubic,
                                    child: Column(
                                      crossAxisAlignment: crossAlign,
                                      children: [
                                        AnimatedDefaultTextStyle(
                                          duration: const Duration(
                                            milliseconds: 260,
                                          ),
                                          curve: Curves.easeOutCubic,
                                          style: TextStyle(
                                            fontSize: (isActive
                                                    ? (isWide ? 28 : 23)
                                                    : (isWide ? 21 : 18)) *
                                                ref
                                                    .read(
                                                      playerControllerProvider,
                                                    )
                                                    .lyricsFontScale,
                                            fontWeight: isActive
                                                ? FontWeight.w800
                                                : FontWeight.w600,
                                            height: 1.34,
                                            color: isActive
                                                ? Colors.white
                                                : (isPast
                                                    ? Colors.white
                                                        .withAlpha(72)
                                                    : Colors.white
                                                        .withAlpha(122)),
                                            shadows: isActive
                                                ? [
                                                    Shadow(
                                                      color: glowColor
                                                          .withAlpha(155),
                                                      blurRadius: 22,
                                                    ),
                                                  ]
                                                : null,
                                          ),
                                          child: Text(
                                            line.text,
                                            textAlign: textAlign,
                                          ),
                                        ),
                                        if (translation != null &&
                                            translation.isNotEmpty) ...[
                                          const SizedBox(height: 5),
                                          Text(
                                            translation,
                                            textAlign: textAlign,
                                            style: TextStyle(
                                              fontSize: isActive
                                                  ? (isWide ? 16 : 14)
                                                  : (isWide ? 13.5 : 12.5),
                                              fontWeight: isActive
                                                  ? FontWeight.w500
                                                  : FontWeight.w400,
                                              height: 1.35,
                                              color: isActive
                                                  ? EvalColors.hiResGold
                                                      .withAlpha(235)
                                                  : EvalColors.hiResGold
                                                      .withAlpha(90),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        if (_isUserScrolling && lyrics.isSynced)
          Positioned(
            right: 12,
            bottom: 12,
            child: Material(
              color: EvalColors.accent,
              borderRadius: BorderRadius.circular(999),
              elevation: 6,
              child: InkWell(
                onTap: _snapBackToActiveLine,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.my_location_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'SYNC LINE',
                        style: EvalTheme.monoStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _TopImmersiveBar extends StatelessWidget {
  const _TopImmersiveBar({
    required this.state,
    required this.lyrics,
    required this.isWide,
    required this.showTranslation,
    required this.onToggleGlow,
    required this.onToggleTranslation,
    required this.onClose,
    this.onNudgeOffset,
  });

  final EvalPlayerState state;
  final ParsedLyrics? lyrics;
  final bool isWide;
  final bool showTranslation;
  final VoidCallback onToggleGlow;
  final VoidCallback onToggleTranslation;
  final ValueChanged<int>? onNudgeOffset;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final hasSynced =
        lyrics != null && lyrics!.isSynced && !lyrics!.isInstrumental;
    final offsetSec = ((lyrics?.offsetMs ?? 0) / 1000.0).toStringAsFixed(1);

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: state.isPlaying
                    ? EvalColors.accent
                    : EvalColors.textMuted,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'IMMERSIVE LYRICS',
              style: EvalTheme.monoStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: EvalColors.textPrimary,
                letterSpacing: 2.0,
              ),
            ),
            if (track != null && isWide) ...[
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: EvalColors.surface.withAlpha(185),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: track.isLossless
                        ? EvalColors.hiResGold.withAlpha(140)
                        : EvalColors.border,
                  ),
                ),
                child: Text(
                  track.isLossless
                      ? '${track.extension} • LOSSLESS'
                      : track.extension,
                  style: EvalTheme.monoStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: track.isLossless
                        ? EvalColors.hiResGold
                        : EvalColors.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasSynced && onNudgeOffset != null && isWide) ...[
              _ImmersivePill(
                label: '-0.5s',
                onTap: () => onNudgeOffset!(-500),
              ),
              const SizedBox(width: 4),
              Text(
                '${(lyrics?.offsetMs ?? 0) >= 0 ? '+' : ''}${offsetSec}s',
                style: EvalTheme.monoStyle(
                  fontSize: 9.5,
                  color: EvalColors.textSecondary,
                ),
              ),
              const SizedBox(width: 4),
              _ImmersivePill(
                label: '+0.5s',
                onTap: () => onNudgeOffset!(500),
              ),
              const SizedBox(width: 8),
            ],
            if (lyrics?.hasTranslation ?? false) ...[
              _ImmersivePill(
                icon: Icons.translate_rounded,
                label: showTranslation ? 'VI: ON' : 'VI: OFF',
                active: showTranslation,
                onTap: onToggleTranslation,
              ),
              const SizedBox(width: 8),
            ],
            _ImmersivePill(
              icon: Icons.auto_awesome_rounded,
              label: state.ambientGlowEnabled ? 'GLOW' : 'FLAT',
              active: state.ambientGlowEnabled,
              onTap: onToggleGlow,
            ),
            const SizedBox(width: 8),
            _ImmersivePill(
              icon: Icons.close_fullscreen_rounded,
              label: isWide ? 'EXIT (ESC)' : 'EXIT',
              onTap: onClose,
            ),
          ],
        ),
      ],
    );
  }
}

class _DesktopVinylColumn extends StatelessWidget {
  const _DesktopVinylColumn({
    required this.state,
    required this.controller,
    required this.formatDuration,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final String Function(Duration) formatDuration;

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final totalMs = state.duration.inMilliseconds;
    final canSeek = state.hasTrack &&
        totalMs > 0 &&
        !(track?.isRemoteStream ?? false);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              VinylSleeveDisc(
                isPlaying: state.isPlaying,
                coverPath: track?.coverArtPath,
                isRemoteCover: track?.isRemoteCoverArt ?? false,
                badge: track?.extension ?? 'EVAL',
                isLossless: track?.isLossless ?? false,
                playbackRate: state.playbackRate,
                sleeveSize: 186,
                onTap: state.hasTrack ? controller.playOrPause : null,
              ),
              const SizedBox(height: 24),
              Text(
                track?.title ?? 'NO TRACK PLAYING',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                track != null ? '${track.artist}  •  ${track.album}' : '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: Colors.white.withAlpha(175),
                ),
              ),
              const SizedBox(height: 20),
              DotMatrixWaveform(
                progress: state.progress,
                isPlaying: state.isPlaying,
                enabled: canSeek || state.isPlaying,
                trackSeed: track?.id ?? 'immersive_idle',
                onSeekRatio: canSeek
                    ? (ratio) => controller.seek(
                          Duration(milliseconds: (ratio * totalMs).round()),
                        )
                    : null,
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  DotMatrixDisplay(
                    text: formatDuration(state.position),
                    dotRadius: 1.1,
                    dotSpacing: 2.8,
                    charSpacing: 3.8,
                    activeColor: EvalColors.textPrimary,
                    showInactiveDots: false,
                  ),
                  DotMatrixDisplay(
                    text: totalMs > 0 ? formatDuration(state.duration) : 'LIVE',
                    dotRadius: 1.1,
                    dotSpacing: 2.8,
                    charSpacing: 3.8,
                    activeColor: EvalColors.textSecondary,
                    showInactiveDots: false,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _ImmersiveIconBtn(
                    icon: Icons.shuffle_rounded,
                    active: state.isShuffle,
                    onTap: controller.toggleShuffle,
                  ),
                  const SizedBox(width: 12),
                  _ImmersiveIconBtn(
                    icon: Icons.skip_previous_rounded,
                    onTap: state.hasTrack ? controller.previous : null,
                  ),
                  const SizedBox(width: 14),
                  Material(
                    color: EvalColors.accent,
                    borderRadius: BorderRadius.circular(18),
                    child: InkWell(
                      onTap: state.hasTrack ? controller.playOrPause : null,
                      borderRadius: BorderRadius.circular(18),
                      child: SizedBox(
                        width: 60,
                        height: 52,
                        child: Icon(
                          state.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 30,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  _ImmersiveIconBtn(
                    icon: Icons.skip_next_rounded,
                    onTap: state.hasTrack ? controller.next : null,
                  ),
                  const SizedBox(width: 12),
                  _ImmersiveIconBtn(
                    icon: (track?.isFavorite ?? false)
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    active: track?.isFavorite ?? false,
                    onTap: track != null
                        ? () => controller.toggleFavorite(track)
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileTrackHeader extends StatelessWidget {
  const _MobileTrackHeader({
    required this.track,
    required this.onToggleFav,
  });

  final AudioTrack track;
  final VoidCallback onToggleFav;

  @override
  Widget build(BuildContext context) {
    final coverPath = track.coverArtPath;
    final hasCover = coverPath != null &&
        coverPath.isNotEmpty &&
        !coverPath.startsWith('http') &&
        File(coverPath).existsSync();

    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: EvalColors.surface,
            border: Border.all(color: EvalColors.borderActive),
          ),
          clipBehavior: Clip.antiAlias,
          child: hasCover
              ? Image.file(File(coverPath), fit: BoxFit.cover)
              : const Icon(Icons.album_rounded, color: EvalColors.textMuted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: Colors.white.withAlpha(170),
                ),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: onToggleFav,
          icon: Icon(
            track.isFavorite
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            color: track.isFavorite
                ? EvalColors.accent
                : EvalColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _CompactTransportFooter extends StatelessWidget {
  const _CompactTransportFooter({
    required this.state,
    required this.controller,
    required this.formatDuration,
  });

  final EvalPlayerState state;
  final PlayerController controller;
  final String Function(Duration) formatDuration;

  @override
  Widget build(BuildContext context) {
    final totalMs = state.duration.inMilliseconds;
    final canSeek = state.hasTrack &&
        totalMs > 0 &&
        !(state.currentTrack?.isRemoteStream ?? false);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: EvalColors.surface.withAlpha(190),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: EvalColors.borderActive),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DotMatrixWaveform(
            progress: state.progress,
            isPlaying: state.isPlaying,
            enabled: canSeek || state.isPlaying,
            trackSeed: state.currentTrack?.id ?? 'mobile_immersive',
            onSeekRatio: canSeek
                ? (ratio) => controller.seek(
                      Duration(milliseconds: (ratio * totalMs).round()),
                    )
                : null,
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _ImmersiveIconBtn(
                icon: Icons.skip_previous_rounded,
                onTap: state.hasTrack ? controller.previous : null,
              ),
              Material(
                color: EvalColors.accent,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: state.hasTrack ? controller.playOrPause : null,
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: 54,
                    height: 44,
                    child: Icon(
                      state.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 26,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              _ImmersiveIconBtn(
                icon: Icons.skip_next_rounded,
                onTap: state.hasTrack ? controller.next : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImmersivePill extends StatelessWidget {
  const _ImmersivePill({
    required this.label,
    required this.onTap,
    this.icon,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? EvalColors.accentSoft
              : EvalColors.surface.withAlpha(190),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active
                ? EvalColors.accent.withAlpha(160)
                : EvalColors.borderActive,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 13,
                color: active ? EvalColors.accent : EvalColors.textSecondary,
              ),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: EvalTheme.monoStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: active ? EvalColors.accent : EvalColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImmersiveIconBtn extends StatelessWidget {
  const _ImmersiveIconBtn({
    required this.icon,
    this.active = false,
    this.onTap,
  });

  final IconData icon;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active
          ? EvalColors.accentSoft
          : EvalColors.surfaceElevated.withAlpha(190),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active
                  ? EvalColors.accent.withAlpha(160)
                  : EvalColors.border,
            ),
          ),
          child: Icon(
            icon,
            size: 20,
            color: onTap == null
                ? EvalColors.textMuted
                : (active ? EvalColors.accent : EvalColors.textPrimary),
          ),
        ),
      ),
    );
  }
}
