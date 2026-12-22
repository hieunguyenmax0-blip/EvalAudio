import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/settings/settings_store.dart';
import 'package:eval_audio/core/sync/lan_sync_server.dart';
import 'package:eval_audio/core/sync/sync_models.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Client engine for 2-way Wi-Fi LAN Sync (Windows <-> Android).
///
/// Supports:
/// - PIN-authenticated handshake & device discovery
/// - UTC Last-Write-Wins bidirectional metadata, favorites, lyrics & resume sync
/// - Streaming lossless audio & 600x600 cover download with size-based dedup
class LanSyncClient {
  LanSyncClient({http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  final http.Client _client;

  Map<String, String> _authHeaders(String pin) => {
        'X-EvalAudio-Pin': pin.trim(),
        'Accept': 'application/json',
      };

  Future<LanSyncPingResult> pingHost(LanSyncPairingTarget target) async {
    final response = await _client
        .get(
          target.endpoint('/api/ping'),
          headers: _authHeaders(target.pin),
        )
        .timeout(const Duration(seconds: 6));

    if (response.statusCode == HttpStatus.unauthorized) {
      throw const FormatException('Invalid pairing PIN');
    }
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Host returned HTTP ${response.statusCode}');
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return LanSyncPingResult(
      deviceName: json['deviceName'] as String? ?? 'EvalAudio Host',
      platform: json['platform'] as String? ?? 'unknown',
      appVersion: json['appVersion'] as String? ?? 'v0.8',
      trackCount: (json['trackCount'] as num?)?.toInt() ?? 0,
      lyricsCount: (json['lyricsCount'] as num?)?.toInt() ?? 0,
    );
  }

  /// Runs full 2-way LAN sync with [target], including per-branch ISO-8601 UTC
  /// merge of `shared_settings.json` when [settingsStore] is provided.
  Future<LanSyncSummary> syncWithHost({
    required LanSyncPairingTarget target,
    required LibraryRepository repository,
    SettingsStore? settingsStore,
    required bool downloadAudioFiles,
    String? overrideSyncDir,
    void Function(LanSyncProgress progress)? onProgress,
  }) async {
    final sw = Stopwatch()..start();
    await repository.initialize();

    onProgress?.call(
      const LanSyncProgress(
        phase: 'CONNECT',
        current: 0,
        total: 1,
        message: 'Fetching library manifest from LAN Host...',
      ),
    );

    final manifestResp = await _client
        .get(
          target.endpoint('/api/manifest'),
          headers: _authHeaders(target.pin),
        )
        .timeout(const Duration(seconds: 15));

    if (manifestResp.statusCode == HttpStatus.unauthorized) {
      throw const FormatException('Invalid pairing PIN');
    }
    if (manifestResp.statusCode != HttpStatus.ok) {
      throw HttpException('Manifest failed: HTTP ${manifestResp.statusCode}');
    }

    final manifest = SyncManifest.fromJson(
      jsonDecode(manifestResp.body) as Map<String, dynamic>,
    );

    final localTracks = await repository.getAllTracks();
    final localByKey = <String, AudioTrack>{
      for (final t in localTracks) buildTrackSyncKey(t): t,
    };

    final syncDirPath =
        overrideSyncDir ?? await repository.getSyncedAudioDirectory();
    final coverDirPath = await repository.getCoverCacheDirectory();

    var metadataMergedFromHost = 0;
    var audioFilesDownloaded = 0;
    var coversDownloaded = 0;
    var skippedExistingFiles = 0;
    var bytesTransferred = 0;

    final tracksToUpsertLocally = <AudioTrack>[];
    final tracksToPushToHost = <SyncTrackPayload>[];

    final totalTracks = manifest.tracks.length;
    for (var i = 0; i < totalTracks; i++) {
      final remote = manifest.tracks[i];
      if (!isTransferableAudioPath(remote.fileName)) continue;

      final existing = localByKey[remote.syncKey];
      if (existing != null) {
        // Track exists locally -> UTC Last-Write-Wins merge.
        var merged = existing;
        var localChanged = false;

        if (remote.updatedAtMs > existing.updatedAtMs) {
          merged = merged.copyWith(
            title: remote.title,
            artist: remote.artist,
            album: remote.album,
            genre: remote.genre,
            isFavorite: remote.isFavorite,
            updatedAtMs: remote.updatedAtMs,
          );
          localChanged = true;
          metadataMergedFromHost++;
        } else if (existing.updatedAtMs > remote.updatedAtMs) {
          tracksToPushToHost.add(SyncTrackPayload.fromTrack(existing));
        }

        // Download cover if local track is missing cover art.
        if (!merged.hasCoverArt && remote.hasCover && coverDirPath != null) {
          final coverPath = await _downloadCover(
            target: target,
            syncKey: remote.syncKey,
            coverDirPath: coverDirPath,
          );
          if (coverPath != null) {
            merged = merged.copyWith(coverArtPath: coverPath);
            localChanged = true;
            coversDownloaded++;
          }
        }

        if (localChanged) {
          tracksToUpsertLocally.add(merged);
          localByKey[remote.syncKey] = merged;
        } else {
          skippedExistingFiles++;
        }
      } else if (downloadAudioFiles && syncDirPath != null) {
        // Track missing locally -> stream lossless audio file & cover art.
        onProgress?.call(
          LanSyncProgress(
            phase: 'TRANSFER',
            current: i + 1,
            total: totalTracks,
            message: 'Downloading ${remote.fileName}...',
            bytesTransferred: bytesTransferred,
          ),
        );

        final targetDir = Directory(syncDirPath);
        if (!targetDir.existsSync()) {
          await targetDir.create(recursive: true);
        }
        final localFilePath = p.join(syncDirPath, remote.fileName);
        final localFile = File(localFilePath);

        final alreadyPresent = localFile.existsSync() &&
            remote.fileSizeBytes != null &&
            localFile.lengthSync() == remote.fileSizeBytes;

        if (!alreadyPresent) {
          final downloadedBytes = await _streamDownloadToFile(
            uri: target.endpoint('/api/media/track', {'key': remote.syncKey}),
            pin: target.pin,
            destination: localFile,
          );
          bytesTransferred += downloadedBytes;
          audioFilesDownloaded++;
        } else {
          skippedExistingFiles++;
        }

        String? coverPath;
        if (remote.hasCover && coverDirPath != null) {
          coverPath = await _downloadCover(
            target: target,
            syncKey: remote.syncKey,
            coverDirPath: coverDirPath,
          );
          if (coverPath != null) coversDownloaded++;
        }

        final normalized = p.normalize(localFilePath);
        final newTrack = AudioTrack(
          id: normalized,
          path: normalized,
          title: remote.title,
          artist: remote.artist,
          album: remote.album,
          extension: remote.extension,
          duration: remote.durationMs != null
              ? Duration(milliseconds: remote.durationMs!)
              : null,
          coverArtPath: coverPath,
          genre: remote.genre,
          sampleRateHz: remote.sampleRateHz,
          bitrateBps: remote.bitrateBps,
          trackNumber: remote.trackNumber,
          isFavorite: remote.isFavorite,
          updatedAtMs: remote.updatedAtMs,
        );
        tracksToUpsertLocally.add(newTrack);
        localByKey[remote.syncKey] = newTrack;
        metadataMergedFromHost++;
      }
    }

    if (tracksToUpsertLocally.isNotEmpty) {
      await repository.upsertTracks(tracksToUpsertLocally);
    }

    // Merge synced lyrics (.lrc + offsetMs + translations) via UTC LWW.
    onProgress?.call(
      LanSyncProgress(
        phase: 'LYRICS',
        current: totalTracks,
        total: totalTracks == 0 ? 1 : totalTracks,
        message: 'Merging synced lyrics & timestamps...',
        bytesTransferred: bytesTransferred,
      ),
    );

    var lyricsSynced = 0;
    final lyricsToPush = <SyncLyricsPayload>[];
    final remoteLyricsByKey = <String, SyncLyricsPayload>{
      for (final l in manifest.lyrics) l.syncKey: l,
    };

    for (final remoteLyric in manifest.lyrics) {
      final localTrack = localByKey[remoteLyric.syncKey];
      if (localTrack == null) continue;
      final existing = await repository.getCachedLyrics(localTrack.id);
      if (existing == null || remoteLyric.updatedAtMs > existing.updatedAtMs) {
        await repository.saveCachedLyrics(
          trackId: localTrack.id,
          rawLrc: remoteLyric.rawLrc,
          sourceLabel: remoteLyric.sourceLabel,
          isSynced: remoteLyric.isSynced,
          isInstrumental: remoteLyric.isInstrumental,
          offsetMs: remoteLyric.offsetMs,
          translatedLrc: remoteLyric.translatedLrc,
          updatedAtMs: remoteLyric.updatedAtMs,
        );
        lyricsSynced++;
      }
    }

    // Check if local device has newer lyrics to push back to host.
    final allLocalLyrics = await repository.getAllCachedLyrics();
    final idToKey = <String, String>{
      for (final entry in localByKey.entries) entry.value.id: entry.key,
    };
    for (final localLyric in allLocalLyrics) {
      final key = idToKey[localLyric.trackId];
      if (key == null) continue;
      final remote = remoteLyricsByKey[key];
      if (remote == null || localLyric.updatedAtMs > remote.updatedAtMs) {
        lyricsToPush.add(SyncLyricsPayload.fromRecord(localLyric, syncKey: key));
      }
    }

    // Resume playback position merge (UTC LWW).
    var resumeApplied = false;
    final localResume = await _readLocalResumeState(repository);
    SyncResumeState? resumeToPush;
    final remoteResume = manifest.resumeState;

    if (remoteResume != null && remoteResume.trackSyncKey.isNotEmpty) {
      if (localResume == null ||
          remoteResume.updatedAtMs > localResume.updatedAtMs) {
        await repository.setSetting(
          kResumeTrackKeySetting,
          remoteResume.trackSyncKey,
        );
        await repository.setSetting(
          kResumePositionMsSetting,
          remoteResume.positionMs.toString(),
        );
        await repository.setSetting(
          kResumeUpdatedAtMsSetting,
          remoteResume.updatedAtMs.toString(),
        );
        resumeApplied = true;
      } else if (localResume.updatedAtMs > remoteResume.updatedAtMs) {
        resumeToPush = localResume;
      }
    } else if (localResume != null && localResume.trackSyncKey.isNotEmpty) {
      resumeToPush = localResume;
    }

    // Per-branch ISO-8601 UTC merge for `shared_settings.json` (never touches
    // `local_settings.json` hardware preferences!).
    var settingsBranchesMerged = 0;
    SharedSettingsDoc? sharedSettingsToPush;
    if (settingsStore != null) {
      final localShared = await settingsStore.loadShared();
      final remoteShared = manifest.sharedSettings;
      if (remoteShared != null) {
        final mergedRes = localShared.mergeWith(remoteShared);
        if (mergedRes.branchesFromRemote > 0) {
          await settingsStore.saveShared(mergedRes.merged);
          settingsBranchesMerged += mergedRes.branchesFromRemote;
        }
        if (mergedRes.branchesNewerLocally > 0) {
          sharedSettingsToPush = mergedRes.merged;
        }
      } else {
        sharedSettingsToPush = localShared;
      }
    }

    // Push newer local edits, lyrics, shared settings & resume back to Host.
    var metadataPushedToHost = 0;
    if (tracksToPushToHost.isNotEmpty ||
        lyricsToPush.isNotEmpty ||
        resumeToPush != null ||
        sharedSettingsToPush != null) {
      onProgress?.call(
        LanSyncProgress(
          phase: 'PUSH',
          current: totalTracks,
          total: totalTracks == 0 ? 1 : totalTracks,
          message: 'Pushing newer local edits & shared settings to host...',
          bytesTransferred: bytesTransferred,
        ),
      );

      final pushResp = await _client
          .post(
            target.endpoint('/api/sync/metadata'),
            headers: {
              ..._authHeaders(target.pin),
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'tracks':
                  tracksToPushToHost.map((t) => t.toJson()).toList(growable: false),
              'lyrics':
                  lyricsToPush.map((l) => l.toJson()).toList(growable: false),
              'resumeState': resumeToPush?.toJson(),
              'sharedSettings': sharedSettingsToPush?.toJson(),
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (pushResp.statusCode == HttpStatus.ok) {
        final pushJson = jsonDecode(pushResp.body) as Map<String, dynamic>;
        metadataPushedToHost =
            (pushJson['mergedTracks'] as num?)?.toInt() ?? 0;
        lyricsSynced += (pushJson['mergedLyrics'] as num?)?.toInt() ?? 0;
        settingsBranchesMerged +=
            (pushJson['mergedSettingsBranches'] as num?)?.toInt() ?? 0;
      }
    }

    sw.stop();
    onProgress?.call(
      LanSyncProgress(
        phase: 'DONE',
        current: 1,
        total: 1,
        message: 'LAN Sync complete!',
        bytesTransferred: bytesTransferred,
      ),
    );

    return LanSyncSummary(
      hostDeviceName: manifest.deviceName,
      metadataMergedFromHost: metadataMergedFromHost,
      metadataPushedToHost: metadataPushedToHost,
      lyricsSynced: lyricsSynced,
      audioFilesDownloaded: audioFilesDownloaded,
      coversDownloaded: coversDownloaded,
      skippedExistingFiles: skippedExistingFiles,
      blockedVideoCount: manifest.blockedVideoCount,
      resumeApplied: resumeApplied,
      settingsBranchesMerged: settingsBranchesMerged,
      elapsedMs: sw.elapsedMilliseconds,
    );
  }

  Future<int> _streamDownloadToFile({
    required Uri uri,
    required String pin,
    required File destination,
  }) async {
    final ioClient = HttpClient();
    try {
      final request = await ioClient.getUrl(uri);
      request.headers.set('X-EvalAudio-Pin', pin.trim());
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Track download failed: HTTP ${response.statusCode}');
      }

      final tempFile = File('${destination.path}.part');
      final sink = tempFile.openWrite();
      var totalBytes = 0;
      try {
        await for (final chunk in response) {
          totalBytes += chunk.length;
          sink.add(chunk);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (destination.existsSync()) {
        await destination.delete();
      }
      await tempFile.rename(destination.path);
      return totalBytes;
    } finally {
      ioClient.close();
    }
  }

  Future<String?> _downloadCover({
    required LanSyncPairingTarget target,
    required String syncKey,
    required String coverDirPath,
  }) async {
    try {
      final resp = await _client
          .get(
            target.endpoint('/api/media/cover', {'key': syncKey}),
            headers: _authHeaders(target.pin),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != HttpStatus.ok || resp.bodyBytes.isEmpty) {
        return null;
      }

      final dir = Directory(coverDirPath);
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }

      final contentType = resp.headers['content-type'] ?? '';
      final ext = contentType.contains('png') ? 'png' : 'jpg';
      final hash = sha1.convert(resp.bodyBytes).toString();
      final file = File(p.join(coverDirPath, 'sync_$hash.$ext'));
      if (!file.existsSync()) {
        await file.writeAsBytes(resp.bodyBytes, flush: true);
      }
      return file.path;
    } catch (_) {
      return null;
    }
  }

  Future<SyncResumeState?> _readLocalResumeState(
    LibraryRepository repository,
  ) async {
    final key = await repository.getSetting(kResumeTrackKeySetting);
    if (key == null || key.isEmpty) return null;
    final posRaw = await repository.getSetting(kResumePositionMsSetting);
    final updatedRaw = await repository.getSetting(kResumeUpdatedAtMsSetting);
    return SyncResumeState(
      trackSyncKey: key,
      positionMs: int.tryParse(posRaw ?? '') ?? 0,
      updatedAtMs: int.tryParse(updatedRaw ?? '') ?? 0,
    );
  }

  void dispose() {
    _client.close();
  }
}
