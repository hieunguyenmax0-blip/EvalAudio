/// Offline heuristic cleaner for noisy downloaded audio filenames & folders.
abstract final class FilenameCleaner {
  static final List<RegExp> _junkPatterns = [
    // Bracketed/parenthesized download & YouTube tags: [Official MV], (Lyrics), (320kbps), etc.
    RegExp(
      r'[\(\[\{]\s*(official\s*(music\s*)?(video|mv|audio|lyric(s)?)|lyric(s)?\s*video|audio\s*only|hd|4k|hq|hi-?res|flac|lossless|320\s*kbps|256\s*kbps|128\s*kbps|full\s*album|live|remastered(\s*\d{4})?|visualizer|mv|audio)\s*[\)\]\}]',
      caseSensitive: false,
    ),
    // Trailing 11-char video IDs in brackets like [dQw4w9WgXcQ]
    RegExp(r'\s*\[[A-Za-z0-9_-]{11}\]\s*$'),
    // Trailing bitrate / source tokens like " - 320kbps" or " | Official Channel"
    RegExp(r'\s*\|\s*[^|]+$'),
    RegExp(r'\s*[-–]\s*(official\s*(mv|video|audio)|320\s*kbps|flac)\s*$',
        caseSensitive: false),
  ];

  static final RegExp _leadingTrackNumber = RegExp(r'^\s*\d{1,3}\s*[\.\-\)\]]\s+');
  static final RegExp _multiSpace = RegExp(r'\s{2,}');

  static const Set<String> _genericFolderNames = {
    'downloads',
    'download',
    'desktop',
    'documents',
    'music',
    'temp',
    'tmp',
    'new folder',
    'audio',
    'songs',
    'files',
    'eval_downloads',
  };

  /// Strips noisy download markers, underscores, and leading track indices.
  static String cleanTitleOrName(String raw) {
    var result = raw.replaceAll('_', ' ').trim();
    for (final pattern in _junkPatterns) {
      result = result.replaceAll(pattern, ' ');
    }
    result = result.replaceFirst(_leadingTrackNumber, '');
    result = result.replaceAll(_multiSpace, ' ').trim();
    // Remove dangling dashes at start/end.
    result = result.replaceAll(RegExp(r'^[\-\–\—\s]+|[\-\–\—\s]+$'), '').trim();
    return result.isEmpty ? raw.trim() : result;
  }

  /// Parses a cleaned filename into `(artist, title)` when a separator exists.
  static ({String artist, String title}) parseArtistAndTitle(String rawBaseName) {
    final cleaned = cleanTitleOrName(rawBaseName);

    for (final sep in const [' - ', ' – ', ' — ']) {
      final idx = cleaned.indexOf(sep);
      if (idx > 0 && idx + sep.length < cleaned.length) {
        final left = cleaned.substring(0, idx).trim();
        final right = cleaned.substring(idx + sep.length).trim();
        if (left.isNotEmpty && right.isNotEmpty) {
          return (artist: left, title: right);
        }
      }
    }

    return (artist: 'Unknown Artist', title: cleaned);
  }

  /// Replaces OS/generic download folders (e.g. `Downloads`) with a clean label.
  static String cleanAlbumFromFolder(String folderName) {
    final trimmed = folderName.trim();
    if (trimmed.isEmpty ||
        _genericFolderNames.contains(trimmed.toLowerCase())) {
      return 'Single / Local';
    }
    return trimmed;
  }
}
