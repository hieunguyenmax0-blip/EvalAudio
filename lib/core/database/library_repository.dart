import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// Cached lyrics payload stored inside SQLite.
class CachedLyricsRecord {
  const CachedLyricsRecord({
    required this.trackId,
    required this.rawLrc,
    required this.sourceLabel,
    required this.isSynced,
    this.isInstrumental = false,
    this.offsetMs = 0,
    this.translatedLrc,
    this.updatedAtMs = 0,
  });

  final String trackId;
  final String rawLrc;
  final String sourceLabel;
  final bool isSynced;
  final bool isInstrumental;
  final int offsetMs;
  final String? translatedLrc;
  final int updatedAtMs;
}

/// User-created custom playlist stored in SQLite.
class PlaylistRecord {
  const PlaylistRecord({
    required this.id,
    required this.name,
    required this.trackIds,
    required this.updatedAtMs,
  });

  final String id;
  final String name;
  final List<String> trackIds;
  final int updatedAtMs;
}

/// Persistence contract for EvalAudio's local music library, lyrics & state.
abstract class LibraryRepository {
  bool get isInMemory => false;
  Future<void> initialize();
  Future<List<AudioTrack>> getAllTracks();
  Future<void> upsertTracks(List<AudioTrack> tracks);
  Future<void> deleteTrack(String trackId);
  Future<void> clearTracks();
  Future<List<PlaylistRecord>> getPlaylists();
  Future<PlaylistRecord> createPlaylist(String name);
  Future<void> deletePlaylist(String playlistId);
  Future<void> addTrackToPlaylist(String playlistId, String trackId);
  Future<void> removeTrackFromPlaylist(String playlistId, String trackId);
  Future<List<String>> getWatchedFolders();
  Future<void> addWatchedFolder(String folderPath);
  Future<void> removeWatchedFolder(String folderPath);
  Future<String?> getSetting(String key);
  Future<void> setSetting(String key, String value);
  Future<CachedLyricsRecord?> getCachedLyrics(String trackId);
  Future<List<CachedLyricsRecord>> getAllCachedLyrics();
  Future<void> deleteCachedLyrics(String trackId);
  Future<void> saveCachedLyrics({
    required String trackId,
    required String rawLrc,
    required String sourceLabel,
    required bool isSynced,
    bool isInstrumental = false,
    int offsetMs = 0,
    String? translatedLrc,
    int? updatedAtMs,
  });
  Future<String?> getCoverCacheDirectory();
  Future<String?> getDownloadsDirectory();
  Future<String?> getSyncedAudioDirectory();
  Future<void> dispose();
}

/// Native SQLite implementation (WAL mode + batched transactions + schema
/// migrations) for fast, persistent local-first Hi-Res libraries.
class SqliteLibraryRepository implements LibraryRepository {
  SqliteLibraryRepository({
    Database? database,
    String? coverCacheDir,
    String? downloadsDir,
    String? syncedAudioDir,
    bool isInMemory = false,
  })  : _db = database,
        _coverCacheDir = coverCacheDir,
        _downloadsDir = downloadsDir,
        _syncedAudioDir = syncedAudioDir,
        _isInMemory = isInMemory;

  static const int kSchemaVersion = 4;

  /// Creates an in-memory SQLite instance ideal for fast unit/integration tests.
  factory SqliteLibraryRepository.inMemory({
    String? coverCacheDir,
    String? downloadsDir,
    String? syncedAudioDir,
  }) {
    final repo = SqliteLibraryRepository(
      database: sqlite3.openInMemory(),
      coverCacheDir: coverCacheDir,
      downloadsDir: downloadsDir,
      syncedAudioDir: syncedAudioDir,
      isInMemory: true,
    );
    repo._migrate(repo._db!);
    return repo;
  }

  Database? _db;
  String? _coverCacheDir;
  String? _downloadsDir;
  String? _syncedAudioDir;
  final bool _isInMemory;
  bool _initialized = false;

  @override
  bool get isInMemory => _isInMemory;

  Database get _requireDb {
    final db = _db;
    if (db == null) {
      throw StateError(
        'SqliteLibraryRepository.initialize() must be called first.',
      );
    }
    return db;
  }

  @override
  Future<void> initialize() async {
    if (_initialized) return;

    if (_db == null) {
      final supportDir = await getApplicationSupportDirectory();
      await supportDir.create(recursive: true);

      final dbPath = p.join(supportDir.path, 'eval_audio_library.db');
      _coverCacheDir ??= p.join(supportDir.path, 'cover_cache');
      _downloadsDir ??= p.join(supportDir.path, 'eval_downloads');
      _syncedAudioDir ??= p.join(supportDir.path, 'synced_audio');
      await Directory(_coverCacheDir!).create(recursive: true);
      await Directory(_downloadsDir!).create(recursive: true);
      await Directory(_syncedAudioDir!).create(recursive: true);

      final db = sqlite3.open(dbPath);
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('PRAGMA synchronous = NORMAL;');
      _migrate(db);
      _db = db;
    } else {
      _migrate(_db!);
    }

    _initialized = true;
  }

  void _migrate(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS tracks (
        id TEXT PRIMARY KEY,
        path TEXT NOT NULL UNIQUE,
        title TEXT NOT NULL,
        artist TEXT NOT NULL,
        album TEXT NOT NULL,
        extension TEXT NOT NULL,
        duration_ms INTEGER,
        cover_art_path TEXT,
        genre TEXT,
        sample_rate_hz INTEGER,
        bitrate_bps INTEGER,
        track_number INTEGER,
        file_modified_ms INTEGER,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        updated_at_ms INTEGER NOT NULL
      );
    ''');

    final columns = db.select('PRAGMA table_info(tracks);');
    final trackColNames = columns.map((col) => col['name'] as String).toSet();
    if (!trackColNames.contains('genre')) {
      db.execute('ALTER TABLE tracks ADD COLUMN genre TEXT;');
    }
    if (!trackColNames.contains('is_favorite')) {
      db.execute(
        'ALTER TABLE tracks ADD COLUMN is_favorite INTEGER NOT NULL DEFAULT 0;',
      );
    }

    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_tracks_album_track
      ON tracks (album, track_number, title);
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS library_folders (
        path TEXT PRIMARY KEY,
        added_at_ms INTEGER NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS lyrics_cache (
        track_id TEXT PRIMARY KEY,
        raw_lrc TEXT NOT NULL,
        source_label TEXT NOT NULL,
        is_synced INTEGER NOT NULL,
        is_instrumental INTEGER NOT NULL DEFAULT 0,
        offset_ms INTEGER NOT NULL DEFAULT 0,
        translated_lrc TEXT,
        updated_at_ms INTEGER NOT NULL
      );
    ''');

    final lyricCols = db.select('PRAGMA table_info(lyrics_cache);');
    final lyricColNames = lyricCols.map((c) => c['name'] as String).toSet();
    if (!lyricColNames.contains('is_instrumental')) {
      db.execute(
        'ALTER TABLE lyrics_cache ADD COLUMN is_instrumental INTEGER NOT NULL DEFAULT 0;',
      );
    }
    if (!lyricColNames.contains('offset_ms')) {
      db.execute(
        'ALTER TABLE lyrics_cache ADD COLUMN offset_ms INTEGER NOT NULL DEFAULT 0;',
      );
    }
    if (!lyricColNames.contains('translated_lrc')) {
      db.execute(
        'ALTER TABLE lyrics_cache ADD COLUMN translated_lrc TEXT;',
      );
    }

    db.execute('''
      CREATE TABLE IF NOT EXISTS playlists (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS playlist_tracks (
        playlist_id TEXT NOT NULL,
        track_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        PRIMARY KEY (playlist_id, track_id)
      );
    ''');

    final userVersionRows = db.select('PRAGMA user_version;');
    final currentVersion = userVersionRows.isNotEmpty
        ? (userVersionRows.first['user_version'] as int? ?? 0)
        : 0;
    if (currentVersion < kSchemaVersion) {
      db.execute('PRAGMA user_version = $kSchemaVersion;');
    }
  }

  @override
  Future<List<AudioTrack>> getAllTracks() async {
    await initialize();
    final rows = _requireDb.select('''
      SELECT id, path, title, artist, album, extension, duration_ms,
             cover_art_path, genre, sample_rate_hz, bitrate_bps, track_number,
             file_modified_ms, is_favorite, updated_at_ms
      FROM tracks
      ORDER BY LOWER(album) ASC,
               COALESCE(track_number, 999999) ASC,
               LOWER(title) ASC;
    ''');

    return rows.map((row) {
      final durationMs = row['duration_ms'] as int?;
      final rawPath = row['path'] as String;
      final cleanPath = AudioTrack.normalizeLocalPath(rawPath);
      return AudioTrack(
        id: row['id'] as String,
        path: cleanPath,
        title: row['title'] as String,
        artist: row['artist'] as String,
        album: row['album'] as String,
        extension: row['extension'] as String,
        duration:
            durationMs != null ? Duration(milliseconds: durationMs) : null,
        coverArtPath: row['cover_art_path'] as String?,
        genre: row['genre'] as String?,
        sampleRateHz: row['sample_rate_hz'] as int?,
        bitrateBps: row['bitrate_bps'] as int?,
        trackNumber: row['track_number'] as int?,
        fileModifiedMs: row['file_modified_ms'] as int?,
        isFavorite: ((row['is_favorite'] as int?) ?? 0) == 1,
        updatedAtMs: (row['updated_at_ms'] as int?) ?? 0,
      );
    }).toList(growable: false);
  }

  @override
  Future<void> upsertTracks(List<AudioTrack> tracks) async {
    if (tracks.isEmpty) return;
    await initialize();
    final db = _requireDb;
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;

    final stmt = db.prepare('''
      INSERT INTO tracks (
        id, path, title, artist, album, extension, duration_ms,
        cover_art_path, genre, sample_rate_hz, bitrate_bps, track_number,
        file_modified_ms, is_favorite, updated_at_ms
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        path = excluded.path,
        title = excluded.title,
        artist = excluded.artist,
        album = excluded.album,
        extension = excluded.extension,
        duration_ms = excluded.duration_ms,
        cover_art_path = excluded.cover_art_path,
        genre = excluded.genre,
        sample_rate_hz = excluded.sample_rate_hz,
        bitrate_bps = excluded.bitrate_bps,
        track_number = excluded.track_number,
        file_modified_ms = excluded.file_modified_ms,
        is_favorite = excluded.is_favorite,
        updated_at_ms = excluded.updated_at_ms;
    ''');

    db.execute('BEGIN TRANSACTION;');
    try {
      for (final t in tracks) {
        stmt.execute([
          t.id,
          t.path,
          t.title,
          t.artist,
          t.album,
          t.extension,
          t.duration?.inMilliseconds,
          t.coverArtPath,
          t.genre,
          t.sampleRateHz,
          t.bitrateBps,
          t.trackNumber,
          t.fileModifiedMs,
          t.isFavorite ? 1 : 0,
          t.updatedAtMs > 0 ? t.updatedAtMs : nowMs,
        ]);
      }
      db.execute('COMMIT;');
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    } finally {
      stmt.close();
    }
  }

  @override
  Future<void> deleteTrack(String trackId) async {
    await initialize();
    final db = _requireDb;
    db.execute('DELETE FROM tracks WHERE id = ?;', [trackId]);
    db.execute('DELETE FROM playlist_tracks WHERE track_id = ?;', [trackId]);
  }

  @override
  Future<void> clearTracks() async {
    await initialize();
    _requireDb.execute('DELETE FROM tracks;');
    _requireDb.execute('DELETE FROM playlist_tracks;');
  }

  @override
  Future<List<PlaylistRecord>> getPlaylists() async {
    await initialize();
    final db = _requireDb;
    final plRows = db.select(
      'SELECT id, name, updated_at_ms FROM playlists ORDER BY updated_at_ms DESC;',
    );
    final result = <PlaylistRecord>[];
    for (final row in plRows) {
      final plId = row['id'] as String;
      final trackRows = db.select(
        'SELECT track_id FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC;',
        [plId],
      );
      result.add(
        PlaylistRecord(
          id: plId,
          name: row['name'] as String,
          trackIds: trackRows
              .map((r) => r['track_id'] as String)
              .toList(growable: false),
          updatedAtMs: (row['updated_at_ms'] as int?) ?? 0,
        ),
      );
    }
    return result;
  }

  @override
  Future<PlaylistRecord> createPlaylist(String name) async {
    await initialize();
    final clean = name.trim().isEmpty ? 'Untitled Playlist' : name.trim();
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final id = 'pl_${nowMs}_${clean.hashCode.abs()}';
    _requireDb.execute(
      'INSERT INTO playlists (id, name, updated_at_ms) VALUES (?, ?, ?);',
      [id, clean, nowMs],
    );
    return PlaylistRecord(
      id: id,
      name: clean,
      trackIds: const [],
      updatedAtMs: nowMs,
    );
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    await initialize();
    final db = _requireDb;
    db.execute('DELETE FROM playlist_tracks WHERE playlist_id = ?;', [playlistId]);
    db.execute('DELETE FROM playlists WHERE id = ?;', [playlistId]);
  }

  @override
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    await initialize();
    final db = _requireDb;
    final maxRow = db.select(
      'SELECT COALESCE(MAX(position), -1) AS max_pos FROM playlist_tracks WHERE playlist_id = ?;',
      [playlistId],
    );
    final nextPos = ((maxRow.first['max_pos'] as int?) ?? -1) + 1;
    db.execute(
      '''
      INSERT OR IGNORE INTO playlist_tracks (playlist_id, track_id, position)
      VALUES (?, ?, ?);
      ''',
      [playlistId, trackId, nextPos],
    );
    db.execute(
      'UPDATE playlists SET updated_at_ms = ? WHERE id = ?;',
      [DateTime.now().toUtc().millisecondsSinceEpoch, playlistId],
    );
  }

  @override
  Future<void> removeTrackFromPlaylist(String playlistId, String trackId) async {
    await initialize();
    final db = _requireDb;
    db.execute(
      'DELETE FROM playlist_tracks WHERE playlist_id = ? AND track_id = ?;',
      [playlistId, trackId],
    );
    db.execute(
      'UPDATE playlists SET updated_at_ms = ? WHERE id = ?;',
      [DateTime.now().toUtc().millisecondsSinceEpoch, playlistId],
    );
  }

  @override
  Future<List<String>> getWatchedFolders() async {
    await initialize();
    final rows = _requireDb.select(
      'SELECT path FROM library_folders ORDER BY added_at_ms DESC;',
    );
    return rows.map((r) => r['path'] as String).toList(growable: false);
  }

  @override
  Future<void> addWatchedFolder(String folderPath) async {
    await initialize();
    final normalized = p.normalize(folderPath);
    _requireDb.execute(
      '''
      INSERT INTO library_folders (path, added_at_ms) VALUES (?, ?)
      ON CONFLICT(path) DO UPDATE SET added_at_ms = excluded.added_at_ms;
      ''',
      [normalized, DateTime.now().millisecondsSinceEpoch],
    );
  }

  @override
  Future<void> removeWatchedFolder(String folderPath) async {
    await initialize();
    _requireDb.execute(
      'DELETE FROM library_folders WHERE path = ?;',
      [p.normalize(folderPath)],
    );
  }

  @override
  Future<String?> getSetting(String key) async {
    await initialize();
    final rows = _requireDb.select(
      'SELECT value FROM app_settings WHERE key = ? LIMIT 1;',
      [key],
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  @override
  Future<void> setSetting(String key, String value) async {
    await initialize();
    _requireDb.execute(
      '''
      INSERT INTO app_settings (key, value) VALUES (?, ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value;
      ''',
      [key, value],
    );
  }

  @override
  Future<CachedLyricsRecord?> getCachedLyrics(String trackId) async {
    await initialize();
    final rows = _requireDb.select(
      '''
      SELECT track_id, raw_lrc, source_label, is_synced,
             is_instrumental, offset_ms, translated_lrc, updated_at_ms
      FROM lyrics_cache
      WHERE track_id = ?
      LIMIT 1;
      ''',
      [trackId],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return CachedLyricsRecord(
      trackId: row['track_id'] as String,
      rawLrc: row['raw_lrc'] as String,
      sourceLabel: row['source_label'] as String,
      isSynced: (row['is_synced'] as int) == 1,
      isInstrumental: ((row['is_instrumental'] as int?) ?? 0) == 1,
      offsetMs: (row['offset_ms'] as int?) ?? 0,
      translatedLrc: row['translated_lrc'] as String?,
      updatedAtMs: (row['updated_at_ms'] as int?) ?? 0,
    );
  }

  @override
  Future<List<CachedLyricsRecord>> getAllCachedLyrics() async {
    await initialize();
    final rows = _requireDb.select('''
      SELECT track_id, raw_lrc, source_label, is_synced,
             is_instrumental, offset_ms, translated_lrc, updated_at_ms
      FROM lyrics_cache;
    ''');
    return rows.map((row) {
      return CachedLyricsRecord(
        trackId: row['track_id'] as String,
        rawLrc: row['raw_lrc'] as String,
        sourceLabel: row['source_label'] as String,
        isSynced: (row['is_synced'] as int) == 1,
        isInstrumental: ((row['is_instrumental'] as int?) ?? 0) == 1,
        offsetMs: (row['offset_ms'] as int?) ?? 0,
        translatedLrc: row['translated_lrc'] as String?,
        updatedAtMs: (row['updated_at_ms'] as int?) ?? 0,
      );
    }).toList(growable: false);
  }

  @override
  Future<void> deleteCachedLyrics(String trackId) async {
    await initialize();
    _requireDb.execute('DELETE FROM lyrics_cache WHERE track_id = ?;', [trackId]);
  }

  @override
  Future<void> saveCachedLyrics({
    required String trackId,
    required String rawLrc,
    required String sourceLabel,
    required bool isSynced,
    bool isInstrumental = false,
    int offsetMs = 0,
    String? translatedLrc,
    int? updatedAtMs,
  }) async {
    await initialize();
    _requireDb.execute(
      '''
      INSERT INTO lyrics_cache (
        track_id, raw_lrc, source_label, is_synced,
        is_instrumental, offset_ms, translated_lrc, updated_at_ms
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(track_id) DO UPDATE SET
        raw_lrc = excluded.raw_lrc,
        source_label = excluded.source_label,
        is_synced = excluded.is_synced,
        is_instrumental = excluded.is_instrumental,
        offset_ms = excluded.offset_ms,
        translated_lrc = excluded.translated_lrc,
        updated_at_ms = excluded.updated_at_ms;
      ''',
      [
        trackId,
        rawLrc,
        sourceLabel,
        isSynced ? 1 : 0,
        isInstrumental ? 1 : 0,
        offsetMs,
        translatedLrc,
        updatedAtMs ?? DateTime.now().toUtc().millisecondsSinceEpoch,
      ],
    );
  }

  @override
  Future<String?> getCoverCacheDirectory() async {
    await initialize();
    return _coverCacheDir;
  }

  @override
  Future<String?> getDownloadsDirectory() async {
    await initialize();
    return _downloadsDir;
  }

  @override
  Future<String?> getSyncedAudioDirectory() async {
    await initialize();
    return _syncedAudioDir;
  }

  @override
  Future<void> dispose() async {
    _db?.close();
    _db = null;
    _initialized = false;
  }
}

/// Lightweight in-memory repository for pure Dart/Widget tests without disk I/O.
class InMemoryLibraryRepository implements LibraryRepository {
  @override
  bool get isInMemory => true;

  final Map<String, AudioTrack> _tracks = {};
  final Set<String> _folders = {};
  final Map<String, String> _settings = {};
  final Map<String, CachedLyricsRecord> _lyrics = {};
  final Map<String, PlaylistRecord> _playlists = {};

  @override
  Future<void> initialize() async {}

  @override
  Future<List<AudioTrack>> getAllTracks() async =>
      _tracks.values.toList(growable: false);

  @override
  Future<void> upsertTracks(List<AudioTrack> tracks) async {
    for (final t in tracks) {
      _tracks[t.id] = t;
    }
  }

  @override
  Future<void> deleteTrack(String trackId) async {
    _tracks.remove(trackId);
    for (final entry in _playlists.entries.toList()) {
      final filtered =
          entry.value.trackIds.where((id) => id != trackId).toList(growable: false);
      _playlists[entry.key] = PlaylistRecord(
        id: entry.value.id,
        name: entry.value.name,
        trackIds: filtered,
        updatedAtMs: entry.value.updatedAtMs,
      );
    }
  }

  @override
  Future<void> clearTracks() async {
    _tracks.clear();
  }

  @override
  Future<List<PlaylistRecord>> getPlaylists() async =>
      _playlists.values.toList(growable: false);

  @override
  Future<PlaylistRecord> createPlaylist(String name) async {
    final clean = name.trim().isEmpty ? 'Untitled Playlist' : name.trim();
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final id = 'pl_${nowMs}_${_playlists.length}';
    final rec = PlaylistRecord(
      id: id,
      name: clean,
      trackIds: const [],
      updatedAtMs: nowMs,
    );
    _playlists[id] = rec;
    return rec;
  }

  @override
  Future<void> deletePlaylist(String playlistId) async =>
      _playlists.remove(playlistId);

  @override
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    final pl = _playlists[playlistId];
    if (pl == null || pl.trackIds.contains(trackId)) return;
    _playlists[playlistId] = PlaylistRecord(
      id: pl.id,
      name: pl.name,
      trackIds: [...pl.trackIds, trackId],
      updatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
  }

  @override
  Future<void> removeTrackFromPlaylist(String playlistId, String trackId) async {
    final pl = _playlists[playlistId];
    if (pl == null) return;
    _playlists[playlistId] = PlaylistRecord(
      id: pl.id,
      name: pl.name,
      trackIds: pl.trackIds.where((id) => id != trackId).toList(growable: false),
      updatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
  }

  @override
  Future<List<String>> getWatchedFolders() async =>
      _folders.toList(growable: false);

  @override
  Future<void> addWatchedFolder(String folderPath) async =>
      _folders.add(p.normalize(folderPath));

  @override
  Future<void> removeWatchedFolder(String folderPath) async =>
      _folders.remove(p.normalize(folderPath));

  @override
  Future<String?> getSetting(String key) async => _settings[key];

  @override
  Future<void> setSetting(String key, String value) async =>
      _settings[key] = value;

  @override
  Future<CachedLyricsRecord?> getCachedLyrics(String trackId) async =>
      _lyrics[trackId];

  @override
  Future<List<CachedLyricsRecord>> getAllCachedLyrics() async =>
      _lyrics.values.toList(growable: false);

  @override
  Future<void> deleteCachedLyrics(String trackId) async {
    _lyrics.remove(trackId);
  }

  @override
  Future<void> saveCachedLyrics({
    required String trackId,
    required String rawLrc,
    required String sourceLabel,
    required bool isSynced,
    bool isInstrumental = false,
    int offsetMs = 0,
    String? translatedLrc,
    int? updatedAtMs,
  }) async {
    _lyrics[trackId] = CachedLyricsRecord(
      trackId: trackId,
      rawLrc: rawLrc,
      sourceLabel: sourceLabel,
      isSynced: isSynced,
      isInstrumental: isInstrumental,
      offsetMs: offsetMs,
      translatedLrc: translatedLrc,
      updatedAtMs: updatedAtMs ?? DateTime.now().toUtc().millisecondsSinceEpoch,
    );
  }

  @override
  Future<String?> getCoverCacheDirectory() async => null;

  @override
  Future<String?> getDownloadsDirectory() async => null;

  @override
  Future<String?> getSyncedAudioDirectory() async => null;

  @override
  Future<void> dispose() async {}
}
