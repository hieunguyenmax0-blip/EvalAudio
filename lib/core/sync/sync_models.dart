import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/library/local_scanner.dart';
import 'package:eval_audio/core/settings/settings_store.dart';
import 'package:path/path.dart' as p;

const int kDefaultLanSyncPort = 48731;

/// Raw heavy video containers explicitly blocked from LAN audio sync transfer
/// so large unsplit videos are never pushed to mobile storage.
const Set<String> kBlockedVideoSyncExtensions = {
  'mp4',
  'mkv',
  'webm',
  'mov',
  'avi',
  'm4v',
  'ts',
  'flv',
  'wmv',
};

/// Returns true only for supported local audio formats (never raw videos).
bool isTransferableAudioPath(String filePath) {
  final ext = p.extension(filePath).replaceFirst('.', '').toLowerCase();
  if (ext.isEmpty) return false;
  if (kBlockedVideoSyncExtensions.contains(ext)) return false;
  return kSupportedAudioExtensions.contains(ext);
}

/// Cross-platform canonical key matching tracks between Windows & Android paths.
String buildTrackSyncKey(AudioTrack track) {
  final fileName = p.basename(track.path).trim().toLowerCase();
  if (fileName.isNotEmpty) return fileName;
  return '${track.artist.trim().toLowerCase()}__${track.title.trim().toLowerCase()}';
}

/// Sanitized filename safe for both Windows & Android filesystems.
String sanitizeSyncFileName(String rawName) {
  final base = p.basename(rawName).trim();
  final cleaned = base.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
  return cleaned.isEmpty ? 'synced_track.flac' : cleaned;
}

class SyncTrackPayload {
  const SyncTrackPayload({
    required this.syncKey,
    required this.fileName,
    required this.title,
    required this.artist,
    required this.album,
    required this.extension,
    this.genre,
    this.durationMs,
    this.sampleRateHz,
    this.bitrateBps,
    this.trackNumber,
    required this.isFavorite,
    required this.updatedAtMs,
    this.fileSizeBytes,
    required this.hasCover,
  });

  factory SyncTrackPayload.fromTrack(AudioTrack track) {
    int? sizeBytes;
    if (!track.isRemoteStream) {
      try {
        final f = File(track.path);
        if (f.existsSync()) {
          sizeBytes = f.lengthSync();
        }
      } catch (_) {}
    }

    var hasCover = false;
    if (track.coverArtPath != null &&
        track.coverArtPath!.isNotEmpty &&
        !track.isRemoteCoverArt) {
      try {
        hasCover = File(track.coverArtPath!).existsSync();
      } catch (_) {}
    }

    return SyncTrackPayload(
      syncKey: buildTrackSyncKey(track),
      fileName: sanitizeSyncFileName(p.basename(track.path)),
      title: track.title,
      artist: track.artist,
      album: track.album,
      extension: track.extension,
      genre: track.genre,
      durationMs: track.duration?.inMilliseconds,
      sampleRateHz: track.sampleRateHz,
      bitrateBps: track.bitrateBps,
      trackNumber: track.trackNumber,
      isFavorite: track.isFavorite,
      updatedAtMs: track.updatedAtMs,
      fileSizeBytes: sizeBytes,
      hasCover: hasCover,
    );
  }

  factory SyncTrackPayload.fromJson(Map<String, dynamic> json) {
    return SyncTrackPayload(
      syncKey: (json['syncKey'] as String? ?? '').toLowerCase(),
      fileName: sanitizeSyncFileName(json['fileName'] as String? ?? ''),
      title: json['title'] as String? ?? 'Unknown Track',
      artist: json['artist'] as String? ?? 'Unknown Artist',
      album: json['album'] as String? ?? 'Single / Local',
      extension: json['extension'] as String? ?? 'AUDIO',
      genre: json['genre'] as String?,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      sampleRateHz: (json['sampleRateHz'] as num?)?.toInt(),
      bitrateBps: (json['bitrateBps'] as num?)?.toInt(),
      trackNumber: (json['trackNumber'] as num?)?.toInt(),
      isFavorite: json['isFavorite'] == true,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
      hasCover: json['hasCover'] == true,
    );
  }

  final String syncKey;
  final String fileName;
  final String title;
  final String artist;
  final String album;
  final String extension;
  final String? genre;
  final int? durationMs;
  final int? sampleRateHz;
  final int? bitrateBps;
  final int? trackNumber;
  final bool isFavorite;
  final int updatedAtMs;
  final int? fileSizeBytes;
  final bool hasCover;

  Map<String, dynamic> toJson() => {
        'syncKey': syncKey,
        'fileName': fileName,
        'title': title,
        'artist': artist,
        'album': album,
        'extension': extension,
        'genre': genre,
        'durationMs': durationMs,
        'sampleRateHz': sampleRateHz,
        'bitrateBps': bitrateBps,
        'trackNumber': trackNumber,
        'isFavorite': isFavorite,
        'updatedAtMs': updatedAtMs,
        'fileSizeBytes': fileSizeBytes,
        'hasCover': hasCover,
      };
}

class SyncLyricsPayload {
  const SyncLyricsPayload({
    required this.syncKey,
    required this.rawLrc,
    required this.sourceLabel,
    required this.isSynced,
    required this.isInstrumental,
    required this.offsetMs,
    this.translatedLrc,
    required this.updatedAtMs,
  });

  factory SyncLyricsPayload.fromRecord(
    CachedLyricsRecord record, {
    required String syncKey,
  }) {
    return SyncLyricsPayload(
      syncKey: syncKey,
      rawLrc: record.rawLrc,
      sourceLabel: record.sourceLabel,
      isSynced: record.isSynced,
      isInstrumental: record.isInstrumental,
      offsetMs: record.offsetMs,
      translatedLrc: record.translatedLrc,
      updatedAtMs: record.updatedAtMs,
    );
  }

  factory SyncLyricsPayload.fromJson(Map<String, dynamic> json) {
    return SyncLyricsPayload(
      syncKey: (json['syncKey'] as String? ?? '').toLowerCase(),
      rawLrc: json['rawLrc'] as String? ?? '',
      sourceLabel: json['sourceLabel'] as String? ?? 'LAN SYNC',
      isSynced: json['isSynced'] == true,
      isInstrumental: json['isInstrumental'] == true,
      offsetMs: (json['offsetMs'] as num?)?.toInt() ?? 0,
      translatedLrc: json['translatedLrc'] as String?,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  final String syncKey;
  final String rawLrc;
  final String sourceLabel;
  final bool isSynced;
  final bool isInstrumental;
  final int offsetMs;
  final String? translatedLrc;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => {
        'syncKey': syncKey,
        'rawLrc': rawLrc,
        'sourceLabel': sourceLabel,
        'isSynced': isSynced,
        'isInstrumental': isInstrumental,
        'offsetMs': offsetMs,
        'translatedLrc': translatedLrc,
        'updatedAtMs': updatedAtMs,
      };
}

class SyncResumeState {
  const SyncResumeState({
    required this.trackSyncKey,
    required this.positionMs,
    required this.updatedAtMs,
  });

  factory SyncResumeState.fromJson(Map<String, dynamic> json) {
    return SyncResumeState(
      trackSyncKey: (json['trackSyncKey'] as String? ?? '').toLowerCase(),
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  final String trackSyncKey;
  final int positionMs;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => {
        'trackSyncKey': trackSyncKey,
        'positionMs': positionMs,
        'updatedAtMs': updatedAtMs,
      };
}

class SyncManifest {
  const SyncManifest({
    required this.deviceName,
    required this.platform,
    required this.appVersion,
    required this.generatedAtMs,
    required this.tracks,
    required this.lyrics,
    required this.blockedVideoCount,
    this.resumeState,
    this.sharedSettings,
  });

  factory SyncManifest.fromJson(Map<String, dynamic> json) {
    final rawTracks = (json['tracks'] as List<dynamic>? ?? const []);
    final rawLyrics = (json['lyrics'] as List<dynamic>? ?? const []);
    final rawResume = json['resumeState'];
    final rawShared = json['sharedSettings'];

    return SyncManifest(
      deviceName: json['deviceName'] as String? ?? 'EvalAudio Host',
      platform: json['platform'] as String? ?? 'unknown',
      appVersion: json['appVersion'] as String? ?? 'v0.95',
      generatedAtMs: (json['generatedAtMs'] as num?)?.toInt() ?? 0,
      tracks: rawTracks
          .whereType<Map<String, dynamic>>()
          .map(SyncTrackPayload.fromJson)
          .toList(growable: false),
      lyrics: rawLyrics
          .whereType<Map<String, dynamic>>()
          .map(SyncLyricsPayload.fromJson)
          .toList(growable: false),
      blockedVideoCount: (json['blockedVideoCount'] as num?)?.toInt() ?? 0,
      resumeState: rawResume is Map<String, dynamic>
          ? SyncResumeState.fromJson(rawResume)
          : null,
      sharedSettings: rawShared is Map<String, dynamic>
          ? SharedSettingsDoc.fromJson(rawShared)
          : null,
    );
  }

  final String deviceName;
  final String platform;
  final String appVersion;
  final int generatedAtMs;
  final List<SyncTrackPayload> tracks;
  final List<SyncLyricsPayload> lyrics;
  final int blockedVideoCount;
  final SyncResumeState? resumeState;
  final SharedSettingsDoc? sharedSettings;

  Map<String, dynamic> toJson() => {
        'deviceName': deviceName,
        'platform': platform,
        'appVersion': appVersion,
        'generatedAtMs': generatedAtMs,
        'tracks': tracks.map((t) => t.toJson()).toList(growable: false),
        'lyrics': lyrics.map((l) => l.toJson()).toList(growable: false),
        'blockedVideoCount': blockedVideoCount,
        'resumeState': resumeState?.toJson(),
        'sharedSettings': sharedSettings?.toJson(),
      };
}

class LanSyncHostInfo {
  const LanSyncHostInfo({
    required this.addresses,
    required this.port,
    required this.pin,
    required this.deviceName,
  });

  final List<String> addresses;
  final int port;
  final String pin;
  final String deviceName;

  String get primaryAddress =>
      addresses.isNotEmpty ? addresses.first : '127.0.0.1';

  String get pairingUri =>
      'evalaudio://sync?host=$primaryAddress&port=$port&pin=$pin';
}

class LanSyncPairingTarget {
  const LanSyncPairingTarget({
    required this.host,
    required this.port,
    required this.pin,
  });

  /// Parses `evalaudio://sync?host=192.168.1.5&port=48731&pin=123456`
  /// or falls back to `host:port` / `host`.
  static LanSyncPairingTarget? tryParse(
    String rawInput, {
    int fallbackPort = kDefaultLanSyncPort,
    String fallbackPin = '',
  }) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('evalaudio://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null) return null;
      final host = uri.queryParameters['host']?.trim() ?? '';
      final port =
          int.tryParse(uri.queryParameters['port'] ?? '') ?? fallbackPort;
      final pin = uri.queryParameters['pin']?.trim() ?? fallbackPin;
      if (host.isEmpty) return null;
      return LanSyncPairingTarget(host: host, port: port, pin: pin);
    }

    if (trimmed.contains(':')) {
      final parts = trimmed.split(':');
      final host = parts.first.trim();
      final port = int.tryParse(parts.last.trim()) ?? fallbackPort;
      if (host.isEmpty) return null;
      return LanSyncPairingTarget(host: host, port: port, pin: fallbackPin);
    }

    return LanSyncPairingTarget(
      host: trimmed,
      port: fallbackPort,
      pin: fallbackPin,
    );
  }

  final String host;
  final int port;
  final String pin;

  Uri endpoint(String path, [Map<String, String>? query]) {
    return Uri(
      scheme: 'http',
      host: host,
      port: port,
      path: path,
      queryParameters: query,
    );
  }
}

class LanSyncPingResult {
  const LanSyncPingResult({
    required this.deviceName,
    required this.platform,
    required this.appVersion,
    required this.trackCount,
    required this.lyricsCount,
  });

  final String deviceName;
  final String platform;
  final String appVersion;
  final int trackCount;
  final int lyricsCount;
}

class LanSyncProgress {
  const LanSyncProgress({
    required this.phase,
    required this.current,
    required this.total,
    required this.message,
    this.bytesTransferred = 0,
  });

  final String phase;
  final int current;
  final int total;
  final String message;
  final int bytesTransferred;

  double get fraction => total <= 0 ? 0.0 : (current / total).clamp(0.0, 1.0);
}

class LanSyncSummary {
  const LanSyncSummary({
    required this.hostDeviceName,
    required this.metadataMergedFromHost,
    required this.metadataPushedToHost,
    required this.lyricsSynced,
    required this.audioFilesDownloaded,
    required this.coversDownloaded,
    required this.skippedExistingFiles,
    required this.blockedVideoCount,
    required this.resumeApplied,
    this.settingsBranchesMerged = 0,
    required this.elapsedMs,
  });

  final String hostDeviceName;
  final int metadataMergedFromHost;
  final int metadataPushedToHost;
  final int lyricsSynced;
  final int audioFilesDownloaded;
  final int coversDownloaded;
  final int skippedExistingFiles;
  final int blockedVideoCount;
  final bool resumeApplied;
  final int settingsBranchesMerged;
  final int elapsedMs;
}
