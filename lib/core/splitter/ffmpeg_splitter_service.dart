import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:eval_audio/core/splitter/split_models.dart';
import 'package:eval_audio/core/splitter/timestamp_parser.dart';
import 'package:path/path.dart' as p;

/// Supported raw video & long-audio extensions accepted by Split Studio.
const List<String> kSplitSupportedExtensions = [
  'mp4',
  'mkv',
  'webm',
  'mov',
  'm4a',
  'flac',
  'wav',
  'mp3',
  'ogg',
  'opus',
  'aac',
];

const Set<String> kVideoSplitExtensions = {
  'mp4',
  'mkv',
  'webm',
  'mov',
};

/// Result of checking FFmpeg & FFprobe toolchain availability.
class FfmpegStatus {
  const FfmpegStatus({
    required this.available,
    this.ffmpegPath,
    this.ffprobePath,
    this.versionLine,
  });

  final bool available;
  final String? ffmpegPath;
  final String? ffprobePath;
  final String? versionLine;
}

/// 3-Tier Lossless Track Splitter powered by FFmpeg & FFprobe:
/// - Tier 1: Embedded container `Chapters` via `ffprobe`
/// - Tier 2: Sidecar `.cue`/`.txt` or pasted timestamps via [TimestampParser]
/// - Tier 3: Audio boundary detection via FFmpeg `silencedetect` (`-vn`)
/// Cuts with `-c:a copy` (zero re-encoding loss), crops 1:1 cover, writes
/// metadata tags, maintains an idempotent manifest, and archives raw originals.
class FfmpegSplitterService {
  FfmpegSplitterService();

  static const String kManifestFileName = '.eval_split_manifest.json';

  String _ffmpegBin = 'ffmpeg';
  String _ffprobeBin = 'ffprobe';

  Future<FfmpegStatus> checkAvailability() async {
    final resolvedFfmpeg = await _findExecutable('ffmpeg');
    final resolvedFfprobe = await _findExecutable('ffprobe');

    if (resolvedFfmpeg == null || resolvedFfprobe == null) {
      return const FfmpegStatus(available: false);
    }

    _ffmpegBin = resolvedFfmpeg;
    _ffprobeBin = resolvedFfprobe;

    try {
      final res = await Process.run(_ffmpegBin, const ['-version']);
      if (res.exitCode != 0) {
        return const FfmpegStatus(available: false);
      }
      final firstLine =
          (res.stdout as String).split(RegExp(r'\r?\n')).first.trim();
      return FfmpegStatus(
        available: true,
        ffmpegPath: _ffmpegBin,
        ffprobePath: _ffprobeBin,
        versionLine: firstLine,
      );
    } catch (_) {
      return const FfmpegStatus(available: false);
    }
  }

  Future<String?> _findExecutable(String name) async {
    final exe = Platform.isWindows ? '$name.exe' : name;
    // 1) Try direct PATH execution first.
    try {
      final check = await Process.run(
        Platform.isWindows ? 'where' : 'which',
        [name],
      );
      if (check.exitCode == 0) {
        final found =
            (check.stdout as String).split(RegExp(r'\r?\n')).first.trim();
        if (found.isNotEmpty) return found;
      }
    } catch (_) {
      // Fall through to common Windows install locations.
    }

    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
      final candidates = <String>[
        p.join(localAppData, 'Microsoft', 'WinGet', 'Links', exe),
        r'C:\ffmpeg\bin\' + exe,
        r'C:\ProgramData\chocolatey\bin\' + exe,
      ];
      for (final c in candidates) {
        if (File(c).existsSync()) return c;
      }
    }
    return null;
  }

  /// Tier 1: Probes duration, audio codec, video stream presence, and embedded
  /// container chapters via `ffprobe`.
  Future<MediaProbeInfo> probeMedia(String filePath) async {
    final result = await Process.run(_ffprobeBin, [
      '-v',
      'quiet',
      '-print_format',
      'json',
      '-show_format',
      '-show_streams',
      '-show_chapters',
      filePath,
    ]);

    if (result.exitCode != 0) {
      throw Exception('ffprobe failed: ${result.stderr}');
    }

    return parseFfprobeJson(filePath, result.stdout as String);
  }

  /// Checks if a sidecar `.cue` or `.txt` tracklist exists next to [filePath].
  Future<String?> readSidecarTracklist(String filePath) async {
    final base = p.withoutExtension(filePath);
    for (final ext in const ['.cue', '.txt']) {
      final f = File('$base$ext');
      if (await f.exists()) {
        try {
          final text = await f.readAsString();
          if (text.trim().isNotEmpty) return text;
        } catch (_) {
          // Ignore unreadable sidecar files.
        }
      }
    }
    return null;
  }

  /// Tier 3: Detects silence gaps using FFmpeg `silencedetect` with `-vn`
  /// (skips video decoding for fast scanning on 1-3 hour files).
  Future<List<SplitSegment>> detectSilenceSegments(
    String filePath, {
    required Duration totalDuration,
    String defaultArtist = 'Unknown Artist',
    double noiseDb = -35.0,
    double minSilenceSec = 1.8,
  }) async {
    final result = await Process.run(_ffmpegBin, [
      '-i',
      filePath,
      '-vn',
      '-af',
      'silencedetect=noise=${noiseDb.toStringAsFixed(0)}dB:d=${minSilenceSec.toStringAsFixed(1)}',
      '-f',
      'null',
      Platform.isWindows ? 'NUL' : '/dev/null',
    ]);

    final stderrText = (result.stderr as String?) ?? '';
    return parseSilenceDetectStderr(
      stderrText,
      totalDuration: totalDuration,
      defaultArtist: defaultArtist,
    );
  }

  /// Executes lossless `-c:a copy` splitting, 1:1 cover extraction, manifest
  /// deduplication, and optional raw-file archiving.
  Future<SplitExecutionResult> executeSplit({
    required MediaProbeInfo probe,
    required List<SplitSegment> segments,
    required SplitExecutionOptions options,
    void Function(SplitProgressEvent event)? onProgress,
  }) async {
    final sw = Stopwatch()..start();
    final enabledSegments = segments
        .where((s) => s.enabled && s.duration.inMilliseconds >= 500)
        .toList(growable: false);

    if (enabledSegments.isEmpty) {
      sw.stop();
      return SplitExecutionResult(
        outputFilePaths: const [],
        elapsedMs: sw.elapsedMilliseconds,
        errors: const ['No enabled segments with valid duration to split.'],
      );
    }

    final albumDirName = _sanitizeFolderName(
      options.albumTitle.trim().isEmpty
          ? FilenameCleaner.cleanTitleOrName(
              p.basenameWithoutExtension(probe.filePath),
            )
          : options.albumTitle.trim(),
    );
    final albumDir = Directory(p.join(options.outputDirectory, albumDirName));
    await albumDir.create(recursive: true);

    // 1) Check idempotent manifest to prevent duplicate re-splitting.
    final fingerprint = await computeFileFingerprint(probe.filePath);
    final manifestFile = File(p.join(albumDir.path, kManifestFileName));
    if (options.skipIfManifestMatches && await manifestFile.exists()) {
      try {
        final existing =
            jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
        if (existing['fingerprint'] == fingerprint) {
          final existingOutputs =
              (existing['outputs'] as List<dynamic>? ?? const [])
                  .whereType<String>()
                  .where((fp) => File(fp).existsSync())
                  .toList(growable: false);
          if (existingOutputs.isNotEmpty) {
            sw.stop();
            return SplitExecutionResult(
              outputFilePaths: existingOutputs,
              elapsedMs: sw.elapsedMilliseconds,
              coverPath: existing['coverPath'] as String?,
              skippedByManifest: true,
            );
          }
        }
      } catch (_) {
        // Corrupt manifest — proceed with clean split.
      }
    }

    // 2) Extract 1:1 square cover (600x600) from video midpoint if available.
    String? coverPath;
    if (options.extractSquareCover && probe.hasVideo) {
      onProgress?.call(
        SplitProgressEvent(
          completedCount: 0,
          totalCount: enabledSegments.length,
          currentLabel: 'Extracting 1:1 square album cover...',
        ),
      );
      coverPath = await _extractSquareCover(probe, albumDir.path);
    }

    // 3) Lossless stream-copy cutting (`-ss` BEFORE `-i` + `-t` + `-c:a copy`).
    final containerSpec = resolveLosslessContainerExtension(probe.audioCodec);
    final usedNames = <String>{};
    final outputPaths = <String>[];
    final errors = <String>[];

    for (var i = 0; i < enabledSegments.length; i++) {
      final seg = enabledSegments[i];
      final trackNum = i + 1;

      onProgress?.call(
        SplitProgressEvent(
          completedCount: i,
          totalCount: enabledSegments.length,
          currentLabel:
              'Cutting $trackNum/${enabledSegments.length}: ${seg.title}',
        ),
      );

      final fileName = TimestampParser.buildUniqueFileName(
        trackNumber: trackNum,
        title: seg.title,
        extension: containerSpec.extension,
        usedLowerNames: usedNames,
      );
      final outPath = p.join(albumDir.path, fileName);

      final parsedSeg = FilenameCleaner.parseArtistAndTitle(seg.title);
      final cleanTitle = parsedSeg.title.trim().isEmpty
          ? seg.title.trim()
          : parsedSeg.title.trim();
      final rawArtist = seg.artist.trim();
      final artist = (rawArtist.isEmpty ||
              rawArtist.toLowerCase() == 'unknown artist')
          ? (parsedSeg.artist.toLowerCase() != 'unknown artist'
              ? parsedSeg.artist
              : options.defaultArtist)
          : rawArtist;

      final args = buildCutArgs(
        sourcePath: probe.filePath,
        outputPath: outPath,
        start: seg.start,
        duration: seg.duration,
        extension: containerSpec.extension,
        canStreamCopy: containerSpec.canStreamCopy,
        title: cleanTitle,
        artist: artist,
        album: options.albumTitle,
        trackNumber: trackNum,
        totalTracks: enabledSegments.length,
      );

      final res = await Process.run(_ffmpegBin, args);
      if (res.exitCode == 0 && await File(outPath).exists()) {
        outputPaths.add(outPath);
      } else {
        errors.add('Track $trackNum (${seg.title}): ${res.stderr}');
      }
    }

    // 4) Persist idempotent manifest.
    if (outputPaths.isNotEmpty) {
      final manifestPayload = {
        'fingerprint': fingerprint,
        'sourcePath': probe.filePath,
        'albumTitle': options.albumTitle,
        'createdAt': DateTime.now().toIso8601String(),
        'coverPath': coverPath,
        'outputs': outputPaths,
      };
      await manifestFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(manifestPayload),
      );
    }

    // 5) Safely archive original raw file (never deletes user data).
    String? archivedPath;
    if (options.archiveOriginal && outputPaths.isNotEmpty && errors.isEmpty) {
      archivedPath = await _archiveOriginalSafely(probe.filePath);
    }

    onProgress?.call(
      SplitProgressEvent(
        completedCount: enabledSegments.length,
        totalCount: enabledSegments.length,
        currentLabel: 'Completed ${outputPaths.length} tracks!',
      ),
    );

    sw.stop();
    return SplitExecutionResult(
      outputFilePaths: outputPaths,
      elapsedMs: sw.elapsedMilliseconds,
      coverPath: coverPath,
      archivedSourcePath: archivedPath,
      errors: errors,
    );
  }

  Future<String?> _extractSquareCover(
    MediaProbeInfo probe,
    String albumDirPath,
  ) async {
    final targetPath = p.join(albumDirPath, 'cover.jpg');
    final seekSec = (probe.duration.inSeconds * 0.15).clamp(1, 30).round();
    final res = await Process.run(_ffmpegBin, [
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-ss',
      _formatFfmpegDuration(Duration(seconds: seekSec)),
      '-i',
      probe.filePath,
      '-vframes',
      '1',
      '-vf',
      "crop='min(iw,ih)':'min(iw,ih)',scale=600:600",
      targetPath,
    ]);
    if (res.exitCode == 0 && await File(targetPath).exists()) {
      return targetPath;
    }
    return null;
  }

  Future<String?> _archiveOriginalSafely(String sourcePath) async {
    try {
      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) return null;

      final archiveDir = Directory(p.join(p.dirname(sourcePath), 'Archive'));
      await archiveDir.create(recursive: true);

      final baseName = p.basenameWithoutExtension(sourcePath);
      final ext = p.extension(sourcePath);
      var target = p.join(archiveDir.path, '$baseName$ext');
      var suffix = 2;
      while (await File(target).exists()) {
        target = p.join(archiveDir.path, '$baseName ($suffix)$ext');
        suffix++;
      }

      await sourceFile.rename(target);
      return target;
    } catch (_) {
      return null;
    }
  }

  static Future<String> computeFileFingerprint(String filePath) async {
    final file = File(filePath);
    final stat = await file.stat();
    final raw =
        '${p.normalize(filePath).toLowerCase()}|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
    return sha1.convert(utf8.encode(raw)).toString();
  }

  /// Pure parser for `ffprobe -print_format json` output (unit-testable).
  static MediaProbeInfo parseFfprobeJson(String filePath, String stdoutJson) {
    final decoded = jsonDecode(stdoutJson) as Map<String, dynamic>;
    final format = decoded['format'] as Map<String, dynamic>? ?? const {};
    final formatTags =
        (format['tags'] as Map<String, dynamic>?) ?? const <String, dynamic>{};

    final durationSec =
        double.tryParse('${format['duration'] ?? 0}') ?? 0.0;
    final totalDuration = Duration(milliseconds: (durationSec * 1000).round());

    final streams = (decoded['streams'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>();

    String audioCodec = 'aac';
    bool hasVideo = false;
    for (final s in streams) {
      final codecType = (s['codec_type'] as String?) ?? '';
      if (codecType == 'audio') {
        audioCodec = (s['codec_name'] as String?) ?? audioCodec;
      } else if (codecType == 'video') {
        hasVideo = true;
      }
    }

    final defaultArtist =
        _pickTag(formatTags, const ['artist', 'ARTIST', 'album_artist']) ??
            'Unknown Artist';
    final titleTag = _pickTag(formatTags, const ['title', 'TITLE']);

    final rawChapters = (decoded['chapters'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();

    final chapters = <SplitSegment>[];
    for (var i = 0; i < rawChapters.length; i++) {
      final ch = rawChapters[i];
      final startSec = double.tryParse('${ch['start_time'] ?? 0}') ?? 0.0;
      final endSec = double.tryParse('${ch['end_time'] ?? 0}') ?? 0.0;
      if (endSec <= startSec) continue;

      final tags =
          (ch['tags'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
      final rawTitle = _pickTag(tags, const ['title', 'TITLE']) ??
          'Chapter ${i + 1}';
      final parsed = FilenameCleaner.parseArtistAndTitle(rawTitle);

      chapters.add(
        SplitSegment(
          index: chapters.length + 1,
          title: parsed.title,
          artist: parsed.artist == 'Unknown Artist'
              ? defaultArtist
              : parsed.artist,
          start: Duration(milliseconds: (startSec * 1000).round()),
          end: Duration(milliseconds: (endSec * 1000).round()),
        ),
      );
    }

    return MediaProbeInfo(
      filePath: filePath,
      duration: totalDuration,
      audioCodec: audioCodec,
      hasVideo: hasVideo,
      chapters: List.unmodifiable(chapters),
      titleTag: titleTag,
      artistTag: defaultArtist == 'Unknown Artist' ? null : defaultArtist,
    );
  }

  /// Pure parser for FFmpeg `silencedetect` stderr output (unit-testable).
  static List<SplitSegment> parseSilenceDetectStderr(
    String stderrText, {
    required Duration totalDuration,
    String defaultArtist = 'Unknown Artist',
    Duration minSegmentDuration = const Duration(seconds: 20),
  }) {
    final startRegex = RegExp(r'silence_start:\s*([0-9.]+)');
    final endRegex = RegExp(r'silence_end:\s*([0-9.]+)');

    final splitPoints = <Duration>[Duration.zero];
    double? pendingStart;

    for (final line in stderrText.split(RegExp(r'\r?\n'))) {
      final sMatch = startRegex.firstMatch(line);
      if (sMatch != null) {
        pendingStart = double.tryParse(sMatch.group(1)!);
        continue;
      }
      final eMatch = endRegex.firstMatch(line);
      if (eMatch != null) {
        final endSec = double.tryParse(eMatch.group(1)!);
        if (endSec != null) {
          final midSec = pendingStart != null
              ? (pendingStart + endSec) / 2.0
              : endSec;
          final point = Duration(milliseconds: (midSec * 1000).round());
          if (point > splitPoints.last + minSegmentDuration &&
              point < totalDuration - const Duration(seconds: 10)) {
            splitPoints.add(point);
          }
        }
        pendingStart = null;
      }
    }

    if (totalDuration > splitPoints.last) {
      splitPoints.add(totalDuration);
    }

    if (splitPoints.length < 2) return const [];

    final segments = <SplitSegment>[];
    for (var i = 0; i < splitPoints.length - 1; i++) {
      final start = splitPoints[i];
      final end = splitPoints[i + 1];
      if (end - start < const Duration(seconds: 5)) continue;
      segments.add(
        SplitSegment(
          index: segments.length + 1,
          title: 'Track ${(segments.length + 1).toString().padLeft(2, '0')}',
          artist: defaultArtist,
          start: start,
          end: end,
        ),
      );
    }
    return List.unmodifiable(segments);
  }

  /// Maps `ffprobe` audio codec to the optimal lossless stream-copy container.
  static ({String extension, bool canStreamCopy})
      resolveLosslessContainerExtension(String codec) {
    final c = codec.toLowerCase();
    if (c == 'flac') return (extension: 'flac', canStreamCopy: true);
    if (c == 'opus') return (extension: 'opus', canStreamCopy: true);
    if (c == 'mp3') return (extension: 'mp3', canStreamCopy: true);
    if (c == 'vorbis') return (extension: 'ogg', canStreamCopy: true);
    if (c.startsWith('pcm_')) return (extension: 'wav', canStreamCopy: true);
    if (c == 'aac' || c == 'alac') {
      return (extension: 'm4a', canStreamCopy: true);
    }
    return (extension: 'm4a', canStreamCopy: false);
  }

  /// Builds lossless FFmpeg cut arguments with zero-based PTS timestamp reset
  /// (`-avoid_negative_ts make_zero` + `-start_at_zero` + `+faststart` for M4A)
  /// so split tracks always start at `00:00.000` and stay 100% synced with lyrics.
  static List<String> buildCutArgs({
    required String sourcePath,
    required String outputPath,
    required Duration start,
    required Duration duration,
    required String extension,
    required bool canStreamCopy,
    required String title,
    required String artist,
    required String album,
    required int trackNumber,
    required int totalTracks,
  }) {
    final startStr = _formatFfmpegDuration(start);
    final durStr = _formatFfmpegDuration(duration);
    final ext = extension.toLowerCase();

    return <String>[
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-fflags',
      '+genpts',
      '-ss',
      startStr,
      '-i',
      sourcePath,
      '-t',
      durStr,
      '-vn',
      if (canStreamCopy) ...['-c:a', 'copy'] else ...[
        '-c:a',
        'aac',
        '-b:a',
        '256k',
      ],
      '-avoid_negative_ts',
      'make_zero',
      '-start_at_zero',
      if (ext == 'm4a' || ext == 'mp4') ...['-movflags', '+faststart'],
      '-map_metadata',
      '-1',
      '-metadata',
      'title=$title',
      '-metadata',
      'artist=$artist',
      '-metadata',
      'album=$album',
      '-metadata',
      'track=$trackNumber/$totalTracks',
      outputPath,
    ];
  }

  static String _formatFfmpegDuration(Duration d) {
    final ms = d.inMilliseconds.clamp(0, 359999999);
    final h = (ms ~/ 3600000).toString().padLeft(2, '0');
    final m = ((ms % 3600000) ~/ 60000).toString().padLeft(2, '0');
    final s = ((ms % 60000) ~/ 1000).toString().padLeft(2, '0');
    final rem = (ms % 1000).toString().padLeft(3, '0');
    return '$h:$m:$s.$rem';
  }

  static String _sanitizeFolderName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    return cleaned.isEmpty ? 'EvalAudio Album' : cleaned;
  }

  static String? _pickTag(Map<String, dynamic> tags, List<String> keys) {
    for (final k in keys) {
      final v = tags[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return null;
  }
}
