import 'dart:async';

import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:eval_audio/core/splitter/ffmpeg_splitter_service.dart';
import 'package:eval_audio/core/splitter/split_models.dart';
import 'package:eval_audio/core/splitter/timestamp_parser.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:eval_audio/ui/widgets/bento_card.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

/// Bento Split Studio UI for 3-tier lossless video/audio album splitting:
/// Tier 1 (Chapters) -> Tier 2 (Timestamps / .cue) -> Tier 3 (Silence Detect).
class SplitStudioCard extends ConsumerStatefulWidget {
  const SplitStudioCard({
    super.key,
    this.maxHeight = 420,
    this.expandHeight = false,
    this.initialFilePath,
    this.onSplitImported,
  });

  final double maxHeight;
  final bool expandHeight;
  final String? initialFilePath;
  final VoidCallback? onSplitImported;

  @override
  ConsumerState<SplitStudioCard> createState() => _SplitStudioCardState();
}

class _SplitStudioCardState extends ConsumerState<SplitStudioCard> {
  final TextEditingController _albumCtrl = TextEditingController();
  final TextEditingController _artistCtrl = TextEditingController();
  final TextEditingController _timestampsCtrl = TextEditingController();

  FfmpegStatus? _ffmpegStatus;
  bool _isCheckingFfmpeg = true;
  bool _isProbing = false;
  bool _isDetectingSilence = false;
  bool _isSplitting = false;
  bool _showTimestampInput = false;

  bool _archiveOriginal = true;
  bool _extractCover = true;

  MediaProbeInfo? _probe;
  SplitDetectionSource? _detectionSource;
  List<SplitSegment> _segments = const [];
  SplitProgressEvent? _progress;
  String? _statusMessage;
  String? _lastLoadedInitialPath;

  @override
  void initState() {
    super.initState();
    unawaited(_checkFfmpegAndMaybeLoadInitial());
  }

  @override
  void didUpdateWidget(covariant SplitStudioCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPath = widget.initialFilePath;
    if (nextPath != null &&
        nextPath.isNotEmpty &&
        nextPath != _lastLoadedInitialPath &&
        (_ffmpegStatus?.available ?? false)) {
      _lastLoadedInitialPath = nextPath;
      unawaited(_loadRawMediaFile(nextPath));
    }
  }

  @override
  void dispose() {
    _albumCtrl.dispose();
    _artistCtrl.dispose();
    _timestampsCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkFfmpegAndMaybeLoadInitial() async {
    setState(() => _isCheckingFfmpeg = true);
    final splitter = ref.read(ffmpegSplitterProvider);
    final status = await splitter.checkAvailability();
    if (!mounted) return;

    setState(() {
      _ffmpegStatus = status;
      _isCheckingFfmpeg = false;
    });

    final pending = widget.initialFilePath;
    if (status.available &&
        pending != null &&
        pending.isNotEmpty &&
        pending != _lastLoadedInitialPath) {
      _lastLoadedInitialPath = pending;
      await _loadRawMediaFile(pending);
    }
  }

  Future<void> _pickRawFile() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Select Long Video / Audio File to Split',
      type: FileType.custom,
      allowedExtensions: kSplitSupportedExtensions,
    );
    final path = file?.path;
    if (path == null || path.isEmpty) return;
    await _loadRawMediaFile(path);
  }

  Future<void> _loadRawMediaFile(String filePath) async {
    setState(() {
      _isProbing = true;
      _statusMessage = null;
      _segments = const [];
      _probe = null;
      _detectionSource = null;
    });

    try {
      final splitter = ref.read(ffmpegSplitterProvider);
      final probe = await splitter.probeMedia(filePath);
      final sidecarText = await splitter.readSidecarTracklist(filePath);
      if (!mounted) return;

      final defaultAlbum = probe.titleTag ??
          FilenameCleaner.cleanTitleOrName(p.basenameWithoutExtension(filePath));
      final defaultArtist = probe.artistTag ?? 'Unknown Artist';

      _albumCtrl.text = defaultAlbum;
      _artistCtrl.text = defaultArtist;

      List<SplitSegment> initialSegments = const [];
      SplitDetectionSource? source;

      // Tier 1: Embedded Chapters
      if (probe.chapters.isNotEmpty) {
        initialSegments = probe.chapters;
        source = SplitDetectionSource.chapters;
      } else if (sidecarText != null) {
        // Tier 2: Sidecar .cue / .txt timestamps
        _timestampsCtrl.text = sidecarText;
        initialSegments = TimestampParser.parseAuto(
          sidecarText,
          totalDuration: probe.duration,
          defaultArtist: defaultArtist,
        );
        if (initialSegments.isNotEmpty) {
          source = SplitDetectionSource.timestamps;
        }
      }

      setState(() {
        _probe = probe;
        _segments = initialSegments;
        _detectionSource = source;
        _isProbing = false;
        _showTimestampInput = initialSegments.isEmpty;
        if (initialSegments.isEmpty) {
          _statusMessage =
              'No embedded chapters found. Paste timestamps/.cue (Tier 2) or tap DETECT SILENCE (Tier 3).';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProbing = false;
        _statusMessage = 'Probe failed: $e';
      });
    }
  }

  void _useWholeFileAsSingleTrack() {
    final probe = _probe;
    if (probe == null) return;

    final rawBase = probe.titleTag ?? p.basenameWithoutExtension(probe.filePath);
    final parsed = FilenameCleaner.parseArtistAndTitle(rawBase);
    final artistInput = _artistCtrl.text.trim();
    final resolvedArtist =
        (artistInput.isNotEmpty && artistInput.toLowerCase() != 'unknown artist')
            ? artistInput
            : parsed.artist;

    setState(() {
      _segments = [
        SplitSegment(
          index: 1,
          title: parsed.title,
          artist: resolvedArtist,
          start: Duration.zero,
          end: probe.duration,
        ),
      ];
      _detectionSource = SplitDetectionSource.timestamps;
      _showTimestampInput = false;
      _statusMessage =
          'Prepared 1 full song ("${parsed.title}") — edit title/artist if needed, then tap SPLIT.';
    });
  }

  void _parsePastedTimestamps() {
    final probe = _probe;
    if (probe == null) return;

    final parsed = TimestampParser.parseAuto(
      _timestampsCtrl.text,
      totalDuration: probe.duration,
      defaultArtist:
          _artistCtrl.text.trim().isEmpty ? 'Unknown Artist' : _artistCtrl.text.trim(),
    );

    setState(() {
      if (parsed.isEmpty) {
        _statusMessage =
            'No valid timestamps (mm:ss or hh:mm:ss) detected in pasted text.';
      } else {
        _segments = parsed;
        _detectionSource = SplitDetectionSource.timestamps;
        _showTimestampInput = false;
        _statusMessage = 'Parsed ${parsed.length} tracks via Tier 2 Timestamps.';
      }
    });
  }

  Future<void> _runTier3SilenceDetect() async {
    final probe = _probe;
    if (probe == null || _isDetectingSilence) return;

    setState(() {
      _isDetectingSilence = true;
      _statusMessage = 'Running FFmpeg silencedetect (-vn)...';
    });

    try {
      final splitter = ref.read(ffmpegSplitterProvider);
      final detected = await splitter.detectSilenceSegments(
        probe.filePath,
        totalDuration: probe.duration,
        defaultArtist:
            _artistCtrl.text.trim().isEmpty ? 'Unknown Artist' : _artistCtrl.text.trim(),
      );
      if (!mounted) return;

      setState(() {
        _isDetectingSilence = false;
        if (detected.isEmpty) {
          _statusMessage =
              'No clear silence gaps found (-35dB / 1.8s). Try pasting timestamps instead.';
        } else {
          _segments = detected;
          _detectionSource = SplitDetectionSource.silenceDetect;
          _showTimestampInput = false;
          _statusMessage =
              'Detected ${detected.length} tracks via Tier 3 Silence Detect.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDetectingSilence = false;
        _statusMessage = 'Silence detect failed: $e';
      });
    }
  }

  Future<void> _editSegmentTitle(int idx) async {
    final seg = _segments[idx];
    final titleCtrl = TextEditingController(text: seg.title);
    final artistCtrl = TextEditingController(text: seg.artist);

    final updated = await showDialog<SplitSegment>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EvalColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: EvalColors.borderActive),
        ),
        title: Text(
          'EDIT TRACK #${seg.index} (${seg.formattedStart} - ${seg.formattedEnd})',
          style: EvalTheme.monoStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CompactInput(controller: titleCtrl, hint: 'Track Title'),
            const SizedBox(height: 10),
            _CompactInput(controller: artistCtrl, hint: 'Artist'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: EvalColors.accent,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Navigator.of(ctx).pop(
                seg.copyWith(
                  title: titleCtrl.text.trim().isEmpty
                      ? seg.title
                      : titleCtrl.text.trim(),
                  artist: artistCtrl.text.trim().isEmpty
                      ? seg.artist
                      : artistCtrl.text.trim(),
                ),
              );
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    titleCtrl.dispose();
    artistCtrl.dispose();

    if (updated != null && mounted) {
      final copy = List<SplitSegment>.from(_segments);
      copy[idx] = updated;
      setState(() => _segments = List.unmodifiable(copy));
    }
  }

  Future<void> _executeLosslessSplit() async {
    final probe = _probe;
    if (probe == null || _segments.isEmpty || _isSplitting) return;

    setState(() {
      _isSplitting = true;
      _statusMessage = null;
      _progress = SplitProgressEvent(
        completedCount: 0,
        totalCount: _segments.where((s) => s.enabled).length,
        currentLabel: 'Preparing lossless stream copy...',
      );
    });

    try {
      final splitter = ref.read(ffmpegSplitterProvider);
      final outputBaseDir = p.dirname(probe.filePath);

      final result = await splitter.executeSplit(
        probe: probe,
        segments: _segments,
        options: SplitExecutionOptions(
          albumTitle: _albumCtrl.text.trim(),
          defaultArtist: _artistCtrl.text.trim().isEmpty
              ? 'Unknown Artist'
              : _artistCtrl.text.trim(),
          outputDirectory: outputBaseDir,
          archiveOriginal: _archiveOriginal,
          extractSquareCover: _extractCover,
        ),
        onProgress: (event) {
          if (mounted) {
            setState(() => _progress = event);
          }
        },
      );

      if (!mounted) return;

      if (result.hasOutput) {
        final playerCtrl = ref.read(playerControllerProvider.notifier);
        await playerCtrl.importSplitAlbum(
          result.outputFilePaths,
          albumCoverPath: result.coverPath,
        );
      }

      if (!mounted) return;
      setState(() {
        _isSplitting = false;
        if (result.skippedByManifest) {
          _statusMessage =
              'Already split (manifest matched) — imported ${result.outputFilePaths.length} tracks!';
        } else if (result.hasOutput) {
          _statusMessage =
              'Split ${result.outputFilePaths.length} tracks in ${result.elapsedMs}ms (-c:a copy) & imported!'
              '${result.archivedSourcePath != null ? ' Original archived safely.' : ''}';
        } else {
          _statusMessage = result.errors.isNotEmpty
              ? result.errors.first
              : 'Split produced no output files.';
        }
      });

      if (result.hasOutput) {
        widget.onSplitImported?.call();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSplitting = false;
        _statusMessage = 'Split failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ffmpegAvailable = _ffmpegStatus?.available ?? false;
    final enabledCount = _segments.where((s) => s.enabled).length;

    return BentoCard(
      label: 'Split Studio • 3-Tier Lossless',
      isActive: _isSplitting || _segments.isNotEmpty,
      expandChild: widget.expandHeight,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: EvalColors.surfaceElevated,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: ffmpegAvailable
                    ? EvalColors.hiResGold.withAlpha(140)
                    : EvalColors.accent.withAlpha(140),
              ),
            ),
            child: Text(
              _isCheckingFfmpeg
                  ? 'CHECKING...'
                  : (ffmpegAvailable ? 'FFMPEG READY' : 'FFMPEG MISSING'),
              style: EvalTheme.monoStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: ffmpegAvailable
                    ? EvalColors.hiResGold
                    : EvalColors.accent,
              ),
            ),
          ),
          if (ffmpegAvailable) ...[
            const SizedBox(width: 6),
            _StudioPill(
              icon: Icons.video_file_rounded,
              label: 'OPEN FILE',
              active: true,
              onTap: (_isProbing || _isSplitting) ? null : _pickRawFile,
            ),
          ],
        ],
      ),
      child: SizedBox(
        height: widget.expandHeight ? double.infinity : widget.maxHeight,
        child: _isCheckingFfmpeg
            ? const Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: EvalColors.accent,
                ),
              )
            : !ffmpegAvailable
                ? _MissingFfmpegView(
                    onRecheck: _checkFfmpegAndMaybeLoadInitial,
                  )
                : _isProbing
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(
                              strokeWidth: 2,
                              color: EvalColors.accent,
                            ),
                            SizedBox(height: 12),
                            Text(
                              'Probing container chapters & audio stream (ffprobe)...',
                              style: TextStyle(color: EvalColors.textSecondary),
                            ),
                          ],
                        ),
                      )
                    : _probe == null
                        ? _EmptySplitView(onPickFile: _pickRawFile)
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _SourceMetaBar(
                                probe: _probe!,
                                detectionSource: _detectionSource,
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: _CompactInput(
                                      controller: _albumCtrl,
                                      hint: 'Album Title',
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _CompactInput(
                                      controller: _artistCtrl,
                                      hint: 'Default Artist',
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  _StudioPill(
                                    icon: Icons.text_snippet_outlined,
                                    label: 'TIMESTAMPS / .CUE',
                                    active: _showTimestampInput,
                                    onTap: _isSplitting
                                        ? null
                                        : () => setState(() =>
                                            _showTimestampInput =
                                                !_showTimestampInput),
                                  ),
                                  _StudioPill(
                                    icon: Icons.music_note_rounded,
                                    label: '1 SONG (FULL)',
                                    active: _segments.length == 1 &&
                                        !_showTimestampInput,
                                    onTap: _isSplitting
                                        ? null
                                        : _useWholeFileAsSingleTrack,
                                  ),
                                  _StudioPill(
                                    icon: Icons.graphic_eq_rounded,
                                    label: _isDetectingSilence
                                        ? 'SCANNING...'
                                        : 'SILENCE (T3)',
                                    active: _detectionSource ==
                                        SplitDetectionSource.silenceDetect,
                                    onTap: (_isDetectingSilence || _isSplitting)
                                        ? null
                                        : _runTier3SilenceDetect,
                                  ),
                                  _StudioPill(
                                    label: _archiveOriginal
                                        ? 'ARCHIVE: ON'
                                        : 'ARCHIVE: OFF',
                                    active: _archiveOriginal,
                                    gold: true,
                                    onTap: _isSplitting
                                        ? null
                                        : () => setState(() =>
                                            _archiveOriginal =
                                                !_archiveOriginal),
                                  ),
                                  if (_probe!.hasVideo)
                                    _StudioPill(
                                      label: _extractCover
                                          ? 'COVER 1:1: ON'
                                          : 'COVER 1:1: OFF',
                                      active: _extractCover,
                                      gold: true,
                                      onTap: _isSplitting
                                          ? null
                                          : () => setState(() =>
                                              _extractCover = !_extractCover),
                                    ),
                                ],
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
                              const SizedBox(height: 8),
                              if (_showTimestampInput) ...[
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: _timestampsCtrl,
                                          maxLines: null,
                                          expands: true,
                                          textAlignVertical:
                                              TextAlignVertical.top,
                                          style: EvalTheme.monoStyle(
                                            fontSize: 11.5,
                                          ),
                                          decoration: InputDecoration(
                                            filled: true,
                                            fillColor: EvalColors.background,
                                            hintText:
                                                'Paste description timestamps or .cue sheet:\n00:00 Artist - Intro\n03:45 Artist - Second Song\n08:12 Final Track',
                                            hintStyle: const TextStyle(
                                              fontSize: 11.5,
                                              color: EvalColors.textMuted,
                                            ),
                                            contentPadding:
                                                const EdgeInsets.all(10),
                                            enabledBorder: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: const BorderSide(
                                                color: EvalColors.border,
                                              ),
                                            ),
                                            focusedBorder: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: const BorderSide(
                                                color: EvalColors.accent,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      FilledButton(
                                        onPressed: _parsePastedTimestamps,
                                        style: FilledButton.styleFrom(
                                          backgroundColor: EvalColors.accent,
                                          foregroundColor: Colors.white,
                                        ),
                                        child: Text(
                                          'PARSE TRACKLIST (TIER 2)',
                                          style: EvalTheme.monoStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ] else ...[
                                Expanded(
                                  child: _segments.isEmpty
                                      ? const Center(
                                          child: Text(
                                            'No segments ready yet — paste timestamps or run Silence Detect.',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: EvalColors.textSecondary,
                                            ),
                                          ),
                                        )
                                      : ListView.separated(
                                          itemCount: _segments.length,
                                          separatorBuilder: (_, _) =>
                                              const Divider(
                                            height: 1,
                                            color: EvalColors.border,
                                          ),
                                          itemBuilder: (context, index) {
                                            final seg = _segments[index];
                                            return Row(
                                              children: [
                                                Checkbox(
                                                  value: seg.enabled,
                                                  activeColor:
                                                      EvalColors.accent,
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  onChanged: _isSplitting
                                                      ? null
                                                      : (val) {
                                                          final next =
                                                              List<SplitSegment>.from(
                                                            _segments,
                                                          );
                                                          next[index] =
                                                              seg.copyWith(
                                                            enabled:
                                                                val ?? true,
                                                          );
                                                          setState(() =>
                                                              _segments =
                                                                  List.unmodifiable(
                                                                next,
                                                              ));
                                                        },
                                                ),
                                                Expanded(
                                                  child: InkWell(
                                                    onTap: _isSplitting
                                                        ? null
                                                        : () =>
                                                            _editSegmentTitle(
                                                              index,
                                                            ),
                                                    child: Padding(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        vertical: 6,
                                                      ),
                                                      child: Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Text(
                                                            '${seg.index.toString().padLeft(2, '0')} • ${seg.title}',
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 12.5,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                              color: seg.enabled
                                                                  ? EvalColors
                                                                      .textPrimary
                                                                  : EvalColors
                                                                      .textMuted,
                                                            ),
                                                          ),
                                                          Text(
                                                            '${seg.formattedStart} → ${seg.formattedEnd} (${seg.formattedDuration})',
                                                            style: EvalTheme
                                                                .monoStyle(
                                                              fontSize: 10,
                                                              color: EvalColors
                                                                  .textSecondary,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                IconButton(
                                                  icon: const Icon(
                                                    Icons.edit_outlined,
                                                    size: 14,
                                                    color: EvalColors.textMuted,
                                                  ),
                                                  onPressed: _isSplitting
                                                      ? null
                                                      : () => _editSegmentTitle(
                                                            index,
                                                          ),
                                                  padding: EdgeInsets.zero,
                                                  constraints:
                                                      const BoxConstraints(),
                                                ),
                                              ],
                                            );
                                          },
                                        ),
                                ),
                                const SizedBox(height: 8),
                                if (_isSplitting && _progress != null) ...[
                                  LinearProgressIndicator(
                                    value: _progress!.ratio,
                                    color: EvalColors.accent,
                                    backgroundColor: EvalColors.border,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _progress!.currentLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: EvalTheme.monoStyle(
                                      fontSize: 10,
                                      color: EvalColors.textSecondary,
                                    ),
                                  ),
                                ] else
                                  FilledButton.icon(
                                    onPressed: enabledCount > 0
                                        ? _executeLosslessSplit
                                        : null,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: EvalColors.accent,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 12,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.content_cut_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'CUT $enabledCount TRACKS LOSSLESS (-C COPY) & IMPORT',
                                      style: EvalTheme.monoStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
      ),
    );
  }
}

class _SourceMetaBar extends StatelessWidget {
  const _SourceMetaBar({
    required this.probe,
    required this.detectionSource,
  });

  final MediaProbeInfo probe;
  final SplitDetectionSource? detectionSource;

  @override
  Widget build(BuildContext context) {
    final containerSpec = FfmpegSplitterService.resolveLosslessContainerExtension(
      probe.audioCodec,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: EvalColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: EvalColors.border),
      ),
      child: Row(
        children: [
          Icon(
            probe.hasVideo ? Icons.movie_outlined : Icons.audiotrack_rounded,
            size: 15,
            color: EvalColors.accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${p.basename(probe.filePath)}  •  ${SplitSegment.formatTimestamp(probe.duration)}  •  ${probe.audioCodec.toUpperCase()} → .${containerSpec.extension.toUpperCase()}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: EvalTheme.monoStyle(
                fontSize: 10,
                color: EvalColors.textSecondary,
              ),
            ),
          ),
          if (detectionSource != null) ...[
            const SizedBox(width: 6),
            Text(
              detectionSource!.badge,
              style: EvalTheme.monoStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: EvalColors.hiResGold,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MissingFfmpegView extends StatelessWidget {
  const _MissingFfmpegView({required this.onRecheck});

  final VoidCallback onRecheck;

  static const _installCmd = 'winget install Gyan.FFmpeg';

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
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
              Icons.build_circle_outlined,
              size: 36,
              color: EvalColors.accent,
            ),
            const SizedBox(height: 10),
            Text(
              'FFMPEG REQUIRED FOR LOSSLESS SPLITTING',
              textAlign: TextAlign.center,
              style: EvalTheme.monoStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.3,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Run this 1-line command in PowerShell to install FFmpeg & FFprobe on Windows, then tap RE-CHECK:',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: EvalColors.textSecondary),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: EvalColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: EvalColors.borderActive),
              ),
              child: SelectableText(
                _installCmd,
                style: EvalTheme.monoStyle(
                  fontSize: 12,
                  color: EvalColors.hiResGold,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                _StudioPill(
                  icon: Icons.copy_rounded,
                  label: 'COPY COMMAND',
                  active: false,
                  onTap: () {
                    Clipboard.setData(const ClipboardData(text: _installCmd));
                  },
                ),
                _StudioPill(
                  icon: Icons.refresh_rounded,
                  label: 'RE-CHECK FFMPEG',
                  active: true,
                  onTap: onRecheck,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptySplitView extends StatelessWidget {
  const _EmptySplitView({required this.onPickFile});

  final VoidCallback onPickFile;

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
              Icons.content_cut_rounded,
              size: 36,
              color: EvalColors.hiResGold,
            ),
            const SizedBox(height: 10),
            Text(
              '3-TIER LOSSLESS ALBUM SPLITTER',
              textAlign: TextAlign.center,
              style: EvalTheme.monoStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Drop a long video/audio (.mp4, .mkv, .webm, .m4a, .flac) anywhere on EvalAudio.\nTier 1: Chapters • Tier 2: Timestamps/.cue • Tier 3: FFmpeg silencedetect\nCuts with -c:a copy (100% original quality) + 1:1 cover + Archive.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: EvalColors.textSecondary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            _StudioPill(
              icon: Icons.video_file_rounded,
              label: 'SELECT VIDEO / LONG AUDIO',
              active: true,
              onTap: onPickFile,
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactInput extends StatelessWidget {
  const _CompactInput({required this.controller, required this.hint});

  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      style: const TextStyle(fontSize: 12.5, color: EvalColors.textPrimary),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: EvalColors.background,
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 12, color: EvalColors.textMuted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: EvalColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: EvalColors.accent),
        ),
      ),
    );
  }
}

class _StudioPill extends StatelessWidget {
  const _StudioPill({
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
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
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
                size: 13,
                color: active ? color : EvalColors.textSecondary,
              ),
              const SizedBox(width: 5),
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
