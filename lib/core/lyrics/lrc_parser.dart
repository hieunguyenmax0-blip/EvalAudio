/// A single timestamped lyric line from a `.lrc` document.
class LyricLine {
  const LyricLine({
    required this.timestamp,
    required this.text,
  });

  final Duration timestamp;
  final String text;
}

/// Parsed lyrics document supporting synced `.lrc`, plain text, instrumental
/// flagging, timing offset adjustment, and optional bilingual translation.
class ParsedLyrics {
  const ParsedLyrics({
    required this.lines,
    required this.isSynced,
    required this.sourceLabel,
    this.isInstrumental = false,
    this.offsetMs = 0,
    this.rawLrc,
    this.translatedLines,
    this.rawTranslatedLrc,
  });

  factory ParsedLyrics.instrumental({String sourceLabel = 'INSTRUMENTAL'}) {
    return ParsedLyrics(
      lines: const [],
      isSynced: false,
      sourceLabel: sourceLabel,
      isInstrumental: true,
    );
  }

  final List<LyricLine> lines;
  final bool isSynced;
  final String sourceLabel;
  final bool isInstrumental;
  final int offsetMs;
  final String? rawLrc;
  final List<LyricLine>? translatedLines;
  final String? rawTranslatedLrc;

  bool get isEmpty => lines.isEmpty;
  bool get hasTranslation =>
      translatedLines != null && translatedLines!.isNotEmpty;

  /// Returns the active lyric index for [position] shifted by [offsetMs].
  int activeLineIndexAt(Duration position) {
    if (isInstrumental || !isSynced || lines.isEmpty) return -1;
    final adjusted = position + Duration(milliseconds: offsetMs);
    if (adjusted.isNegative) return -1;

    var active = -1;
    for (var i = 0; i < lines.length; i++) {
      if (adjusted >= lines[i].timestamp) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  /// Finds the translated text matching line [index] (by index or closest
  /// timestamp when both synced).
  String? translationForIndex(int index) {
    final tLines = translatedLines;
    if (tLines == null || tLines.isEmpty || index < 0 || index >= lines.length) {
      return null;
    }
    if (tLines.length == lines.length) {
      return tLines[index].text;
    }
    if (!isSynced) return null;

    final targetMs = lines[index].timestamp.inMilliseconds;
    LyricLine? closest;
    var bestDiff = 1500; // Within 1.5s tolerance.
    for (final candidate in tLines) {
      final diff = (candidate.timestamp.inMilliseconds - targetMs).abs();
      if (diff <= bestDiff) {
        bestDiff = diff;
        closest = candidate;
      }
    }
    return closest?.text;
  }

  ParsedLyrics copyWith({
    List<LyricLine>? lines,
    bool? isSynced,
    String? sourceLabel,
    bool? isInstrumental,
    int? offsetMs,
    String? rawLrc,
    List<LyricLine>? translatedLines,
    String? rawTranslatedLrc,
  }) {
    return ParsedLyrics(
      lines: lines ?? this.lines,
      isSynced: isSynced ?? this.isSynced,
      sourceLabel: sourceLabel ?? this.sourceLabel,
      isInstrumental: isInstrumental ?? this.isInstrumental,
      offsetMs: offsetMs ?? this.offsetMs,
      rawLrc: rawLrc ?? this.rawLrc,
      translatedLines: translatedLines ?? this.translatedLines,
      rawTranslatedLrc: rawTranslatedLrc ?? this.rawTranslatedLrc,
    );
  }
}

/// Pure-Dart parser for standard & multi-timestamp `.lrc` synced lyrics.
abstract final class LrcParser {
  static final RegExp _timeTagRegex = RegExp(
    r'\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]',
  );

  static ParsedLyrics parse(
    String rawContent, {
    String sourceLabel = 'LOCAL LRC',
    int offsetMs = 0,
    String? rawTranslatedLrc,
  }) {
    final trimmed = rawContent.trim();
    if (trimmed.isEmpty) {
      return ParsedLyrics(
        lines: const [],
        isSynced: false,
        sourceLabel: sourceLabel,
        offsetMs: offsetMs,
      );
    }

    final parsedTranslation = rawTranslatedLrc != null &&
            rawTranslatedLrc.trim().isNotEmpty
        ? _parseLinesOnly(rawTranslatedLrc)
        : null;

    final parsedMain = _parseLinesOnly(trimmed);
    return ParsedLyrics(
      lines: parsedMain.lines,
      isSynced: parsedMain.isSynced,
      sourceLabel: sourceLabel,
      offsetMs: offsetMs,
      rawLrc: trimmed,
      translatedLines: parsedTranslation?.lines,
      rawTranslatedLrc: rawTranslatedLrc,
    );
  }

  static ({List<LyricLine> lines, bool isSynced}) _parseLinesOnly(
    String content,
  ) {
    final syncedLines = <LyricLine>[];
    final plainLines = <LyricLine>[];

    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final matches = _timeTagRegex.allMatches(line).toList();
      if (matches.isNotEmpty) {
        final lyricText = line.replaceAll(_timeTagRegex, '').trim();
        for (final match in matches) {
          final minutes = int.parse(match.group(1)!);
          final seconds = int.parse(match.group(2)!);
          final fracRaw = match.group(3) ?? '0';
          final millis = switch (fracRaw.length) {
            1 => int.parse(fracRaw) * 100,
            2 => int.parse(fracRaw) * 10,
            _ => int.parse(fracRaw.substring(0, 3)),
          };
          syncedLines.add(
            LyricLine(
              timestamp: Duration(
                minutes: minutes,
                seconds: seconds,
                milliseconds: millis,
              ),
              text: lyricText.isEmpty ? '• • •' : lyricText,
            ),
          );
        }
      } else if (!line.startsWith('[')) {
        plainLines.add(LyricLine(timestamp: Duration.zero, text: line));
      }
    }

    if (syncedLines.isNotEmpty) {
      syncedLines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      return (lines: List.unmodifiable(syncedLines), isSynced: true);
    }

    return (lines: List.unmodifiable(plainLines), isSynced: false);
  }
}
