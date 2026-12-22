import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/settings/settings_store.dart';
import 'package:eval_audio/core/sync/sync_models.dart';
import 'package:path/path.dart' as p;

const String kResumeTrackKeySetting = 'sync_resume_track_key';
const String kResumePositionMsSetting = 'sync_resume_position_ms';
const String kResumeUpdatedAtMsSetting = 'sync_resume_updated_at_ms';

/// Lightweight zero-dependency Dart `HttpServer` powering Windows <-> Android
/// Wi-Fi LAN Sync with PIN pairing, UTC Last-Write-Wins metadata/lyrics merge,
/// lossless audio streaming, and raw video upload/transfer blocking.
class LanSyncServer {
  LanSyncServer({
    required LibraryRepository repository,
    SettingsStore? settingsStore,
    this.onHostDataChanged,
  })  : _repository = repository,
        _settingsStore = settingsStore;

  final LibraryRepository _repository;
  final SettingsStore? _settingsStore;
  final Future<void> Function()? onHostDataChanged;

  HttpServer? _server;
  LanSyncHostInfo? _hostInfo;
  String? _lastActivity;

  bool get isRunning => _server != null;
  LanSyncHostInfo? get hostInfo => _hostInfo;
  String? get lastActivity => _lastActivity;

  /// Starts the LAN Sync HTTP server on [port] (falls back to ephemeral port
  /// if [port] is already in use) and discovers local LAN IPv4 addresses.
  Future<LanSyncHostInfo> start({
    int port = kDefaultLanSyncPort,
    String? customPin,
    InternetAddress? bindAddress,
  }) async {
    if (_server != null && _hostInfo != null) {
      return _hostInfo!;
    }

    final pin = (customPin != null && customPin.trim().isNotEmpty)
        ? customPin.trim()
        : _generateSixDigitPin();

    final address = bindAddress ?? InternetAddress.anyIPv4;
    HttpServer server;
    try {
      server = await HttpServer.bind(address, port, shared: false);
    } on SocketException {
      server = await HttpServer.bind(address, 0, shared: false);
    }

    _server = server;
    final addresses = bindAddress == InternetAddress.loopbackIPv4
        ? const ['127.0.0.1']
        : await discoverLanIpv4Addresses();
    final deviceName = Platform.localHostname.trim().isEmpty
        ? 'EvalAudio-${Platform.operatingSystem.toUpperCase()}'
        : Platform.localHostname.trim();

    _hostInfo = LanSyncHostInfo(
      addresses: addresses,
      port: server.port,
      pin: pin,
      deviceName: deviceName,
    );
    _lastActivity = 'Listening on ${_hostInfo!.primaryAddress}:${server.port}';

    server.listen(
      (request) => unawaited(_handleRequest(request)),
      onError: (_) {},
    );

    return _hostInfo!;
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _hostInfo = null;
    _lastActivity = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  bool _isAuthorized(HttpRequest request) {
    final expectedPin = _hostInfo?.pin;
    if (expectedPin == null || expectedPin.isEmpty) return false;
    final headerPin = request.headers.value('x-evalaudio-pin')?.trim();
    final queryPin = request.uri.queryParameters['pin']?.trim();
    return headerPin == expectedPin || queryPin == expectedPin;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      request.response.headers.set('X-EvalAudio-Sync', 'v0.8');

      if (!_isAuthorized(request)) {
        _writeJson(
          request.response,
          HttpStatus.unauthorized,
          {'error': 'Invalid or missing pairing PIN'},
        );
        return;
      }

      final path = request.uri.path;
      final method = request.method.toUpperCase();

      if (method == 'GET' && path == '/api/ping') {
        await _handlePing(request);
      } else if (method == 'GET' && path == '/api/manifest') {
        await _handleManifest(request);
      } else if (method == 'POST' && path == '/api/sync/metadata') {
        await _handleMetadataMerge(request);
      } else if (method == 'GET' && path == '/api/media/track') {
        await _handleStreamTrack(request);
      } else if (method == 'GET' && path == '/api/media/cover') {
        await _handleStreamCover(request);
      } else {
        _writeJson(
          request.response,
          HttpStatus.notFound,
          {'error': 'Unknown endpoint'},
        );
      }
    } catch (e) {
      try {
        _writeJson(
          request.response,
          HttpStatus.internalServerError,
          {'error': e.toString()},
        );
      } catch (_) {}
    }
  }

  Future<void> _handlePing(HttpRequest request) async {
    final tracks = await _repository.getAllTracks();
    final transferableCount = tracks
        .where((t) => !t.isRemoteStream && isTransferableAudioPath(t.path))
        .length;
    final lyrics = await _repository.getAllCachedLyrics();
    _lastActivity =
        'Paired check from ${request.connectionInfo?.remoteAddress.address ?? "LAN client"}';

    _writeJson(request.response, HttpStatus.ok, {
      'ok': true,
      'deviceName': _hostInfo?.deviceName ?? 'EvalAudio Host',
      'platform': Platform.operatingSystem,
      'appVersion': 'v0.8',
      'trackCount': transferableCount,
      'lyricsCount': lyrics.length,
    });
  }

  Future<void> _handleManifest(HttpRequest request) async {
    final allTracks = await _repository.getAllTracks();
    final allLyrics = await _repository.getAllCachedLyrics();

    var blockedVideoCount = 0;
    final transferableTracks = <AudioTrack>[];
    final trackIdToSyncKey = <String, String>{};

    for (final track in allTracks) {
      if (track.isRemoteStream) continue;
      final ext = p.extension(track.path).replaceFirst('.', '').toLowerCase();
      if (kBlockedVideoSyncExtensions.contains(ext)) {
        blockedVideoCount++;
        continue;
      }
      if (!isTransferableAudioPath(track.path)) continue;
      transferableTracks.add(track);
      trackIdToSyncKey[track.id] = buildTrackSyncKey(track);
    }

    final trackPayloads = transferableTracks
        .map(SyncTrackPayload.fromTrack)
        .toList(growable: false);

    final lyricPayloads = <SyncLyricsPayload>[];
    for (final rec in allLyrics) {
      final syncKey = trackIdToSyncKey[rec.trackId] ??
          p.basename(rec.trackId).trim().toLowerCase();
      if (syncKey.isEmpty) continue;
      lyricPayloads.add(SyncLyricsPayload.fromRecord(rec, syncKey: syncKey));
    }

    final resumeState = await _readResumeState();
    final sharedSettings = _settingsStore != null
        ? await _settingsStore.loadShared()
        : null;
    final manifest = SyncManifest(
      deviceName: _hostInfo?.deviceName ?? 'EvalAudio Host',
      platform: Platform.operatingSystem,
      appVersion: 'v0.95',
      generatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      tracks: trackPayloads,
      lyrics: lyricPayloads,
      blockedVideoCount: blockedVideoCount,
      resumeState: resumeState,
      sharedSettings: sharedSettings,
    );

    _lastActivity =
        'Sent manifest (${trackPayloads.length} tracks, ${lyricPayloads.length} lyrics)';
    _writeJson(request.response, HttpStatus.ok, manifest.toJson());
  }

  Future<void> _handleMetadataMerge(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      _writeJson(
        request.response,
        HttpStatus.badRequest,
        {'error': 'Expected JSON object'},
      );
      return;
    }

    final incomingTracks = (decoded['tracks'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SyncTrackPayload.fromJson)
        .toList(growable: false);
    final incomingLyrics = (decoded['lyrics'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SyncLyricsPayload.fromJson)
        .toList(growable: false);
    final rawResume = decoded['resumeState'];
    final rawSharedSettings = decoded['sharedSettings'];

    final localTracks = await _repository.getAllTracks();
    final localByKey = <String, AudioTrack>{
      for (final t in localTracks) buildTrackSyncKey(t): t,
    };

    final tracksToUpsert = <AudioTrack>[];
    for (final remote in incomingTracks) {
      final existing = localByKey[remote.syncKey];
      if (existing == null) continue;
      // UTC Last-Write-Wins conflict resolution.
      if (remote.updatedAtMs > existing.updatedAtMs) {
        tracksToUpsert.add(
          existing.copyWith(
            title: remote.title,
            artist: remote.artist,
            album: remote.album,
            genre: remote.genre,
            isFavorite: remote.isFavorite,
            updatedAtMs: remote.updatedAtMs,
          ),
        );
      }
    }
    if (tracksToUpsert.isNotEmpty) {
      await _repository.upsertTracks(tracksToUpsert);
    }

    var mergedLyricsCount = 0;
    for (final remoteLyric in incomingLyrics) {
      final localTrack = localByKey[remoteLyric.syncKey];
      if (localTrack == null) continue;
      final existingLyric = await _repository.getCachedLyrics(localTrack.id);
      if (existingLyric == null ||
          remoteLyric.updatedAtMs > existingLyric.updatedAtMs) {
        await _repository.saveCachedLyrics(
          trackId: localTrack.id,
          rawLrc: remoteLyric.rawLrc,
          sourceLabel: remoteLyric.sourceLabel,
          isSynced: remoteLyric.isSynced,
          isInstrumental: remoteLyric.isInstrumental,
          offsetMs: remoteLyric.offsetMs,
          translatedLrc: remoteLyric.translatedLrc,
          updatedAtMs: remoteLyric.updatedAtMs,
        );
        mergedLyricsCount++;
      }
    }

    var resumeUpdated = false;
    if (rawResume is Map<String, dynamic>) {
      final incomingResume = SyncResumeState.fromJson(rawResume);
      final localResume = await _readResumeState();
      if (incomingResume.trackSyncKey.isNotEmpty &&
          (localResume == null ||
              incomingResume.updatedAtMs > localResume.updatedAtMs)) {
        await _repository.setSetting(
          kResumeTrackKeySetting,
          incomingResume.trackSyncKey,
        );
        await _repository.setSetting(
          kResumePositionMsSetting,
          incomingResume.positionMs.toString(),
        );
        await _repository.setSetting(
          kResumeUpdatedAtMsSetting,
          incomingResume.updatedAtMs.toString(),
        );
        resumeUpdated = true;
      }
    }

    // Per-branch ISO-8601 UTC merge for `shared_settings.json` (never touches
    // this device's `local_settings.json` hardware config!).
    var mergedSettingsBranches = 0;
    if (_settingsStore != null && rawSharedSettings is Map<String, dynamic>) {
      final incomingShared = SharedSettingsDoc.fromJson(rawSharedSettings);
      final currentShared = await _settingsStore.loadShared();
      final result = currentShared.mergeWith(incomingShared);
      if (result.branchesFromRemote > 0) {
        await _settingsStore.saveShared(result.merged);
        mergedSettingsBranches = result.branchesFromRemote;
      }
    }

    if (tracksToUpsert.isNotEmpty ||
        mergedLyricsCount > 0 ||
        resumeUpdated ||
        mergedSettingsBranches > 0) {
      _lastActivity =
          'Merged ${tracksToUpsert.length} track edits, $mergedLyricsCount lyrics & $mergedSettingsBranches shared setting branches';
      if (onHostDataChanged != null) {
        await onHostDataChanged!();
      }
    }

    _writeJson(request.response, HttpStatus.ok, {
      'ok': true,
      'mergedTracks': tracksToUpsert.length,
      'mergedLyrics': mergedLyricsCount,
      'resumeUpdated': resumeUpdated,
      'mergedSettingsBranches': mergedSettingsBranches,
    });
  }

  Future<void> _handleStreamTrack(HttpRequest request) async {
    final key = request.uri.queryParameters['key']?.trim().toLowerCase() ?? '';
    if (key.isEmpty) {
      _writeJson(request.response, HttpStatus.badRequest, {'error': 'Missing key'});
      return;
    }

    final ext = p.extension(key).replaceFirst('.', '').toLowerCase();
    if (kBlockedVideoSyncExtensions.contains(ext)) {
      _writeJson(
        request.response,
        HttpStatus.forbidden,
        {'error': 'Raw video transfer is blocked by EvalAudio LAN Sync'},
      );
      return;
    }

    final allTracks = await _repository.getAllTracks();
    final match = allTracks
        .where((t) => buildTrackSyncKey(t) == key)
        .firstOrNull;
    if (match == null || match.isRemoteStream) {
      _writeJson(request.response, HttpStatus.notFound, {'error': 'Track not found'});
      return;
    }

    if (!isTransferableAudioPath(match.path)) {
      _writeJson(
        request.response,
        HttpStatus.forbidden,
        {'error': 'File type blocked for LAN Sync transfer'},
      );
      return;
    }

    final file = File(match.path);
    if (!file.existsSync()) {
      _writeJson(request.response, HttpStatus.notFound, {'error': 'Audio file missing'});
      return;
    }

    final length = await file.length();
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType = ContentType.binary;
    request.response.headers.contentLength = length;
    request.response.headers.set(
      'X-EvalAudio-FileName',
      Uri.encodeComponent(sanitizeSyncFileName(p.basename(match.path))),
    );
    _lastActivity = 'Streaming ${p.basename(match.path)}';
    await request.response.addStream(file.openRead());
    await request.response.close();
  }

  Future<void> _handleStreamCover(HttpRequest request) async {
    final key = request.uri.queryParameters['key']?.trim().toLowerCase() ?? '';
    if (key.isEmpty) {
      _writeJson(request.response, HttpStatus.badRequest, {'error': 'Missing key'});
      return;
    }

    final allTracks = await _repository.getAllTracks();
    final match = allTracks
        .where((t) => buildTrackSyncKey(t) == key)
        .firstOrNull;
    final coverPath = match?.coverArtPath;
    if (coverPath == null ||
        coverPath.isEmpty ||
        (match?.isRemoteCoverArt ?? true)) {
      _writeJson(request.response, HttpStatus.notFound, {'error': 'Cover not found'});
      return;
    }

    final file = File(coverPath);
    if (!file.existsSync()) {
      _writeJson(request.response, HttpStatus.notFound, {'error': 'Cover missing'});
      return;
    }

    final ext = p.extension(coverPath).toLowerCase();
    final mime = ext == '.png' ? 'image/png' : 'image/jpeg';
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType = ContentType.parse(mime);
    request.response.headers.contentLength = await file.length();
    await request.response.addStream(file.openRead());
    await request.response.close();
  }

  Future<SyncResumeState?> _readResumeState() async {
    final key = await _repository.getSetting(kResumeTrackKeySetting);
    if (key == null || key.isEmpty) return null;
    final posRaw = await _repository.getSetting(kResumePositionMsSetting);
    final updatedRaw = await _repository.getSetting(kResumeUpdatedAtMsSetting);
    return SyncResumeState(
      trackSyncKey: key,
      positionMs: int.tryParse(posRaw ?? '') ?? 0,
      updatedAtMs: int.tryParse(updatedRaw ?? '') ?? 0,
    );
  }

  void _writeJson(HttpResponse response, int statusCode, Object payload) {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(payload));
    unawaited(response.close());
  }

  static String _generateSixDigitPin() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  /// Discovers local LAN IPv4 addresses, prioritizing Wi-Fi/Ethernet subnets
  /// (`192.168.x.x`, `10.x.x.x`, `172.16-31.x.x`) over virtual adapters.
  static Future<List<String>> discoverLanIpv4Addresses() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );

      final scored = <({String ip, int score})>[];
      for (final iface in interfaces) {
        final nameLower = iface.name.toLowerCase();
        final isVirtual = nameLower.contains('vethernet') ||
            nameLower.contains('wsl') ||
            nameLower.contains('vmware') ||
            nameLower.contains('virtualbox') ||
            nameLower.contains('docker') ||
            nameLower.contains('hyper-v');

        for (final addr in iface.addresses) {
          final ip = addr.address;
          var score = isVirtual ? 0 : 10;
          if (ip.startsWith('192.168.')) {
            score += 30;
          } else if (ip.startsWith('10.')) {
            score += 20;
          } else if (ip.startsWith('172.')) {
            score += 10;
          }
          if (nameLower.contains('wi-fi') ||
              nameLower.contains('wlan') ||
              nameLower.contains('wifi') ||
              nameLower.contains('ethernet')) {
            score += 15;
          }
          scored.add((ip: ip, score: score));
        }
      }

      scored.sort((a, b) => b.score.compareTo(a.score));
      final unique = <String>[];
      for (final item in scored) {
        if (!unique.contains(item.ip)) {
          unique.add(item.ip);
        }
      }
      return unique.isEmpty ? const ['127.0.0.1'] : unique;
    } catch (_) {
      return const ['127.0.0.1'];
    }
  }
}
