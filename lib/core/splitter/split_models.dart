/// Which detection tier produced the track boundaries.
enum SplitDetectionSource {
  chapters,
  timestamps,
  silenceDetect,
  manual,
}

extension SplitDetectionSourceLabel on SplitDetectionSource {
  String get badge => switch (this) {
        SplitDetectionSource.chapters => 'TIER 1 • CHAPTERS',
        SplitDetectionSource.timestamps => 'TIER 2 • TIMESTAMPS',
        SplitDetectionSource.silenceDetect => 'TIER 3 • SILENCE',
        SplitDetectionSource.manual => 'MANUAL',
      };
}

/// A single track segment previewed before lossless FFmpeg cutting.
class SplitSegment {
  const SplitSegment({
    required this.index,
    required this.title,
    required this.artist,
    required this.start,
    required this.end,
    this.enabled = true,
  });

  final int index;
  final String title;
  final String artist;
  final Duration start;
  final Duration end;
  final bool enabled;

  Duration get duration {
    final diff = end - start;
    return diff.isNegative ? Duration.zero : diff;
  }

  String get formattedStart => formatTimestamp(start);
  String get formattedEnd => formatTimestamp(end);
  String get formattedDuration => formatTimestamp(duration);

  SplitSegment copyWith({
    int? index,
    String? title,
    String? artist,
    Duration? start,
    Duration? end,
    bool? enabled,
  }) {
    return SplitSegment(
      index: index ?? this.index,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      start: start ?? this.start,
      end: end ?? this.end,
      enabled: enabled ?? this.enabled,
    );
  }

  static String formatTimestamp(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 359999);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    if (h > 0) return '$h:$mm:$ss';
    return '$mm:$ss';
  }
}

/// Metadata probed from a raw video/audio file using `ffprobe`.
class MediaProbeInfo {
  const MediaProbeInfo({
    required this.filePath,
    required this.duration,
    required this.audioCodec,
    required this.hasVideo,
    required this.chapters,
    this.titleTag,
    this.artistTag,
  });

  final String filePath;
  final Duration duration;
  final String audioCodec;
  final bool hasVideo;
  final List<SplitSegment> chapters;
  final String? titleTag;
  final String? artistTag;
}

/// User-configured options for executing a lossless album split.
class SplitExecutionOptions {
  const SplitExecutionOptions({
    required this.albumTitle,
    required this.defaultArtist,
    required this.outputDirectory,
    this.archiveOriginal = true,
    this.extractSquareCover = true,
    this.skipIfManifestMatches = true,
  });

  final String albumTitle;
  final String defaultArtist;
  final String outputDirectory;
  final bool archiveOriginal;
  final bool extractSquareCover;
  final bool skipIfManifestMatches;
}

class SplitProgressEvent {
  const SplitProgressEvent({
    required this.completedCount,
    required this.totalCount,
    required this.currentLabel,
  });

  final int completedCount;
  final int totalCount;
  final String currentLabel;

  double get ratio =>
      totalCount <= 0 ? 0.0 : (completedCount / totalCount).clamp(0.0, 1.0);
}

class SplitExecutionResult {
  const SplitExecutionResult({
    required this.outputFilePaths,
    required this.elapsedMs,
    this.coverPath,
    this.archivedSourcePath,
    this.skippedByManifest = false,
    this.errors = const [],
  });

  final List<String> outputFilePaths;
  final int elapsedMs;
  final String? coverPath;
  final String? archivedSourcePath;
  final bool skippedByManifest;
  final List<String> errors;

  bool get hasOutput => outputFilePaths.isNotEmpty;
}
