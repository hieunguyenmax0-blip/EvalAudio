import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:eval_audio/core/splitter/split_models.dart';

/// Tier-2 boundary parser supporting both free-form tracklists/descriptions
/// (`hh:mm:ss` / `mm:ss + title` in any common order) and standard `.cue` sheets.
abstract final class TimestampParser {
  // Matches `[01:23:45]`, `01:23:45`, `04:12`, `(04:12)` anywhere on a line.
  static final RegExp _timestampRegex = RegExp(
    r'(?:^|[\s\[\(\-])(?:(\d{1,2}):)?(\d{1,2}):(\d{2})(?=[\s\]\)\-\.:]|$)',
  );

  static final RegExp _cueTrackRegex = RegExp(
    r'^\s*TRACK\s+(\d+)\s+AUDIO',
    caseSensitive: false,
  );
  static final RegExp _cueTitleRegex = RegExp(
    r'^\s*TITLE\s+"([^"]+)"',
    caseSensitive: false,
  );
  static final RegExp _cuePerformerRegex = RegExp(
    r'^\s*PERFORMER\s+"([^"]+)"',
    caseSensitive: false,
  );
  static final RegExp _cueIndex01Regex = RegExp(
    r'^\s*INDEX\s+01\s+(\d{1,3}):(\d{2}):(\d{2})',
    caseSensitive: false,
  );

  /// Auto-detects `.cue` format vs description/tracklist text and parses clean
  /// chronological [SplitSegment] entries.
  static List<SplitSegment> parseAuto(
    String rawText, {
    required Duration totalDuration,
    String defaultArtist = 'Unknown Artist',
  }) {
    if (rawText.trim().isEmpty) return const [];
    final looksLikeCue = RegExp(
      r'^\s*TRACK\s+\d+\s+AUDIO',
      caseSensitive: false,
      multiLine: true,
    ).hasMatch(rawText);

    if (looksLikeCue) {
      return parseCueSheet(
        rawText,
        totalDuration: totalDuration,
        defaultArtist: defaultArtist,
      );
    }

    return parseTimestampLines(
      rawText,
      totalDuration: totalDuration,
      defaultArtist: defaultArtist,
    );
  }

  /// Parses free-form descriptions/tracklists containing `mm:ss` or `hh:mm:ss`.
  static List<SplitSegment> parseTimestampLines(
    String rawText, {
    required Duration totalDuration,
    String defaultArtist = 'Unknown Artist',
  }) {
    final entries = <({Duration start, String title, String artist})>[];

    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final match = _timestampRegex.firstMatch(line);
      if (match == null) continue;

      final hours = int.tryParse(match.group(1) ?? '') ?? 0;
      final minutes = int.parse(match.group(2)!);
      final seconds = int.parse(match.group(3)!);
      if (seconds >= 60 || (hours > 0 && minutes >= 60)) continue;

      final start = Duration(hours: hours, minutes: minutes, seconds: seconds);

      // Remove matched timestamp (and surrounding brackets) to isolate title.
      var remainder = line.replaceFirst(match.group(0)!, ' ').trim();
      remainder = remainder
          .replaceAll(RegExp(r'^[\[\(\]\)\-\–\—\:\|\.\s]+'), '')
          .replaceAll(RegExp(r'[\[\(\]\)\-\–\—\:\|\s]+$'), '')
          .trim();

      final parsed = FilenameCleaner.parseArtistAndTitle(
        remainder.isEmpty ? 'Track ${entries.length + 1}' : remainder,
      );

      final resolvedArtist = parsed.artist == 'Unknown Artist'
          ? defaultArtist
          : parsed.artist;

      entries.add((
        start: start,
        title: parsed.title,
        artist: resolvedArtist,
      ));
    }

    return _finalizeEntries(entries, totalDuration: totalDuration);
  }

  /// Parses a standard `.cue` sheet (CD frames = 1/75s).
  static List<SplitSegment> parseCueSheet(
    String rawCue, {
    required Duration totalDuration,
    String defaultArtist = 'Unknown Artist',
  }) {
    final entries = <({Duration start, String title, String artist})>[];
    String globalPerformer = defaultArtist;
    bool inTrack = false;
    String? currentTitle;
    String? currentPerformer;
    Duration? currentStart;

    void flushTrack() {
      if (inTrack && currentStart != null) {
        entries.add((
          start: currentStart!,
          title: FilenameCleaner.cleanTitleOrName(
            currentTitle ?? 'Track ${entries.length + 1}',
          ),
          artist: (currentPerformer ?? globalPerformer).trim(),
        ));
      }
      currentTitle = null;
      currentPerformer = null;
      currentStart = null;
    }

    for (final rawLine in rawCue.split(RegExp(r'\r?\n'))) {
      if (_cueTrackRegex.hasMatch(rawLine)) {
        flushTrack();
        inTrack = true;
        continue;
      }

      final titleMatch = _cueTitleRegex.firstMatch(rawLine);
      if (titleMatch != null && inTrack) {
        currentTitle = titleMatch.group(1)?.trim();
        continue;
      }

      final perfMatch = _cuePerformerRegex.firstMatch(rawLine);
      if (perfMatch != null) {
        final perf = perfMatch.group(1)?.trim() ?? '';
        if (inTrack) {
          currentPerformer = perf;
        } else if (perf.isNotEmpty) {
          globalPerformer = perf;
        }
        continue;
      }

      final idxMatch = _cueIndex01Regex.firstMatch(rawLine);
      if (idxMatch != null && inTrack) {
        final mins = int.parse(idxMatch.group(1)!);
        final secs = int.parse(idxMatch.group(2)!);
        final frames = int.parse(idxMatch.group(3)!);
        final millis = ((frames / 75.0) * 1000).round();
        currentStart = Duration(
          minutes: mins,
          seconds: secs,
          milliseconds: millis,
        );
      }
    }

    flushTrack();
    return _finalizeEntries(entries, totalDuration: totalDuration);
  }

  static List<SplitSegment> _finalizeEntries(
    List<({Duration start, String title, String artist})> raw, {
    required Duration totalDuration,
  }) {
    if (raw.isEmpty) return const [];
    final sorted = List.of(raw)..sort((a, b) => a.start.compareTo(b.start));

    final segments = <SplitSegment>[];
    for (var i = 0; i < sorted.length; i++) {
      final item = sorted[i];
      final nextStart = i + 1 < sorted.length
          ? sorted[i + 1].start
          : (totalDuration > item.start
              ? totalDuration
              : item.start + const Duration(minutes: 3));
      if (nextStart <= item.start) continue;

      segments.add(
        SplitSegment(
          index: segments.length + 1,
          title: item.title,
          artist: item.artist,
          start: item.start,
          end: nextStart,
        ),
      );
    }
    return List.unmodifiable(segments);
  }

  /// Sanitizes a track title into a Windows/Android-safe filename and appends
  /// numeric suffixes `(2)`, `(3)` when duplicate titles exist in an album.
  static String buildUniqueFileName({
    required int trackNumber,
    required String title,
    required String extension,
    required Set<String> usedLowerNames,
  }) {
    final cleaned = title
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    final baseTitle = cleaned.isEmpty ? 'Track $trackNumber' : cleaned;
    final prefix = trackNumber.toString().padLeft(2, '0');
    final ext = extension.replaceFirst('.', '').toLowerCase();

    var candidate = '$prefix - $baseTitle.$ext';
    var counter = 2;
    while (usedLowerNames.contains(candidate.toLowerCase())) {
      candidate = '$prefix - $baseTitle ($counter).$ext';
      counter++;
    }
    usedLowerNames.add(candidate.toLowerCase());
    return candidate;
  }
}
