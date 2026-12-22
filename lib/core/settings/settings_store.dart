import 'dart:convert';
import 'dart:io';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/features/settings/settings_models.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Current schema version for `shared_settings.json`, `local_settings.json`,
/// and portable JSON backups. Increment whenever new keys or structural
/// changes are introduced, and add a migration step in [SettingsMigrator].
const int kCurrentSettingsSchemaVersion = 2;

/// Epoch fallback timestamp used when an unedited branch has no explicit
/// `updated_at` yet, so any device with a real edit always wins a merge.
final DateTime kEpochUtc = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

DateTime _parseUtcIso(dynamic raw) {
  if (raw is String && raw.trim().isNotEmpty) {
    final parsed = DateTime.tryParse(raw.trim());
    if (parsed != null) return parsed.toUtc();
  }
  if (raw is num) {
    return DateTime.fromMillisecondsSinceEpoch(raw.toInt(), isUtc: true);
  }
  return kEpochUtc;
}

String _toUtcIso(DateTime dt) => dt.toUtc().toIso8601String();

// =============================================================================
// SHARED SETTINGS BRANCHES (SYNCED ACROSS WINDOWS <-> ANDROID)
// =============================================================================

class SharedDspSettings {
  const SharedDspSettings({
    required this.updatedAtUtc,
    this.eqEnabled = false,
    this.eqPresetId = 'flat',
    this.eqBandsDb = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.replayGainMode = EvalReplayGainMode.track,
    this.monoAudio = false,
  });

  factory SharedDspSettings.defaults() => SharedDspSettings(
        updatedAtUtc: kEpochUtc,
      );

  factory SharedDspSettings.fromJson(Map<String, dynamic> json) {
    final rawBands = (json['eq_bands_db'] as List?)
            ?.whereType<num>()
            .map((e) => e.toDouble())
            .toList(growable: false) ??
        const <double>[];
    final rgName = json['replaygain_mode'] as String?;
    return SharedDspSettings(
      updatedAtUtc: _parseUtcIso(json['updated_at']),
      eqEnabled: json['eq_enabled'] == true,
      eqPresetId: (json['eq_preset_id'] as String?) ?? 'flat',
      eqBandsDb: EqPreset.normalizedBands(rawBands),
      replayGainMode: EvalReplayGainMode.values.firstWhere(
        (m) => m.name == rgName,
        orElse: () => EvalReplayGainMode.track,
      ),
      monoAudio: json['mono_audio'] == true,
    );
  }

  final DateTime updatedAtUtc;
  final bool eqEnabled;
  final String eqPresetId;
  final List<double> eqBandsDb;
  final EvalReplayGainMode replayGainMode;
  final bool monoAudio;

  Map<String, dynamic> toJson() => {
        'updated_at': _toUtcIso(updatedAtUtc),
        'eq_enabled': eqEnabled,
        'eq_preset_id': eqPresetId,
        'eq_bands_db': eqBandsDb,
        'replaygain_mode': replayGainMode.name,
        'mono_audio': monoAudio,
      };

  SharedDspSettings copyWith({
    DateTime? updatedAtUtc,
    bool? eqEnabled,
    String? eqPresetId,
    List<double>? eqBandsDb,
    EvalReplayGainMode? replayGainMode,
    bool? monoAudio,
  }) {
    return SharedDspSettings(
      updatedAtUtc: (updatedAtUtc ?? this.updatedAtUtc).toUtc(),
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqPresetId: eqPresetId ?? this.eqPresetId,
      eqBandsDb: eqBandsDb ?? this.eqBandsDb,
      replayGainMode: replayGainMode ?? this.replayGainMode,
      monoAudio: monoAudio ?? this.monoAudio,
    );
  }
}

class SharedPlaybackSettings {
  const SharedPlaybackSettings({
    required this.updatedAtUtc,
    this.playbackRate = 1.0,
    this.gaplessPlayback = true,
    this.crossfadeSeconds = 0,
    this.preloadNextTrack = true,
  });

  factory SharedPlaybackSettings.defaults() => SharedPlaybackSettings(
        updatedAtUtc: kEpochUtc,
      );

  factory SharedPlaybackSettings.fromJson(Map<String, dynamic> json) {
    return SharedPlaybackSettings(
      updatedAtUtc: _parseUtcIso(json['updated_at']),
      playbackRate:
          ((json['playback_rate'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 3.0),
      gaplessPlayback: json['gapless_playback'] != false,
      crossfadeSeconds:
          ((json['crossfade_seconds'] as num?)?.toInt() ?? 0).clamp(0, 12),
      preloadNextTrack: json['preload_next_track'] != false,
    );
  }

  final DateTime updatedAtUtc;
  final double playbackRate;
  final bool gaplessPlayback;
  final int crossfadeSeconds;
  final bool preloadNextTrack;

  Map<String, dynamic> toJson() => {
        'updated_at': _toUtcIso(updatedAtUtc),
        'playback_rate': playbackRate,
        'gapless_playback': gaplessPlayback,
        'crossfade_seconds': crossfadeSeconds,
        'preload_next_track': preloadNextTrack,
      };

  SharedPlaybackSettings copyWith({
    DateTime? updatedAtUtc,
    double? playbackRate,
    bool? gaplessPlayback,
    int? crossfadeSeconds,
    bool? preloadNextTrack,
  }) {
    return SharedPlaybackSettings(
      updatedAtUtc: (updatedAtUtc ?? this.updatedAtUtc).toUtc(),
      playbackRate: playbackRate ?? this.playbackRate,
      gaplessPlayback: gaplessPlayback ?? this.gaplessPlayback,
      crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
      preloadNextTrack: preloadNextTrack ?? this.preloadNextTrack,
    );
  }
}

class SharedAppearanceSettings {
  const SharedAppearanceSettings({
    required this.updatedAtUtc,
    this.themeSurfaceMode = EvalThemeSurfaceMode.ambientBlur,
    this.albumArtStyle = EvalAlbumArtStyle.vinylDisc,
  });

  factory SharedAppearanceSettings.defaults() => SharedAppearanceSettings(
        updatedAtUtc: kEpochUtc,
      );

  factory SharedAppearanceSettings.fromJson(Map<String, dynamic> json) {
    final themeName = json['theme_surface_mode'] as String?;
    final artName = json['album_art_style'] as String?;
    return SharedAppearanceSettings(
      updatedAtUtc: _parseUtcIso(json['updated_at']),
      themeSurfaceMode: EvalThemeSurfaceMode.values.firstWhere(
        (m) => m.name == themeName,
        orElse: () => EvalThemeSurfaceMode.ambientBlur,
      ),
      albumArtStyle: EvalAlbumArtStyle.values.firstWhere(
        (m) => m.name == artName,
        orElse: () => EvalAlbumArtStyle.vinylDisc,
      ),
    );
  }

  final DateTime updatedAtUtc;
  final EvalThemeSurfaceMode themeSurfaceMode;
  final EvalAlbumArtStyle albumArtStyle;

  Map<String, dynamic> toJson() => {
        'updated_at': _toUtcIso(updatedAtUtc),
        'theme_surface_mode': themeSurfaceMode.name,
        'album_art_style': albumArtStyle.name,
      };

  SharedAppearanceSettings copyWith({
    DateTime? updatedAtUtc,
    EvalThemeSurfaceMode? themeSurfaceMode,
    EvalAlbumArtStyle? albumArtStyle,
  }) {
    return SharedAppearanceSettings(
      updatedAtUtc: (updatedAtUtc ?? this.updatedAtUtc).toUtc(),
      themeSurfaceMode: themeSurfaceMode ?? this.themeSurfaceMode,
      albumArtStyle: albumArtStyle ?? this.albumArtStyle,
    );
  }
}

class SharedLyricsSettings {
  const SharedLyricsSettings({
    required this.updatedAtUtc,
    this.lyricsFontScale = 1.0,
    this.lyricsAlignment = EvalLyricsAlignment.auto,
  });

  factory SharedLyricsSettings.defaults() => SharedLyricsSettings(
        updatedAtUtc: kEpochUtc,
      );

  factory SharedLyricsSettings.fromJson(Map<String, dynamic> json) {
    final alignName = json['lyrics_alignment'] as String?;
    return SharedLyricsSettings(
      updatedAtUtc: _parseUtcIso(json['updated_at']),
      lyricsFontScale:
          ((json['lyrics_font_scale'] as num?)?.toDouble() ?? 1.0)
              .clamp(0.85, 1.35),
      lyricsAlignment: EvalLyricsAlignment.values.firstWhere(
        (m) => m.name == alignName,
        orElse: () => EvalLyricsAlignment.auto,
      ),
    );
  }

  final DateTime updatedAtUtc;
  final double lyricsFontScale;
  final EvalLyricsAlignment lyricsAlignment;

  Map<String, dynamic> toJson() => {
        'updated_at': _toUtcIso(updatedAtUtc),
        'lyrics_font_scale': lyricsFontScale,
        'lyrics_alignment': lyricsAlignment.name,
      };

  SharedLyricsSettings copyWith({
    DateTime? updatedAtUtc,
    double? lyricsFontScale,
    EvalLyricsAlignment? lyricsAlignment,
  }) {
    return SharedLyricsSettings(
      updatedAtUtc: (updatedAtUtc ?? this.updatedAtUtc).toUtc(),
      lyricsFontScale: lyricsFontScale ?? this.lyricsFontScale,
      lyricsAlignment: lyricsAlignment ?? this.lyricsAlignment,
    );
  }
}

class SharedPrivacySettings {
  const SharedPrivacySettings({
    required this.updatedAtUtc,
    this.resumeAcrossDevices = true,
    this.pauseHistory = false,
  });

  factory SharedPrivacySettings.defaults() => SharedPrivacySettings(
        updatedAtUtc: kEpochUtc,
      );

  factory SharedPrivacySettings.fromJson(Map<String, dynamic> json) {
    return SharedPrivacySettings(
      updatedAtUtc: _parseUtcIso(json['updated_at']),
      resumeAcrossDevices: json['resume_across_devices'] != false,
      pauseHistory: json['pause_history'] == true,
    );
  }

  final DateTime updatedAtUtc;
  final bool resumeAcrossDevices;
  final bool pauseHistory;

  Map<String, dynamic> toJson() => {
        'updated_at': _toUtcIso(updatedAtUtc),
        'resume_across_devices': resumeAcrossDevices,
        'pause_history': pauseHistory,
      };

  SharedPrivacySettings copyWith({
    DateTime? updatedAtUtc,
    bool? resumeAcrossDevices,
    bool? pauseHistory,
  }) {
    return SharedPrivacySettings(
      updatedAtUtc: (updatedAtUtc ?? this.updatedAtUtc).toUtc(),
      resumeAcrossDevices: resumeAcrossDevices ?? this.resumeAcrossDevices,
      pauseHistory: pauseHistory ?? this.pauseHistory,
    );
  }
}

/// Cross-device portable document persisted as `shared_settings.json`.
///
/// Each branch carries its own ISO-8601 UTC `updated_at` timestamp so 2-way
/// LAN Sync merges branch-by-branch without clobbering unrelated changes.
class SharedSettingsDoc {
  const SharedSettingsDoc({
    this.schemaVersion = kCurrentSettingsSchemaVersion,
    required this.dsp,
    required this.playback,
    required this.appearance,
    required this.lyrics,
    required this.privacy,
  });

  factory SharedSettingsDoc.defaults() => SharedSettingsDoc(
        schemaVersion: kCurrentSettingsSchemaVersion,
        dsp: SharedDspSettings.defaults(),
        playback: SharedPlaybackSettings.defaults(),
        appearance: SharedAppearanceSettings.defaults(),
        lyrics: SharedLyricsSettings.defaults(),
        privacy: SharedPrivacySettings.defaults(),
      );

  factory SharedSettingsDoc.fromJson(Map<String, dynamic> raw) {
    final migrated = SettingsMigrator.migrateSharedJson(raw);
    return SharedSettingsDoc(
      schemaVersion: (migrated['schema_version'] as num?)?.toInt() ??
          kCurrentSettingsSchemaVersion,
      dsp: SharedDspSettings.fromJson(
        (migrated['dsp'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      playback: SharedPlaybackSettings.fromJson(
        (migrated['playback'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      appearance: SharedAppearanceSettings.fromJson(
        (migrated['appearance'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      lyrics: SharedLyricsSettings.fromJson(
        (migrated['lyrics'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      privacy: SharedPrivacySettings.fromJson(
        (migrated['privacy'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
    );
  }

  final int schemaVersion;
  final SharedDspSettings dsp;
  final SharedPlaybackSettings playback;
  final SharedAppearanceSettings appearance;
  final SharedLyricsSettings lyrics;
  final SharedPrivacySettings privacy;

  Map<String, dynamic> toJson() => {
        'schema_version': schemaVersion,
        'dsp': dsp.toJson(),
        'playback': playback.toJson(),
        'appearance': appearance.toJson(),
        'lyrics': lyrics.toJson(),
        'privacy': privacy.toJson(),
      };

  /// Deterministic per-branch ISO-8601 UTC Last-Write-Wins merge.
  /// Returns the merged document plus how many branches were updated from
  /// [remote] vs how many local branches are newer than [remote].
  ({
    SharedSettingsDoc merged,
    int branchesFromRemote,
    int branchesNewerLocally,
  }) mergeWith(SharedSettingsDoc remote) {
    var fromRemote = 0;
    var newerLocal = 0;

    T pick<T>(
      T localVal,
      DateTime localAt,
      T remoteVal,
      DateTime remoteAt,
    ) {
      if (remoteAt.isAfter(localAt)) {
        fromRemote++;
        return remoteVal;
      }
      if (localAt.isAfter(remoteAt)) {
        newerLocal++;
      }
      return localVal;
    }

    final merged = SharedSettingsDoc(
      schemaVersion: kCurrentSettingsSchemaVersion,
      dsp: pick(dsp, dsp.updatedAtUtc, remote.dsp, remote.dsp.updatedAtUtc),
      playback: pick(
        playback,
        playback.updatedAtUtc,
        remote.playback,
        remote.playback.updatedAtUtc,
      ),
      appearance: pick(
        appearance,
        appearance.updatedAtUtc,
        remote.appearance,
        remote.appearance.updatedAtUtc,
      ),
      lyrics: pick(
        lyrics,
        lyrics.updatedAtUtc,
        remote.lyrics,
        remote.lyrics.updatedAtUtc,
      ),
      privacy: pick(
        privacy,
        privacy.updatedAtUtc,
        remote.privacy,
        remote.privacy.updatedAtUtc,
      ),
    );

    return (
      merged: merged,
      branchesFromRemote: fromRemote,
      branchesNewerLocally: newerLocal,
    );
  }

  SharedSettingsDoc copyWith({
    int? schemaVersion,
    SharedDspSettings? dsp,
    SharedPlaybackSettings? playback,
    SharedAppearanceSettings? appearance,
    SharedLyricsSettings? lyrics,
    SharedPrivacySettings? privacy,
  }) {
    return SharedSettingsDoc(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      dsp: dsp ?? this.dsp,
      playback: playback ?? this.playback,
      appearance: appearance ?? this.appearance,
      lyrics: lyrics ?? this.lyrics,
      privacy: privacy ?? this.privacy,
    );
  }
}

// =============================================================================
// LOCAL DEVICE SETTINGS (NEVER SYNCED — HARDWARE & OS SPECIFIC)
// =============================================================================

/// Hardware- and device-bound preferences persisted strictly in
/// `local_settings.json` (never uploaded/overwritten during LAN Sync).
class LocalSettingsDoc {
  const LocalSettingsDoc({
    this.schemaVersion = kCurrentSettingsSchemaVersion,
    required this.updatedAtUtc,
    this.volume = 0.85,
    this.exclusiveAudio = false,
    this.selectedAudioDeviceName = 'auto',
    this.hapticsEnabled = true,
    this.autoScanOnStartup = true,
    this.wifiOnlySync = true,
    this.recentTrackIds = const [],
  });

  factory LocalSettingsDoc.defaults() => LocalSettingsDoc(
        schemaVersion: kCurrentSettingsSchemaVersion,
        updatedAtUtc: kEpochUtc,
      );

  factory LocalSettingsDoc.fromJson(Map<String, dynamic> raw) {
    final migrated = SettingsMigrator.migrateLocalJson(raw);
    final recent = (migrated['recent_track_ids'] as List?)
            ?.whereType<String>()
            .toList(growable: false) ??
        const <String>[];
    final dev = (migrated['audio_output_device'] as String?)?.trim();
    return LocalSettingsDoc(
      schemaVersion: (migrated['schema_version'] as num?)?.toInt() ??
          kCurrentSettingsSchemaVersion,
      updatedAtUtc: _parseUtcIso(migrated['updated_at']),
      volume:
          ((migrated['volume'] as num?)?.toDouble() ?? 0.85).clamp(0.0, 1.0),
      exclusiveAudio: migrated['wasapi_exclusive'] == true,
      selectedAudioDeviceName:
          (dev != null && dev.isNotEmpty) ? dev : 'auto',
      hapticsEnabled: migrated['haptics_enabled'] != false,
      autoScanOnStartup: migrated['auto_scan_startup'] != false,
      wifiOnlySync: migrated['wifi_only_sync'] != false,
      recentTrackIds: recent,
    );
  }

  final int schemaVersion;
  final DateTime updatedAtUtc;
  final double volume;
  final bool exclusiveAudio;
  final String selectedAudioDeviceName;
  final bool hapticsEnabled;
  final bool autoScanOnStartup;
  final bool wifiOnlySync;
  final List<String> recentTrackIds;

  Map<String, dynamic> toJson() => {
        'schema_version': schemaVersion,
        'updated_at': _toUtcIso(updatedAtUtc),
        'volume': volume,
        'wasapi_exclusive': exclusiveAudio,
        'audio_output_device': selectedAudioDeviceName,
        'haptics_enabled': hapticsEnabled,
        'auto_scan_startup': autoScanOnStartup,
        'wifi_only_sync': wifiOnlySync,
        'recent_track_ids': recentTrackIds,
      };

  LocalSettingsDoc copyWith({
    int? schemaVersion,
    DateTime? updatedAtUtc,
    double? volume,
    bool? exclusiveAudio,
    String? selectedAudioDeviceName,
    bool? hapticsEnabled,
    bool? autoScanOnStartup,
    bool? wifiOnlySync,
    List<String>? recentTrackIds,
  }) {
    return LocalSettingsDoc(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      updatedAtUtc: (updatedAtUtc ?? this.updatedAtUtc).toUtc(),
      volume: volume ?? this.volume,
      exclusiveAudio: exclusiveAudio ?? this.exclusiveAudio,
      selectedAudioDeviceName:
          selectedAudioDeviceName ?? this.selectedAudioDeviceName,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      autoScanOnStartup: autoScanOnStartup ?? this.autoScanOnStartup,
      wifiOnlySync: wifiOnlySync ?? this.wifiOnlySync,
      recentTrackIds: recentTrackIds ?? this.recentTrackIds,
    );
  }
}

// =============================================================================
// SCHEMA_VERSION MIGRATOR (ZERO-CRASH FORWARD UPGRADES)
// =============================================================================

/// Upgrades any older `shared_settings.json`, `local_settings.json`, or Backup
/// JSON forward to [kCurrentSettingsSchemaVersion] by filling safe defaults for
/// newly introduced keys without ever resetting existing user preferences.
abstract final class SettingsMigrator {
  static Map<String, dynamic> migrateSharedJson(Map<String, dynamic> raw) {
    final map = Map<String, dynamic>.from(raw);
    var version = (map['schema_version'] as num?)?.toInt() ?? 0;

    // v0 / v1 (legacy flat map) -> v2 (per-branch ISO-8601 UTC structure)
    if (version < 2) {
      final hasBranches =
          map['dsp'] is Map || map['playback'] is Map || map['appearance'] is Map;
      if (!hasBranches) {
        final stamp = map['updated_at'] as String? ?? _toUtcIso(kEpochUtc);
        final upgraded = <String, dynamic>{
          'schema_version': 2,
          'dsp': {
            'updated_at': stamp,
            'eq_enabled': map['eq_enabled'] ?? map['eqEnabled'] ?? false,
            'eq_preset_id': map['eq_preset_id'] ?? map['eqPresetId'] ?? 'flat',
            'eq_bands_db': map['eq_bands_db'] ??
                map['eqBandsDb'] ??
                const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
            'replaygain_mode':
                map['replaygain_mode'] ?? map['replayGainMode'] ?? 'track',
            'mono_audio': map['mono_audio'] ?? map['monoAudio'] ?? false,
          },
          'playback': {
            'updated_at': stamp,
            'playback_rate':
                map['playback_rate'] ?? map['playbackRate'] ?? 1.0,
            'gapless_playback':
                map['gapless_playback'] ?? map['gaplessPlayback'] ?? true,
            'crossfade_seconds':
                map['crossfade_seconds'] ?? map['crossfadeSeconds'] ?? 0,
            'preload_next_track':
                map['preload_next_track'] ?? map['preloadNextTrack'] ?? true,
          },
          'appearance': {
            'updated_at': stamp,
            'theme_surface_mode': map['theme_surface_mode'] ??
                map['themeSurfaceMode'] ??
                'ambientBlur',
            'album_art_style':
                map['album_art_style'] ?? map['albumArtStyle'] ?? 'vinylDisc',
          },
          'lyrics': {
            'updated_at': stamp,
            'lyrics_font_scale':
                map['lyrics_font_scale'] ?? map['lyricsFontScale'] ?? 1.0,
            'lyrics_alignment':
                map['lyrics_alignment'] ?? map['lyricsAlignment'] ?? 'auto',
          },
          'privacy': {
            'updated_at': stamp,
            'resume_across_devices': map['resume_across_devices'] ??
                map['resumeAcrossDevices'] ??
                true,
            'pause_history':
                map['pause_history'] ?? map['pauseHistory'] ?? false,
          },
        };
        return upgraded;
      }
      version = 2;
    }

    // Ensure every v2 branch & newly added key has safe defaults.
    map['schema_version'] = kCurrentSettingsSchemaVersion;
    final lyricsBranch = Map<String, dynamic>.from(
      (map['lyrics'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
    lyricsBranch.putIfAbsent('lyrics_font_scale', () => 1.0);
    lyricsBranch.putIfAbsent('lyrics_alignment', () => 'auto');
    lyricsBranch.putIfAbsent('updated_at', () => _toUtcIso(kEpochUtc));
    map['lyrics'] = lyricsBranch;
    return map;
  }

  static Map<String, dynamic> migrateLocalJson(Map<String, dynamic> raw) {
    final map = Map<String, dynamic>.from(raw);
    final version = (map['schema_version'] as num?)?.toInt() ?? 0;

    if (version < 2) {
      map['volume'] = map['volume'] ?? map['player_volume'] ?? 0.85;
      map['wasapi_exclusive'] =
          map['wasapi_exclusive'] ?? map['exclusiveAudio'] ?? false;
      map['audio_output_device'] =
          map['audio_output_device'] ?? map['selectedAudioDeviceName'] ?? 'auto';
      map['haptics_enabled'] =
          map['haptics_enabled'] ?? map['hapticsEnabled'] ?? true;
      map['auto_scan_startup'] =
          map['auto_scan_startup'] ?? map['autoScanOnStartup'] ?? true;
      map['wifi_only_sync'] =
          map['wifi_only_sync'] ?? map['wifiOnlySync'] ?? true;
      map['recent_track_ids'] = map['recent_track_ids'] ?? const <String>[];
      map['updated_at'] = map['updated_at'] ?? _toUtcIso(kEpochUtc);
    }

    map['schema_version'] = kCurrentSettingsSchemaVersion;
    return map;
  }
}

// =============================================================================
// PHYSICAL DUAL-FILE SETTINGS STORE (ATOMIC WRITE)
// =============================================================================

abstract class SettingsStore {
  Future<bool> hasPersistedFiles();
  Future<SharedSettingsDoc> loadShared();
  Future<void> saveShared(SharedSettingsDoc doc);
  Future<LocalSettingsDoc> loadLocal();
  Future<void> saveLocal(LocalSettingsDoc doc);
  Future<String?> getSharedFilePath();
  Future<String?> getLocalFilePath();
}

/// Physical two-file JSON store writing `shared_settings.json` and
/// `local_settings.json` inside the app support directory using atomic
/// `.tmp -> rename` writes so crashes never corrupt user configuration.
class JsonFileSettingsStore implements SettingsStore {
  JsonFileSettingsStore({String? directoryPath})
      : _overrideDir = directoryPath;

  static const String kSharedFileName = 'shared_settings.json';
  static const String kLocalFileName = 'local_settings.json';

  final String? _overrideDir;
  String? _resolvedDir;

  Future<String> _ensureDir() async {
    if (_resolvedDir != null) return _resolvedDir!;
    if (_overrideDir != null) {
      await Directory(_overrideDir).create(recursive: true);
      _resolvedDir = _overrideDir;
      return _resolvedDir!;
    }
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    _resolvedDir = support.path;
    return _resolvedDir!;
  }

  @override
  Future<String?> getSharedFilePath() async {
    final dir = await _ensureDir();
    return p.join(dir, kSharedFileName);
  }

  @override
  Future<String?> getLocalFilePath() async {
    final dir = await _ensureDir();
    return p.join(dir, kLocalFileName);
  }

  @override
  Future<bool> hasPersistedFiles() async {
    final sharedPath = await getSharedFilePath();
    final localPath = await getLocalFilePath();
    return (sharedPath != null && File(sharedPath).existsSync()) ||
        (localPath != null && File(localPath).existsSync());
  }

  @override
  Future<SharedSettingsDoc> loadShared() async {
    final path = await getSharedFilePath();
    if (path == null) return SharedSettingsDoc.defaults();
    final file = File(path);
    if (!file.existsSync()) return SharedSettingsDoc.defaults();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return SharedSettingsDoc.defaults();
      }
      final prevVersion = (decoded['schema_version'] as num?)?.toInt() ?? 0;
      final doc = SharedSettingsDoc.fromJson(decoded);
      if (prevVersion < kCurrentSettingsSchemaVersion) {
        await saveShared(doc);
      }
      return doc;
    } catch (_) {
      return SharedSettingsDoc.defaults();
    }
  }

  @override
  Future<void> saveShared(SharedSettingsDoc doc) async {
    final path = await getSharedFilePath();
    if (path == null) return;
    await _writeJsonAtomic(path, doc.toJson());
  }

  @override
  Future<LocalSettingsDoc> loadLocal() async {
    final path = await getLocalFilePath();
    if (path == null) return LocalSettingsDoc.defaults();
    final file = File(path);
    if (!file.existsSync()) return LocalSettingsDoc.defaults();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return LocalSettingsDoc.defaults();
      }
      final prevVersion = (decoded['schema_version'] as num?)?.toInt() ?? 0;
      final doc = LocalSettingsDoc.fromJson(decoded);
      if (prevVersion < kCurrentSettingsSchemaVersion) {
        await saveLocal(doc);
      }
      return doc;
    } catch (_) {
      return LocalSettingsDoc.defaults();
    }
  }

  @override
  Future<void> saveLocal(LocalSettingsDoc doc) async {
    final path = await getLocalFilePath();
    if (path == null) return;
    await _writeJsonAtomic(path, doc.toJson());
  }

  Future<void> _writeJsonAtomic(
    String targetPath,
    Map<String, dynamic> payload,
  ) async {
    final encoded = const JsonEncoder.withIndent('  ').convert(payload);
    final tmpFile = File('$targetPath.tmp');
    await tmpFile.writeAsString(encoded, flush: true);
    final targetFile = File(targetPath);
    try {
      await tmpFile.rename(targetPath);
    } catch (_) {
      // On Windows, rename fails if target exists and is momentarily locked;
      // fall back to direct copy + temp cleanup.
      await targetFile.writeAsString(encoded, flush: true);
      if (tmpFile.existsSync()) {
        try {
          tmpFile.deleteSync();
        } catch (_) {}
      }
    }
  }
}

/// Pure in-memory dual-document store for deterministic unit & widget tests.
class InMemorySettingsStore implements SettingsStore {
  InMemorySettingsStore({
    SharedSettingsDoc? initialShared,
    LocalSettingsDoc? initialLocal,
    bool persisted = false,
  })  : _shared = initialShared ?? SharedSettingsDoc.defaults(),
        _local = initialLocal ?? LocalSettingsDoc.defaults(),
        _persisted = persisted;

  SharedSettingsDoc _shared;
  LocalSettingsDoc _local;
  bool _persisted;

  @override
  Future<bool> hasPersistedFiles() async => _persisted;

  @override
  Future<SharedSettingsDoc> loadShared() async => _shared;

  @override
  Future<void> saveShared(SharedSettingsDoc doc) async {
    _shared = doc;
    _persisted = true;
  }

  @override
  Future<LocalSettingsDoc> loadLocal() async => _local;

  @override
  Future<void> saveLocal(LocalSettingsDoc doc) async {
    _local = doc;
    _persisted = true;
  }

  @override
  Future<String?> getSharedFilePath() async => 'memory://shared_settings.json';

  @override
  Future<String?> getLocalFilePath() async => 'memory://local_settings.json';
}
