import 'dart:async';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/lyrics/lrc_parser.dart';
import 'package:eval_audio/core/lyrics/lyrics_service.dart';
import 'package:eval_audio/features/lyrics/fullscreen_lyrics_screen.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/settings/settings_models.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Zero-API-Key Multi-Provider Synced Lyrics Bento Card:
/// - Pixel-accurate auto-scroll via `Scrollable.ensureVisible` (never drifts
///   even with multi-line wrapped Vietnamese/CJK lyrics).
/// - User-scroll lock: mouse-wheel or touch scrolling immediately pauses
///   auto-scroll and shows a floating `SYNC` pill so reading ahead never fights
///   the user.
/// - Instrumental Guard, Manual Search (LRCLIB + NetEase), and `±0.5s` Offset.
class LyricsCard extends ConsumerStatefulWidget {
  const LyricsCard({
    super.key,
    this.maxHeight = 420,
    this.expandHeight = false,
    this.onOpenLibrary,
  });

  final double maxHeight;
  final bool expandHeight;
  final VoidCallback? onOpenLibrary;

  @override
  ConsumerState<LyricsCard> createState() => _LyricsCardState();
}

class _LyricsCardState extends ConsumerState<LyricsCard> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();

  String? _loadedTrackSignature;
  bool _isLoading = false;
  bool _isAiBusy = false;
  bool _showManualSearch = false;
  bool _isSearchingManual = false;
  bool _showTimingBar = false;
  bool _showTranslation = true;
  bool _isUserScrolling = false;
  bool _isPinSyncMode = false;
  String? _statusMessage;

  ParsedLyrics? _lyrics;
  List<GlobalKey> _lineKeys = const [];
  List<LyricsSearchCandidate> _manualResults = const [];
  int _lastActiveIndex = -1;
  Timer? _resumeAutoScrollTimer;

  @override
  void dispose() {
    _resumeAutoScrollTimer?.cancel();
    _scrollController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _setLyricsState(ParsedLyrics? nextLyrics) {
    _lyrics = nextLyrics;
    _lineKeys = nextLyrics == null
        ? const []
        : List<GlobalKey>.generate(nextLyrics.lines.length, (_) => GlobalKey());
    _lastActiveIndex = -1;
    _isUserScrolling = false;
    _resumeAutoScrollTimer?.cancel();
  }

  void _onUserInteractedWithScroll() {
    if (!mounted) return;
    if (!_isUserScrolling) {
      setState(() => _isUserScrolling = true);
    }
    // Keep auto-scroll paused while user reads; gently unlock after 8 seconds
    // of inactivity (or immediately when user clicks the floating SYNC button).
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

    // Scroll strictly inside THIS lyrics ScrollController — NEVER use
    // Scrollable.ensureVisible, which hijacks outer scroll views (like Signal
    // Telemetry below on mobile or outer panels).
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) return;
    final revealed = viewport.getOffsetToReveal(renderObject, 0.36);
    final maxExtent = _scrollController.position.maxScrollExtent;
    final targetOffset = revealed.offset.clamp(0.0, maxExtent);

    if ((targetOffset - _scrollController.offset).abs() < 1.5) return;

    unawaited(
      _scrollController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  String _signatureFor(AudioTrack track) =>
      '${track.id}|${track.title.trim()}|${track.artist.trim()}';

  Future<void> _loadLyrics(AudioTrack track, {bool forceRefresh = false}) async {
    final signature = _signatureFor(track);
    final isPlaceholder = LyricsService.isPlaceholderTitle(track.title);
    setState(() {
      _loadedTrackSignature = signature;
      _isLoading = true;
      _statusMessage = null;
      _showManualSearch = false;
      _manualResults = const [];
      _searchCtrl.text = isPlaceholder
          ? ''
          : (track.artist.toLowerCase() == 'unknown artist'
              ? track.title
              : '${track.artist} ${track.title}');
      if (forceRefresh) _setLyricsState(null);
    });

    final service = ref.read(lyricsServiceProvider);
    final result = await service.getLyricsForTrack(
      track,
      forceRefresh: forceRefresh,
    );
    if (!mounted || _loadedTrackSignature != signature) return;

    setState(() {
      _setLyricsState(result);
      _isLoading = false;
    });
  }

  Future<void> _runManualSearch() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty) return;

    setState(() {
      _isSearchingManual = true;
      _statusMessage = null;
    });

    final service = ref.read(lyricsServiceProvider);
    final results = await service.searchCandidates(q);
    if (!mounted) return;

    setState(() {
      _manualResults = results;
      _isSearchingManual = false;
      if (results.isEmpty) {
        _statusMessage =
            'No matches on LRCLIB or NetEase. Try shorter title keywords.';
      }
    });
  }

  Future<void> _applyManualCandidate(
    AudioTrack track,
    LyricsSearchCandidate candidate,
  ) async {
    setState(() => _isLoading = true);
    final service = ref.read(lyricsServiceProvider);
    final applied = await service.applyCandidate(track.id, candidate);
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      if (applied != null) {
        _setLyricsState(applied);
        _showManualSearch = false;
        _manualResults = const [];
        _statusMessage = null;
      } else {
        _statusMessage = 'Selected item has no readable lyrics — try another.';
      }
    });
  }

  Future<void> _toggleInstrumental(AudioTrack track) async {
    final nextInst = !(_lyrics?.isInstrumental ?? false);
    setState(() {
      _isLoading = true;
      _statusMessage = null;
    });
    final service = ref.read(lyricsServiceProvider);
    final updated = await service.setManualInstrumental(
      track,
      isInstrumental: nextInst,
    );
    if (!mounted) return;
    setState(() {
      _setLyricsState(updated);
      _isLoading = false;
    });
  }

  Future<void> _nudgeOffset(AudioTrack track, int deltaMs) async {
    final current = _lyrics;
    if (current == null || !current.isSynced) return;
    final service = ref.read(lyricsServiceProvider);
    final updated = await service.updateOffsetMs(
      track.id,
      current,
      current.offsetMs + deltaMs,
    );
    if (!mounted) return;
    setState(() {
      _lyrics = updated;
      _statusMessage = null;
    });
  }

  Future<void> _resetOffset(AudioTrack track) async {
    final current = _lyrics;
    if (current == null || !current.isSynced || current.offsetMs == 0) return;
    final service = ref.read(lyricsServiceProvider);
    final updated = await service.updateOffsetMs(track.id, current, 0);
    if (!mounted) return;
    setState(() {
      _lyrics = updated;
      _statusMessage = 'Timing offset reset to 0.0s.';
    });
  }

  Future<void> _autoAlignFfmpeg(AudioTrack track) async {
    final current = _lyrics;
    if (current == null || !current.isSynced || _isAiBusy) return;
    setState(() {
      _isAiBusy = true;
      _statusMessage = 'Scanning intro silence with FFmpeg...';
    });

    final service = ref.read(lyricsServiceProvider);
    final res = await service.autoAlignWithFfmpeg(
      track: track,
      current: current,
    );
    if (!mounted || _loadedTrackSignature != _signatureFor(track)) return;

    setState(() {
      _isAiBusy = false;
      _lyrics = res.lyrics;
      if (res.detectedOffsetMs != 0) {
        final sec = (res.detectedOffsetMs / 1000.0).toStringAsFixed(1);
        _statusMessage = 'Auto-synced intro offset (${sec}s saved)!';
      } else {
        _statusMessage =
            'No silent intro detected (audio starts immediately — use SYNC HERE if MV has talking intro).';
      }
    });
  }

  Future<void> _alignLineToNow(
    AudioTrack track,
    LyricLine line,
    Duration currentPosition,
  ) async {
    final current = _lyrics;
    if (current == null || !current.isSynced) return;
    final service = ref.read(lyricsServiceProvider);
    final updated = await service.alignLineToPosition(
      trackId: track.id,
      current: current,
      line: line,
      position: currentPosition,
    );
    if (!mounted) return;
    final sec = (updated.offsetMs / 1000.0).toStringAsFixed(1);
    setState(() {
      _lyrics = updated;
      _isPinSyncMode = false;
      _statusMessage =
          'Synced lyrics to this moment (${updated.offsetMs >= 0 ? '+' : ''}${sec}s saved)!';
    });
  }

  Future<bool> _ensureApiKeyConfigured() async {
    final service = ref.read(lyricsServiceProvider);
    final existing = await service.getSavedGeminiApiKey();
    if (existing != null && existing.trim().isNotEmpty) return true;
    if (!mounted) return false;
    return _showAiKeyDialog();
  }

  Future<bool> _showAiKeyDialog() async {
    final service = ref.read(lyricsServiceProvider);
    final existing = await service.getSavedGeminiApiKey() ?? '';
    if (!mounted) return false;

    final keyCtrl = TextEditingController(text: existing);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EvalColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: EvalColors.borderActive),
        ),
        title: Text(
          'OPTIONAL: GEMINI AI KEY',
          style: EvalTheme.monoStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Not required for normal lyrics (LRCLIB + NetEase + Lyrics.ovh work with zero keys).\nOnly needed if you want AI Audio-to-Lyrics or Vietnamese translation.',
              style: TextStyle(fontSize: 12.5, color: EvalColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: keyCtrl,
              obscureText: true,
              style: const TextStyle(fontSize: 13, color: EvalColors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: EvalColors.background,
                hintText: 'AIzaSy...',
                hintStyle: const TextStyle(color: EvalColors.textMuted),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: EvalColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: EvalColors.accent),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: EvalColors.accent,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              await service.saveGeminiApiKey(keyCtrl.text.trim());
              if (ctx.mounted) {
                Navigator.of(ctx).pop(keyCtrl.text.trim().isNotEmpty);
              }
            },
            child: const Text('Save Key'),
          ),
        ],
      ),
    );
    keyCtrl.dispose();
    return saved ?? false;
  }

  Future<void> _generateAiLyrics(AudioTrack track) async {
    final hasKey = await _ensureApiKeyConfigured();
    if (!hasKey || !mounted) return;

    setState(() {
      _isAiBusy = true;
      _statusMessage = 'AI listening to audio & generating synced .lrc...';
      _showManualSearch = false;
    });

    final service = ref.read(lyricsServiceProvider);
    final res = await service.generateWithAi(track);
    if (!mounted || _loadedTrackSignature != _signatureFor(track)) return;

    setState(() {
      _isAiBusy = false;
      if (res.error != null) {
        _statusMessage = res.error;
      } else {
        _setLyricsState(res.lyrics);
        _statusMessage = res.lyrics?.isInstrumental == true
            ? 'AI detected this track is purely Instrumental.'
            : null;
      }
    });
  }

  Future<void> _translateLyrics(AudioTrack track) async {
    final current = _lyrics;
    if (current == null || current.isEmpty || current.isInstrumental) return;

    if (current.hasTranslation) {
      setState(() => _showTranslation = !_showTranslation);
      return;
    }

    final hasKey = await _ensureApiKeyConfigured();
    if (!hasKey || !mounted) return;

    setState(() {
      _isAiBusy = true;
      _statusMessage = 'AI translating lyrics into Vietnamese...';
    });

    final service = ref.read(lyricsServiceProvider);
    final res = await service.translateWithAi(track.id, current);
    if (!mounted || _loadedTrackSignature != _signatureFor(track)) return;

    setState(() {
      _isAiBusy = false;
      if (res.error != null) {
        _statusMessage = res.error;
      } else {
        _setLyricsState(res.lyrics);
        _showTranslation = true;
        _statusMessage = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = state.currentTrack;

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

    if (activeIndex >= 0 && !_showManualSearch && !_isUserScrolling) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToLine(activeIndex);
      });
    } else if (activeIndex >= 0) {
      _lastActiveIndex = activeIndex;
    }

    final hasPlayableLyrics =
        lyrics != null && !lyrics.isEmpty && !isInstrumental;
    final isSynced = lyrics?.isSynced ?? false;
    final offsetMs = lyrics?.offsetMs ?? 0;

    final bodyContent = track == null
        ? const _EmptyLyricsState(
            icon: Icons.lyrics_outlined,
            title: 'NO TRACK PLAYING',
            subtitle:
                'Zero-key synced lyrics (LRCLIB + NetEase + Local .lrc). Instrumental tracks are hidden automatically.',
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Collapsible 1-line Timing Sync drawer (only shown when user opens ⏱ or SYNC HERE)
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: (_showTimingBar || _isPinSyncMode) &&
                        hasPlayableLyrics &&
                        isSynced
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _TimingSyncBar(
                          offsetMs: offsetMs,
                          isPinSyncMode: _isPinSyncMode,
                          isLocalTrack: !track.isRemoteStream,
                          isBusy: _isLoading || _isAiBusy,
                          onTogglePinSync: () => setState(() {
                            _isPinSyncMode = !_isPinSyncMode;
                            _statusMessage = _isPinSyncMode
                                ? 'Tap the line being sung right now to lock MV timing.'
                                : null;
                          }),
                          onNudgeOffset: (delta) => _nudgeOffset(track, delta),
                          onResetOffset: () => _resetOffset(track),
                          onAutoFfmpeg: () => _autoAlignFfmpeg(track),
                          onClose: () => setState(() {
                            _showTimingBar = false;
                            _isPinSyncMode = false;
                            _statusMessage = null;
                          }),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if (_statusMessage != null) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: EvalColors.hiResGold.withAlpha(20),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: EvalColors.hiResGold.withAlpha(85),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 13,
                        color: EvalColors.hiResGold,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          _statusMessage!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: EvalColors.textPrimary,
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () => setState(() => _statusMessage = null),
                        child: const Icon(
                          Icons.close_rounded,
                          size: 13,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              Expanded(
                child: _showManualSearch
                    ? _ManualSearchPanel(
                        controller: _searchCtrl,
                        isSearching: _isSearchingManual,
                        results: _manualResults,
                        onSearch: _runManualSearch,
                        onSelect: (c) => _applyManualCandidate(track, c),
                      )
                    : (_isLoading || _isAiBusy)
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: EvalColors.accent,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _isAiBusy
                                      ? 'Processing audio...'
                                      : 'Searching LRCLIB & NetEase...',
                                  style: const TextStyle(
                                    color: EvalColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : isInstrumental
                            ? _InstrumentalView(
                                trackTitle: track.title,
                                onOverrideSearch: () => setState(
                                  () => _showManualSearch = true,
                                ),
                              )
                            : (lyrics == null || lyrics.isEmpty)
                                ? _EmptyLyricsState(
                                    icon: Icons.lyrics_outlined,
                                    title: LyricsService.isPlaceholderTitle(
                                      track.title,
                                    )
                                        ? 'SPLIT TRACK NEEDS TITLE'
                                        : 'NO LYRICS FOUND',
                                    subtitle: LyricsService.isPlaceholderTitle(
                                      track.title,
                                    )
                                        ? 'Tap TAG on Now Playing to name this song, or tap 🔍 above to search lyrics manually.'
                                        : 'Tap 🔍 above to search LRCLIB & NetEase manually, or open ⋮ to mark as Instrumental.',
                                  )
                                : Stack(
                                    children: [
                                      _SyncedLyricsScrollBody(
                                        scrollController: _scrollController,
                                        lyrics: lyrics,
                                        lineKeys: _lineKeys,
                                        activeIndex: activeIndex,
                                        showTranslation: _showTranslation,
                                        fontScale: state.lyricsFontScale,
                                        alignment: state.lyricsAlignment,
                                        isPinSyncMode: _isPinSyncMode,
                                        isUserScrolling: _isUserScrolling,
                                        onUserScroll:
                                            _onUserInteractedWithScroll,
                                        onSnapToCurrent: _snapBackToActiveLine,
                                        onAlignLineToNow: (line) =>
                                            _alignLineToNow(
                                          track,
                                          line,
                                          ref
                                              .read(playerControllerProvider)
                                              .position,
                                        ),
                                        onTapLine: (line) {
                                          if (_isPinSyncMode) {
                                            unawaited(
                                              _alignLineToNow(
                                                track,
                                                line,
                                                ref
                                                    .read(
                                                      playerControllerProvider,
                                                    )
                                                    .position,
                                              ),
                                            );
                                            return;
                                          }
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
                                        },
                                      ),
                                      // Quiet, unobtrusive source caption in bottom-left
                                      Positioned(
                                        left: 4,
                                        bottom: 2,
                                        child: IgnorePointer(
                                          child: Text(
                                            lyrics.sourceLabel,
                                            style: EvalTheme.monoStyle(
                                              fontSize: 8.5,
                                              color: EvalColors.textMuted
                                                  .withAlpha(155),
                                              letterSpacing: 1.1,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
              ),
            ],
          );

    final offsetLabel = offsetMs != 0
        ? '${offsetMs >= 0 ? '+' : ''}${(offsetMs / 1000.0).toStringAsFixed(1)}s'
        : null;

    return BentoCard(
      label: isInstrumental ? 'Pure Audio • Instrumental' : 'Synced Lyrics',
      isActive:
          lyrics != null && lyrics.isSynced && !isInstrumental && state.isPlaying,
      expandChild: widget.expandHeight,
      trailing: track == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _HeaderIconBtn(
                  tooltip: _showManualSearch
                      ? 'Close Lyrics Search'
                      : 'Search Lyrics (LRCLIB + NetEase)',
                  icon: _showManualSearch
                      ? Icons.close_rounded
                      : Icons.search_rounded,
                  active: _showManualSearch,
                  onTap: (_isLoading || _isAiBusy)
                      ? null
                      : () => setState(
                            () => _showManualSearch = !_showManualSearch,
                          ),
                ),
                if (hasPlayableLyrics && isSynced) ...[
                  const SizedBox(width: 5),
                  _HeaderIconBtn(
                    tooltip: 'Timing & MV Sync',
                    icon: Icons.tune_rounded,
                    label: offsetLabel,
                    active: _showTimingBar || _isPinSyncMode || offsetMs != 0,
                    gold: true,
                    onTap: () => setState(() {
                      _showTimingBar = !_showTimingBar;
                      if (!_showTimingBar) _isPinSyncMode = false;
                    }),
                  ),
                ],
                const SizedBox(width: 5),
                _HeaderIconBtn(
                  tooltip: 'Fullscreen Immersive Lyrics',
                  icon: Icons.open_in_full_rounded,
                  onTap: () => FullscreenLyricsScreen.open(context),
                ),
                const SizedBox(width: 4),
                PopupMenuButton<String>(
                  tooltip: 'Lyrics Options',
                  color: const Color(0xFF16161A),
                  elevation: 10,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: EvalColors.borderActive),
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 230),
                  icon: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: EvalColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: EvalColors.border),
                    ),
                    child: const Icon(
                      Icons.more_horiz_rounded,
                      size: 14,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                  onSelected: (value) {
                    switch (value) {
                      case 'align':
                        unawaited(controller.cycleLyricsAlignment());
                      case 'refresh':
                        unawaited(_loadLyrics(track, forceRefresh: true));
                      case 'instrumental':
                        unawaited(_toggleInstrumental(track));
                      case 'pin_sync':
                        setState(() {
                          _showTimingBar = true;
                          _isPinSyncMode = true;
                          _statusMessage =
                              'Tap the line being sung right now to lock MV timing.';
                        });
                      case 'auto_ffmpeg':
                        unawaited(_autoAlignFfmpeg(track));
                      case 'ai_lyrics':
                        unawaited(_generateAiLyrics(track));
                      case 'translate':
                        unawaited(_translateLyrics(track));
                      case 'api_key':
                        unawaited(_showAiKeyDialog());
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem<String>(
                      enabled: false,
                      height: 26,
                      child: _MenuSectionLabel('LYRICS'),
                    ),
                    PopupMenuItem<String>(
                      value: 'align',
                      height: 38,
                      child: _StyledMenuRow(
                        icon: Icons.format_align_center_rounded,
                        title: 'Text Alignment',
                        trailing: state.lyricsAlignment.shortLabel,
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'refresh',
                      height: 38,
                      child: _StyledMenuRow(
                        icon: Icons.refresh_rounded,
                        title: 'Re-fetch Lyrics',
                        trailing: 'FREE',
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'instrumental',
                      height: 38,
                      child: _StyledMenuRow(
                        icon: Icons.piano_rounded,
                        title: isInstrumental
                            ? 'Switch Back to Vocals'
                            : 'Mark as Instrumental',
                        iconColor: isInstrumental
                            ? EvalColors.hiResGold
                            : EvalColors.textSecondary,
                      ),
                    ),
                    if (hasPlayableLyrics && isSynced) ...[
                      const PopupMenuDivider(height: 10),
                      const PopupMenuItem<String>(
                        enabled: false,
                        height: 26,
                        child: _MenuSectionLabel('MV TIMING SYNC'),
                      ),
                      const PopupMenuItem<String>(
                        value: 'pin_sync',
                        height: 38,
                        child: _StyledMenuRow(
                          icon: Icons.gps_fixed_rounded,
                          iconColor: EvalColors.hiResGold,
                          title: 'Sync to Current Moment',
                          trailing: '1-TAP',
                        ),
                      ),
                      if (!track.isRemoteStream)
                        const PopupMenuItem<String>(
                          value: 'auto_ffmpeg',
                          height: 38,
                          child: _StyledMenuRow(
                            icon: Icons.auto_fix_high_rounded,
                            iconColor: EvalColors.accent,
                            title: 'Auto-Detect Intro Silence',
                            trailing: 'FFMPEG',
                          ),
                        ),
                    ],
                    const PopupMenuDivider(height: 10),
                    const PopupMenuItem<String>(
                      enabled: false,
                      height: 26,
                      child: _MenuSectionLabel('AI TOOLS • OPTIONAL'),
                    ),
                    if (hasPlayableLyrics)
                      PopupMenuItem<String>(
                        value: 'translate',
                        height: 38,
                        child: _StyledMenuRow(
                          icon: Icons.translate_rounded,
                          iconColor: const Color(0xFF64B5F6),
                          title: lyrics.hasTranslation
                              ? (_showTranslation
                                  ? 'Hide Vietnamese'
                                  : 'Show Vietnamese')
                              : 'Translate to Vietnamese',
                        ),
                      ),
                    const PopupMenuItem<String>(
                      value: 'ai_lyrics',
                      height: 38,
                      child: _StyledMenuRow(
                        icon: Icons.auto_awesome_rounded,
                        iconColor: EvalColors.hiResGold,
                        title: 'Transcribe Audio to LRC',
                      ),
                    ),
                    const PopupMenuItem<String>(
                      value: 'api_key',
                      height: 38,
                      child: _StyledMenuRow(
                        icon: Icons.key_rounded,
                        iconColor: EvalColors.textMuted,
                        title: 'Gemini API Key',
                        trailing: 'FREE TIER',
                      ),
                    ),
                  ],
                ),
              ],
            ),
      child: widget.expandHeight
          ? bodyContent
          : SizedBox(height: widget.maxHeight, child: bodyContent),
    );
  }
}

class _SyncedLyricsScrollBody extends StatelessWidget {
  const _SyncedLyricsScrollBody({
    required this.scrollController,
    required this.lyrics,
    required this.lineKeys,
    required this.activeIndex,
    required this.showTranslation,
    required this.fontScale,
    required this.alignment,
    required this.isPinSyncMode,
    required this.isUserScrolling,
    required this.onUserScroll,
    required this.onSnapToCurrent,
    required this.onAlignLineToNow,
    required this.onTapLine,
  });

  final ScrollController scrollController;
  final ParsedLyrics lyrics;
  final List<GlobalKey> lineKeys;
  final int activeIndex;
  final bool showTranslation;
  final double fontScale;
  final EvalLyricsAlignment alignment;
  final bool isPinSyncMode;
  final bool isUserScrolling;
  final VoidCallback onUserScroll;
  final VoidCallback onSnapToCurrent;
  final ValueChanged<LyricLine> onAlignLineToNow;
  final ValueChanged<LyricLine> onTapLine;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isCentered = alignment == EvalLyricsAlignment.center ||
            (alignment == EvalLyricsAlignment.auto && width < 460);
        final sideMargin = (width * 0.05).clamp(8.0, 28.0);
        final textAlign = isCentered ? TextAlign.center : TextAlign.left;
        final crossAlign =
            isCentered ? CrossAxisAlignment.center : CrossAxisAlignment.start;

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
                stops: [0.0, 0.07, 0.91, 1.0],
              ).createShader(bounds),
              blendMode: BlendMode.dstIn,
              child: Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    onUserScroll();
                  }
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (notification is ScrollStartNotification &&
                        notification.dragDetails != null) {
                      onUserScroll();
                    } else if (notification is UserScrollNotification &&
                        notification.direction != ScrollDirection.idle) {
                      onUserScroll();
                    }
                    return false;
                  },
                  child: SingleChildScrollView(
                    controller: scrollController,
                    padding: EdgeInsets.symmetric(
                      vertical: 40,
                      horizontal: sideMargin,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 580),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: List.generate(lyrics.lines.length, (index) {
                            final line = lyrics.lines[index];
                            final isCurrent = index == activeIndex;
                            final isPast = lyrics.isSynced &&
                                activeIndex >= 0 &&
                                index < activeIndex;
                            final translated = showTranslation
                                ? lyrics.translationForIndex(index)
                                : null;

                            final primaryTextColor = isCurrent
                                ? Colors.white
                                : (isPast
                                    ? EvalColors.textMuted
                                    : EvalColors.textSecondary);

                            return Container(
                              key: index < lineKeys.length
                                  ? lineKeys[index]
                                  : null,
                              margin: const EdgeInsets.symmetric(vertical: 2),
                              child: InkWell(
                                onTap: lyrics.isSynced
                                    ? () => onTapLine(line)
                                    : null,
                                onLongPress: lyrics.isSynced
                                    ? () => onAlignLineToNow(line)
                                    : null,
                                onSecondaryTap: lyrics.isSynced
                                    ? () => onAlignLineToNow(line)
                                    : null,
                                borderRadius: BorderRadius.circular(12),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                  padding: EdgeInsets.symmetric(
                                    horizontal: isCentered ? 14 : 12,
                                    vertical: isCurrent ? 11 : 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isCurrent
                                        ? EvalColors.accentSoft
                                        : (isPinSyncMode
                                            ? EvalColors.hiResGold.withAlpha(16)
                                            : Colors.transparent),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isCurrent
                                          ? EvalColors.accent.withAlpha(90)
                                          : (isPinSyncMode
                                              ? EvalColors.hiResGold
                                                  .withAlpha(65)
                                              : Colors.transparent),
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (!isCentered) ...[
                                        AnimatedContainer(
                                          duration:
                                              const Duration(milliseconds: 200),
                                          width: 3,
                                          height: isCurrent ? 22 : 0,
                                          margin:
                                              const EdgeInsets.only(top: 2),
                                          decoration: BoxDecoration(
                                            color: EvalColors.accent,
                                            borderRadius:
                                                BorderRadius.circular(99),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                      ],
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: crossAlign,
                                          children: [
                                            AnimatedDefaultTextStyle(
                                              duration: const Duration(
                                                milliseconds: 200,
                                              ),
                                              style: EvalTheme.lyricsStyle(
                                                fontSize:
                                                    (isCurrent ? 16.5 : 14) *
                                                        fontScale,
                                                fontWeight: isCurrent
                                                    ? FontWeight.w700
                                                    : FontWeight.w400,
                                                color: primaryTextColor,
                                                height: 1.44,
                                                letterSpacing:
                                                    isCurrent ? 0.15 : 0.0,
                                              ),
                                              child: Text(
                                                line.text,
                                                textAlign: textAlign,
                                              ),
                                            ),
                                            if (translated != null &&
                                                translated.isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Text(
                                                translated,
                                                textAlign: textAlign,
                                                style: EvalTheme.lyricsStyle(
                                                  fontSize:
                                                      (isCurrent ? 12.5 : 11.5) *
                                                          fontScale,
                                                  fontWeight: FontWeight.w400,
                                                  color: isCurrent
                                                      ? EvalColors.hiResGold
                                                      : EvalColors.textMuted,
                                                  height: 1.35,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (isUserScrolling && lyrics.isSynced && activeIndex >= 0)
              Positioned(
                right: 10,
                bottom: 10,
                child: Material(
                  color: EvalColors.surfaceElevated,
                  elevation: 4,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                    side: BorderSide(color: EvalColors.accent.withAlpha(180)),
                  ),
                  child: InkWell(
                    onTap: onSnapToCurrent,
                    borderRadius: BorderRadius.circular(999),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.my_location_rounded,
                            size: 13,
                            color: EvalColors.accent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'SYNC LINE',
                            style: EvalTheme.monoStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: EvalColors.textPrimary,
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
      },
    );
  }
}

class _HeaderIconBtn extends StatelessWidget {
  const _HeaderIconBtn({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.label,
    this.active = false,
    this.gold = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;
  final String? label;
  final bool active;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final activeColor = gold ? EvalColors.hiResGold : EvalColors.accent;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(
            horizontal: label != null ? 7 : 6,
            vertical: 5,
          ),
          decoration: BoxDecoration(
            color: active
                ? activeColor.withAlpha(32)
                : EvalColors.surfaceElevated,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? activeColor.withAlpha(155) : EvalColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 13.5,
                color: active ? activeColor : EvalColors.textSecondary,
              ),
              if (label != null) ...[
                const SizedBox(width: 4),
                Text(
                  label!,
                  style: EvalTheme.monoStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    color: activeColor,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuSectionLabel extends StatelessWidget {
  const _MenuSectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: EvalTheme.monoStyle(
        fontSize: 9,
        fontWeight: FontWeight.w700,
        color: EvalColors.textMuted,
        letterSpacing: 1.4,
      ),
    );
  }
}

class _StyledMenuRow extends StatelessWidget {
  const _StyledMenuRow({
    required this.icon,
    required this.title,
    this.iconColor,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final Color? iconColor;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          icon,
          size: 15,
          color: iconColor ?? EvalColors.textSecondary,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: EvalColors.textPrimary,
            ),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(14),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              trailing!,
              style: EvalTheme.monoStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
                color: EvalColors.textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _TimingSyncBar extends StatelessWidget {
  const _TimingSyncBar({
    required this.offsetMs,
    required this.isPinSyncMode,
    required this.isLocalTrack,
    required this.isBusy,
    required this.onTogglePinSync,
    required this.onNudgeOffset,
    required this.onResetOffset,
    required this.onAutoFfmpeg,
    required this.onClose,
  });

  final int offsetMs;
  final bool isPinSyncMode;
  final bool isLocalTrack;
  final bool isBusy;
  final VoidCallback onTogglePinSync;
  final ValueChanged<int> onNudgeOffset;
  final VoidCallback onResetOffset;
  final VoidCallback onAutoFfmpeg;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final offsetSec = (offsetMs / 1000.0).toStringAsFixed(1);
    final offsetText = offsetMs >= 0 ? '+${offsetSec}s' : '${offsetSec}s';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(90),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isPinSyncMode
              ? EvalColors.hiResGold.withAlpha(155)
              : Colors.white.withAlpha(24),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _PillToggle(
                  icon: Icons.gps_fixed_rounded,
                  label: isPinSyncMode ? 'TAP LINE...' : 'SYNC HERE',
                  active: isPinSyncMode,
                  gold: true,
                  onTap: onTogglePinSync,
                ),
                _PillToggle(
                  label: '-0.5s',
                  active: false,
                  onTap: () => onNudgeOffset(-500),
                ),
                Tooltip(
                  message: 'Tap to reset offset to 0.0s',
                  child: InkWell(
                    onTap: offsetMs != 0 ? onResetOffset : null,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Text(
                        offsetText,
                        style: EvalTheme.monoStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: offsetMs == 0
                              ? EvalColors.textSecondary
                              : EvalColors.hiResGold,
                        ),
                      ),
                    ),
                  ),
                ),
                _PillToggle(
                  label: '+0.5s',
                  active: false,
                  onTap: () => onNudgeOffset(500),
                ),
                if (isLocalTrack)
                  _PillToggle(
                    icon: Icons.auto_fix_high_rounded,
                    label: 'AUTO',
                    active: false,
                    onTap: isBusy ? null : onAutoFfmpeg,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: onClose,
            borderRadius: BorderRadius.circular(6),
            child: const Padding(
              padding: EdgeInsets.all(3),
              child: Icon(
                Icons.close_rounded,
                size: 14,
                color: EvalColors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ManualSearchPanel extends StatelessWidget {
  const _ManualSearchPanel({
    required this.controller,
    required this.isSearching,
    required this.results,
    required this.onSearch,
    required this.onSelect,
  });

  final TextEditingController controller;
  final bool isSearching;
  final List<LyricsSearchCandidate> results;
  final VoidCallback onSearch;
  final ValueChanged<LyricsSearchCandidate> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                onSubmitted: (_) => onSearch(),
                style: const TextStyle(
                  fontSize: 13,
                  color: EvalColors.textPrimary,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: EvalColors.background,
                  hintText: 'Search LRCLIB & NetEase (e.g. 愛人錯過, Đen)...',
                  hintStyle: const TextStyle(
                    fontSize: 12,
                    color: EvalColors.textMuted,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: const BorderSide(color: EvalColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: const BorderSide(color: EvalColors.accent),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: isSearching ? null : onSearch,
              style: FilledButton.styleFrom(
                backgroundColor: EvalColors.accent,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
              ),
              child: Text(
                'FIND',
                style: EvalTheme.monoStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: isSearching
              ? const Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: EvalColors.accent,
                  ),
                )
              : results.isEmpty
                  ? const Center(
                      child: Text(
                        'Searches LRCLIB + NetEase simultaneously (0 API key).\nPick the entry matching your track duration.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: EvalColors.textSecondary,
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: results.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: EvalColors.border),
                      itemBuilder: (context, index) {
                        final item = results[index];
                        final badge = '${item.providerTag} • '
                            '${item.hasSynced ? 'SYNC' : (item.hasPlain ? 'PLAIN' : 'INST')}';
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          title: Text(
                            item.trackName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${item.artistName} • ${item.formattedDuration}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: EvalColors.textSecondary,
                            ),
                          ),
                          trailing: Text(
                            badge,
                            style: EvalTheme.monoStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: item.hasSynced
                                  ? EvalColors.accent
                                  : EvalColors.textSecondary,
                            ),
                          ),
                          onTap: () => onSelect(item),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

class _InstrumentalView extends StatelessWidget {
  const _InstrumentalView({
    required this.trackTitle,
    required this.onOverrideSearch,
  });

  final String trackTitle;
  final VoidCallback onOverrideSearch;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: EvalColors.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: EvalColors.border),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.piano_rounded,
              size: 36,
              color: EvalColors.hiResGold,
            ),
            const SizedBox(height: 10),
            Text(
              'INSTRUMENTAL • PURE AUDIO FOCUS',
              textAlign: TextAlign.center,
              style: EvalTheme.monoStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: EvalColors.hiResGold,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Lyrics hidden automatically for "$trackTitle".',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                color: EvalColors.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            _PillToggle(
              icon: Icons.search_rounded,
              label: 'SEARCH ANYWAY',
              active: false,
              onTap: onOverrideSearch,
            ),
          ],
        ),
      ),
    );
  }
}

class _PillToggle extends StatelessWidget {
  const _PillToggle({
    this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.gold = false,
  });

  final IconData? icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final color = gold ? EvalColors.hiResGold : EvalColors.accent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: active ? color.withAlpha(28) : EvalColors.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: active ? color.withAlpha(140) : EvalColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 12,
                color: active ? color : EvalColors.textSecondary,
              ),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: EvalTheme.monoStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: active ? color : EvalColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyLyricsState extends StatelessWidget {
  const _EmptyLyricsState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: EvalColors.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: EvalColors.border),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 34, color: EvalColors.textMuted),
            const SizedBox(height: 10),
            Text(
              title,
              style: EvalTheme.monoStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                color: EvalColors.textSecondary,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
