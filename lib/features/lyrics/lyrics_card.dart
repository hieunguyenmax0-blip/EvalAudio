import 'dart:async';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/lyrics/lrc_parser.dart';
import 'package:eval_audio/core/lyrics/lyrics_service.dart';
import 'package:eval_audio/features/lyrics/fullscreen_lyrics_screen.dart';
import 'package:eval_audio/features/player/player_controller.dart';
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

  String? _loadedTrackId;
  bool _isLoading = false;
  bool _isAiBusy = false;
  bool _showManualSearch = false;
  bool _isSearchingManual = false;
  bool _showTranslation = true;
  bool _isUserScrolling = false;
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

  Future<void> _loadLyrics(AudioTrack track, {bool forceRefresh = false}) async {
    setState(() {
      _loadedTrackId = track.id;
      _isLoading = true;
      _statusMessage = null;
      _showManualSearch = false;
      _manualResults = const [];
      _searchCtrl.text = track.artist.toLowerCase() == 'unknown artist'
          ? track.title
          : '${track.artist} ${track.title}';
      if (forceRefresh) _setLyricsState(null);
    });

    final service = ref.read(lyricsServiceProvider);
    final result = await service.getLyricsForTrack(
      track,
      forceRefresh: forceRefresh,
    );
    if (!mounted || _loadedTrackId != track.id) return;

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
    setState(() => _lyrics = updated);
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
    if (!mounted || _loadedTrackId != track.id) return;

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
    if (!mounted || _loadedTrackId != track.id) return;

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

    if (track != null && track.id != _loadedTrackId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && track.id != _loadedTrackId) {
          unawaited(_loadLyrics(track));
        }
      });
    } else if (track == null && _loadedTrackId != null) {
      _loadedTrackId = null;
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
              // Quick track switcher right inside Lyrics so changing songs
              // or hopping back to Library takes 1 natural click.
              _LyricsTrackBar(
                track: track,
                trackPositionLabel: state.queue.isNotEmpty
                    ? '${state.currentIndex + 1}/${state.queue.length}'
                    : null,
                onPrevious: state.queue.length > 1 ? controller.previous : null,
                onNext: state.queue.length > 1 ? controller.next : null,
                onOpenLibrary: widget.onOpenLibrary,
              ),
              const SizedBox(height: 8),
              _LyricsToolbar(
                isInstrumental: isInstrumental,
                isManualSearchOpen: _showManualSearch,
                isBusy: _isLoading || _isAiBusy,
                hasLyrics:
                    lyrics != null && !lyrics.isEmpty && !isInstrumental,
                isSynced: lyrics?.isSynced ?? false,
                offsetMs: lyrics?.offsetMs ?? 0,
                onToggleSearch: () =>
                    setState(() => _showManualSearch = !_showManualSearch),
                onRefresh: () => _loadLyrics(track, forceRefresh: true),
                onToggleInstrumental: () => _toggleInstrumental(track),
                onNudgeOffset: (delta) => _nudgeOffset(track, delta),
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _statusMessage!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: EvalColors.hiResGold,
                  ),
                ),
              ],
              const SizedBox(height: 10),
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
                                      ? 'AI processing audio...'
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
                                ? const _EmptyLyricsState(
                                    icon: Icons.lyrics_outlined,
                                    title: 'NO LYRICS FOUND',
                                    subtitle:
                                        'Tap SEARCH to pick from LRCLIB & NetEase manually, or tap INST if this track has no vocals.',
                                  )
                                : _SyncedLyricsScrollBody(
                                    scrollController: _scrollController,
                                    lyrics: lyrics,
                                    lineKeys: _lineKeys,
                                    activeIndex: activeIndex,
                                    showTranslation: _showTranslation,
                                    fontScale: state.lyricsFontScale,
                                    isUserScrolling: _isUserScrolling,
                                    onUserScroll: _onUserInteractedWithScroll,
                                    onSnapToCurrent: _snapBackToActiveLine,
                                    onTapLine: (line) {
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
              ),
            ],
          );

    return BentoCard(
      label: isInstrumental ? 'Pure Audio • Instrumental' : 'Synced Lyrics',
      isActive:
          lyrics != null && lyrics.isSynced && !isInstrumental && state.isPlaying,
      expandChild: widget.expandHeight,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (lyrics != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: EvalColors.surfaceElevated,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: isInstrumental
                      ? EvalColors.hiResGold.withAlpha(130)
                      : (lyrics.isSynced
                          ? EvalColors.accent.withAlpha(140)
                          : EvalColors.border),
                ),
              ),
              child: Text(
                lyrics.sourceLabel,
                style: EvalTheme.monoStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: isInstrumental
                      ? EvalColors.hiResGold
                      : (lyrics.isSynced
                          ? EvalColors.accent
                          : EvalColors.textSecondary),
                ),
              ),
            ),
          if (track != null) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: 'Fullscreen Immersive Lyrics',
              child: InkWell(
                onTap: () => FullscreenLyricsScreen.open(context),
                borderRadius: BorderRadius.circular(7),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: EvalColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(7),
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
            const SizedBox(width: 6),
            PopupMenuButton<String>(
              tooltip: 'Optional AI Tools',
              color: EvalColors.surfaceElevated,
              padding: EdgeInsets.zero,
              icon: const Icon(
                Icons.more_vert_rounded,
                size: 16,
                color: EvalColors.textSecondary,
              ),
              onSelected: (value) {
                switch (value) {
                  case 'ai_lyrics':
                    unawaited(_generateAiLyrics(track));
                  case 'translate':
                    unawaited(_translateLyrics(track));
                  case 'api_key':
                    unawaited(_showAiKeyDialog());
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'ai_lyrics',
                  child: Text('✨ AI Transcribe Audio (Optional Key)'),
                ),
                if (lyrics != null && !lyrics.isEmpty && !isInstrumental)
                  PopupMenuItem(
                    value: 'translate',
                    child: Text(
                      lyrics.hasTranslation
                          ? (_showTranslation
                              ? '🌐 Hide Vietnamese Translation'
                              : '🌐 Show Vietnamese Translation')
                          : '🌐 AI Translate to Vietnamese',
                    ),
                  ),
                const PopupMenuItem(
                  value: 'api_key',
                  child: Text('🔑 Configure Optional Gemini Key'),
                ),
              ],
            ),
          ],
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
    required this.isUserScrolling,
    required this.onUserScroll,
    required this.onSnapToCurrent,
    required this.onTapLine,
  });

  final ScrollController scrollController;
  final ParsedLyrics lyrics;
  final List<GlobalKey> lineKeys;
  final int activeIndex;
  final bool showTranslation;
  final double fontScale;
  final bool isUserScrolling;
  final VoidCallback onUserScroll;
  final VoidCallback onSnapToCurrent;
  final ValueChanged<LyricLine> onTapLine;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Listener(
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
              padding: const EdgeInsets.symmetric(vertical: 44),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: List.generate(lyrics.lines.length, (index) {
                  final line = lyrics.lines[index];
                  final isCurrent = index == activeIndex;
                  final isPast =
                      lyrics.isSynced && activeIndex >= 0 && index < activeIndex;
                  final translated = showTranslation
                      ? lyrics.translationForIndex(index)
                      : null;

                  final primaryTextColor = isCurrent
                      ? Colors.white
                      : (isPast
                          ? EvalColors.textMuted
                          : EvalColors.textSecondary);

                  return Container(
                    key: index < lineKeys.length ? lineKeys[index] : null,
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    child: InkWell(
                      onTap: lyrics.isSynced ? () => onTapLine(line) : null,
                      borderRadius: BorderRadius.circular(12),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        padding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: isCurrent ? 11 : 8,
                        ),
                        decoration: BoxDecoration(
                          color: isCurrent
                              ? EvalColors.accentSoft
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isCurrent
                                ? EvalColors.accent.withAlpha(90)
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              width: 3,
                              height: isCurrent ? 22 : 0,
                              margin: const EdgeInsets.only(top: 2),
                              decoration: BoxDecoration(
                                color: EvalColors.accent,
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                            SizedBox(width: isCurrent ? 10 : 6),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 200),
                                    style: TextStyle(
                                      fontSize:
                                          (isCurrent ? 17 : 14.5) * fontScale,
                                      fontWeight: isCurrent
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                      color: primaryTextColor,
                                      height: 1.42,
                                      letterSpacing: isCurrent ? 0.15 : 0.0,
                                    ),
                                    child: Text(line.text),
                                  ),
                                  if (translated != null &&
                                      translated.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      translated,
                                      style: TextStyle(
                                        fontSize:
                                            (isCurrent ? 13 : 12) * fontScale,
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
  }
}

class _LyricsTrackBar extends StatelessWidget {
  const _LyricsTrackBar({
    required this.track,
    this.trackPositionLabel,
    this.onPrevious,
    this.onNext,
    this.onOpenLibrary,
  });

  final AudioTrack track;
  final String? trackPositionLabel;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: EvalColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: EvalColors.border),
      ),
      child: Row(
        children: [
          _MiniTrackNavBtn(
            tooltip: 'Previous Track',
            icon: Icons.skip_previous_rounded,
            onTap: onPrevious,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: EvalColors.textPrimary,
                  ),
                ),
                Text(
                  trackPositionLabel != null
                      ? '${track.artist}  •  $trackPositionLabel'
                      : track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: EvalColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          _MiniTrackNavBtn(
            tooltip: 'Next Track',
            icon: Icons.skip_next_rounded,
            onTap: onNext,
          ),
          if (onOpenLibrary != null) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: 'Jump back to Library list',
              child: InkWell(
                onTap: onOpenLibrary,
                borderRadius: BorderRadius.circular(7),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                  decoration: BoxDecoration(
                    color: EvalColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: EvalColors.border),
                  ),
                  child: Text(
                    'LIST',
                    style: EvalTheme.monoStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: EvalColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniTrackNavBtn extends StatelessWidget {
  const _MiniTrackNavBtn({
    required this.tooltip,
    required this.icon,
    this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: EvalColors.surfaceElevated,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: EvalColors.border),
          ),
          child: Icon(
            icon,
            size: 15,
            color: onTap != null
                ? EvalColors.textPrimary
                : EvalColors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _LyricsToolbar extends StatelessWidget {
  const _LyricsToolbar({
    required this.isInstrumental,
    required this.isManualSearchOpen,
    required this.isBusy,
    required this.hasLyrics,
    required this.isSynced,
    required this.offsetMs,
    required this.onToggleSearch,
    required this.onRefresh,
    required this.onToggleInstrumental,
    required this.onNudgeOffset,
  });

  final bool isInstrumental;
  final bool isManualSearchOpen;
  final bool isBusy;
  final bool hasLyrics;
  final bool isSynced;
  final int offsetMs;
  final VoidCallback onToggleSearch;
  final VoidCallback onRefresh;
  final VoidCallback onToggleInstrumental;
  final ValueChanged<int> onNudgeOffset;

  @override
  Widget build(BuildContext context) {
    final offsetSec = (offsetMs / 1000.0).toStringAsFixed(1);
    final offsetText = offsetMs >= 0 ? '+${offsetSec}s' : '${offsetSec}s';

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _PillToggle(
          icon: Icons.search_rounded,
          label: 'SEARCH',
          active: isManualSearchOpen,
          onTap: isBusy ? null : onToggleSearch,
        ),
        _PillToggle(
          icon: Icons.refresh_rounded,
          label: 'AUTO',
          active: false,
          onTap: isBusy ? null : onRefresh,
        ),
        _PillToggle(
          icon: Icons.piano_rounded,
          label: 'INST',
          active: isInstrumental,
          gold: true,
          onTap: isBusy ? null : onToggleInstrumental,
        ),
        if (hasLyrics && isSynced) ...[
          _PillToggle(
            label: '-0.5s',
            active: false,
            onTap: () => onNudgeOffset(-500),
          ),
          Text(
            offsetText,
            style: EvalTheme.monoStyle(
              fontSize: 9.5,
              color: offsetMs == 0
                  ? EvalColors.textMuted
                  : EvalColors.textPrimary,
            ),
          ),
          _PillToggle(
            label: '+0.5s',
            active: false,
            onTap: () => onNudgeOffset(500),
          ),
        ],
      ],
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
