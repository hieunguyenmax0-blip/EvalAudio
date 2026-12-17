import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// Persistence contract for EvalAudio's local music library and state.
abstract class LibraryRepository {
  Future<void> initialize();
  Future<List<AudioTrack>> getAllTracks();
  Future<void> upsertTracks(List<AudioTrack> tracks);
  Future<void> clearTracks();
  Future<List<String>> getWatchedFolders();
  Future<void> addWatchedFolder(String folderPath);
  Future<void> removeWatchedFolder(String folderPath);
  Future<String?> getSetting(String key);
  Future<void> setSetting(String key, String value);
  Future<String?> getCoverCacheDirectory();
  Future<void> dispose();
}

/// Native SQLite implementation (WAL mode + batched transactions + schema
/// migrations) for fast, persistent local-first Hi-Res libraries.
class SqliteLibraryRepository implements LibraryRepository {
  SqliteLibraryRepository({Database? database, String? coverCacheDir})
      : _db = database,
        _coverCacheDir = coverCacheDir;

  /// Creates an in-memory SQLite instance ideal for fast unit/integration tests.
  factory SqliteLibraryRepository.inMemory({String? coverCacheDir}) {
    final repo = SqliteLibraryRepository(
      database: sqlite3.openInMemory(),
      coverCacheDir: coverCacheDir,
    );
    repo._migrate(repo._db!);
    return repo;
  }

  Database? _db;
  String? _coverCacheDir;
  bool _initialized = false;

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
      await Directory(_coverCacheDir!).create(recursive: true);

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
        updated_at_ms INTEGER NOT NULL
      );
    ''');

    // Non-destructive migration for existing Week 2 databases missing `genre`.
    final columns = db.select('PRAGMA table_info(tracks);');
    final hasGenreColumn = columns.any((col) => col['name'] == 'genre');
    if (!hasGenreColumn) {
      db.execute('ALTER TABLE tracks ADD COLUMN genre TEXT;');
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
  }

  @override
  Future<List<AudioTrack>> getAllTracks() async {
    await initialize();
    final rows = _requireDb.select('''
      SELECT id, path, title, artist, album, extension, duration_ms,
             cover_art_path, genre, sample_rate_hz, bitrate_bps, track_number,
             file_modified_ms
      FROM tracks
      ORDER BY LOWER(album) ASC,
               COALESCE(track_number, 999999) ASC,
               LOWER(title) ASC;
    ''');

    return rows.map((row) {
      final durationMs = row['duration_ms'] as int?;
      return AudioTrack(
        id: row['id'] as String,
        path: row['path'] as String,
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
      );
    }).toList(growable: false);
  }

  @override
  Future<void> upsertTracks(List<AudioTrack> tracks) async {
    if (tracks.isEmpty) return;
    await initialize();
    final db = _requireDb;
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    final stmt = db.prepare('''
      INSERT INTO tracks (
        id, path, title, artist, album, extension, duration_ms,
        cover_art_path, genre, sample_rate_hz, bitrate_bps, track_number,
        file_modified_ms, updated_at_ms
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
          nowMs,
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
  Future<void> clearTracks() async {
    await initialize();
    _requireDb.execute('DELETE FROM tracks;');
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
  Future<String?> getCoverCacheDirectory() async {
    await initialize();
    return _coverCacheDir;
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
  final Map<String, AudioTrack> _tracks = {};
  final Set<String> _folders = {};
  final Map<String, String> _settings = {};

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
  Future<void> clearTracks() async => _tracks.clear();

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
  Future<String?> getCoverCacheDirectory() async => null;

  @override
  Future<void> dispose() async {}
}
