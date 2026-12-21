import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:path/path.dart' as p;

/// Technical audio parameters reported by the decoder / container.
class AudioTechSpecs {
  const AudioTechSpecs({
    this.codec,
    this.sampleFormat,
    this.sampleRateHz,
    this.bitrateBps,
    this.channels,
  });

  final String? codec;
  final String? sampleFormat;
  final int? sampleRateHz;
  final double? bitrateBps;
  final String? channels;

  bool get isHiRes {
    final sr = sampleRateHz ?? 0;
    final fmt = (sampleFormat ?? '').toLowerCase();
    final isHighBitDepth =
        fmt.contains('24') || fmt.contains('32') || fmt.contains('float');
    return sr > 48000 || isHighBitDepth;
  }

  String get formattedSampleRate {
    final sr = sampleRateHz;
    if (sr == null || sr <= 0) return '-- KHZ';
    final khz = sr / 1000.0;
    final text = khz == khz.roundToDouble()
        ? khz.toStringAsFixed(0)
        : khz.toStringAsFixed(1);
    return '$text KHZ';
  }

  String get formattedBitrate {
    final bps = bitrateBps;
    if (bps == null || bps <= 0) return '-- KBPS';
    return '${(bps / 1000).round()} KBPS';
  }

  String get formattedBitDepth {
    final fmt = (sampleFormat ?? '').toLowerCase();
    if (fmt.contains('32') || fmt.contains('float')) return '32-BIT';
    if (fmt.contains('24')) return '24-BIT';
    if (fmt.contains('16') || fmt.contains('s16')) return '16-BIT';
    return fmt.isEmpty ? '-- BIT' : fmt.toUpperCase();
  }

  String get formattedCodec => (codec ?? '--').toUpperCase();

  String get formattedChannels => (channels ?? 'STEREO').toUpperCase();

  AudioTechSpecs copyWith({
    String? codec,
    String? sampleFormat,
    int? sampleRateHz,
    double? bitrateBps,
    String? channels,
  }) {
    return AudioTechSpecs(
      codec: codec ?? this.codec,
      sampleFormat: sampleFormat ?? this.sampleFormat,
      sampleRateHz: sampleRateHz ?? this.sampleRateHz,
      bitrateBps: bitrateBps ?? this.bitrateBps,
      channels: channels ?? this.channels,
    );
  }
}

/// Immutable representation of an audio track in EvalAudio.
class AudioTrack {
  const AudioTrack({
    required this.id,
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.extension,
    this.duration,
    this.coverArtPath,
    this.genre,
    this.sampleRateHz,
    this.bitrateBps,
    this.trackNumber,
    this.fileModifiedMs,
    this.isFavorite = false,
    this.updatedAtMs = 0,
  });

  final String id;
  final String path;
  final String title;
  final String artist;
  final String album;
  final String extension;
  final Duration? duration;
  final String? coverArtPath;
  final String? genre;
  final int? sampleRateHz;
  final int? bitrateBps;
  final int? trackNumber;
  final int? fileModifiedMs;
  final bool isFavorite;
  final int updatedAtMs;

  /// Normalizes local file/folder paths across Windows & Android, stripping
  /// Win32 extended-length prefixes (`\\?\` and `\\?\UNC\`) returned by
  /// `desktop_drop` or Windows Shell that `libmpv` cannot open directly.
  static String normalizeLocalPath(String rawPath) {
    var cleaned = rawPath.trim();
    if (cleaned.startsWith('http://') || cleaned.startsWith('https://')) {
      return cleaned;
    }
    if (cleaned.startsWith('file://')) {
      final parsed = Uri.tryParse(cleaned);
      if (parsed != null) {
        try {
          cleaned = parsed.toFilePath();
        } catch (_) {}
      }
    }
    if (cleaned.startsWith(r'\\?\UNC\')) {
      cleaned = r'\\' + cleaned.substring(8);
    } else if (cleaned.startsWith(r'\\?\')) {
      cleaned = cleaned.substring(4);
    }
    return p.normalize(cleaned);
  }

  /// Folds Vietnamese tones & common Latin diacritics to lowercase ASCII so
  /// search queries like `"nguoi ay"` or `"chopin etude"` match accurately.
  static String foldForSearch(String input) {
    final lower = input.toLowerCase();
    final buffer = StringBuffer();
    for (var i = 0; i < lower.length; i++) {
      final ch = lower[i];
      buffer.write(_diacriticMap[ch] ?? ch);
    }
    return buffer.toString();
  }

  static const Map<String, String> _diacriticMap = {
    'à': 'a', 'á': 'a', 'ả': 'a', 'ã': 'a', 'ạ': 'a',
    'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ẳ': 'a', 'ẵ': 'a', 'ặ': 'a',
    'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ẩ': 'a', 'ẫ': 'a', 'ậ': 'a',
    'ä': 'a', 'å': 'a',
    'đ': 'd',
    'è': 'e', 'é': 'e', 'ẻ': 'e', 'ẽ': 'e', 'ẹ': 'e',
    'ê': 'e', 'ề': 'e', 'ế': 'e', 'ể': 'e', 'ễ': 'e', 'ệ': 'e',
    'ë': 'e',
    'ì': 'i', 'í': 'i', 'ỉ': 'i', 'ĩ': 'i', 'ị': 'i', 'î': 'i', 'ï': 'i',
    'ò': 'o', 'ó': 'o', 'ỏ': 'o', 'õ': 'o', 'ọ': 'o',
    'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ổ': 'o', 'ỗ': 'o', 'ộ': 'o',
    'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ở': 'o', 'ỡ': 'o', 'ợ': 'o',
    'ö': 'o', 'ø': 'o',
    'ù': 'u', 'ú': 'u', 'ủ': 'u', 'ũ': 'u', 'ụ': 'u',
    'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ử': 'u', 'ữ': 'u', 'ự': 'u',
    'ü': 'u', 'û': 'u',
    'ỳ': 'y', 'ý': 'y', 'ỷ': 'y', 'ỹ': 'y', 'ỵ': 'y', 'ÿ': 'y',
    'ñ': 'n', 'ç': 'c',
  };

  /// Builds a clean fallback [AudioTrack] from a local file path when tags
  /// are absent or unreadable, stripping common download filename junk.
  factory AudioTrack.fromFilePath(String filePath) {
    final normalized = normalizeLocalPath(filePath);
    final ext = p.extension(normalized).replaceFirst('.', '').toUpperCase();
    final rawName = p.basenameWithoutExtension(normalized);
    final parentDir = p.basename(p.dirname(normalized));

    final parsed = FilenameCleaner.parseArtistAndTitle(rawName);
    final cleanedAlbum = FilenameCleaner.cleanAlbumFromFolder(parentDir);

    return AudioTrack(
      id: normalized,
      path: normalized,
      title: parsed.title.isEmpty ? rawName : parsed.title,
      artist: parsed.artist,
      album: cleanedAlbum,
      extension: ext.isEmpty ? 'AUDIO' : ext,
    );
  }

  /// Creates a streamable remote [AudioTrack] (e.g. Free FLAC Radio or
  /// Internet Archive / Audius catalog track).
  factory AudioTrack.fromStreamUrl({
    required String id,
    required String url,
    required String title,
    required String artist,
    required String album,
    required String formatLabel,
    String? genre,
    String? artworkUrl,
    Duration? duration,
  }) {
    return AudioTrack(
      id: id,
      path: url,
      title: title,
      artist: artist,
      album: album,
      extension: formatLabel.toUpperCase(),
      genre: genre,
      coverArtPath: artworkUrl,
      duration: duration,
    );
  }

  bool get isRemoteStream =>
      path.startsWith('http://') || path.startsWith('https://');

  bool get isRemoteCoverArt =>
      (coverArtPath?.startsWith('http://') ?? false) ||
      (coverArtPath?.startsWith('https://') ?? false);

  bool get isLossless => const {
        'FLAC',
        'WAV',
        'ALAC',
        'AIFF',
        'AIF',
        'DSF',
        'DFF',
      }.contains(extension.toUpperCase());

  bool get hasCoverArt => coverArtPath != null && coverArtPath!.isNotEmpty;

  String get formattedDuration {
    final d = duration;
    if (d == null || d.inSeconds <= 0) return '--:--';
    final totalSeconds = d.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) return '$hours:$mm:$ss';
    return '$mm:$ss';
  }

  bool matchesQuery(String rawQuery) {
    final foldedQuery = foldForSearch(rawQuery).trim();
    if (foldedQuery.isEmpty) return true;

    final tokens = foldedQuery
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return true;

    final haystack = foldForSearch(
      '$title $artist $album ${genre ?? ''} $extension ${p.basenameWithoutExtension(path)}',
    );
    return tokens.every(haystack.contains);
  }

  AudioTrack copyWith({
    String? id,
    String? path,
    String? title,
    String? artist,
    String? album,
    String? extension,
    Duration? duration,
    String? coverArtPath,
    bool clearCoverArt = false,
    String? genre,
    int? sampleRateHz,
    int? bitrateBps,
    int? trackNumber,
    int? fileModifiedMs,
    bool? isFavorite,
    int? updatedAtMs,
  }) {
    return AudioTrack(
      id: id ?? this.id,
      path: path ?? this.path,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      extension: extension ?? this.extension,
      duration: duration ?? this.duration,
      coverArtPath: clearCoverArt ? null : (coverArtPath ?? this.coverArtPath),
      genre: genre ?? this.genre,
      sampleRateHz: sampleRateHz ?? this.sampleRateHz,
      bitrateBps: bitrateBps ?? this.bitrateBps,
      trackNumber: trackNumber ?? this.trackNumber,
      fileModifiedMs: fileModifiedMs ?? this.fileModifiedMs,
      isFavorite: isFavorite ?? this.isFavorite,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is AudioTrack && other.id == id);

  @override
  int get hashCode => id.hashCode;
}
