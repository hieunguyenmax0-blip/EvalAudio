import 'dart:async';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/media_kit_audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/library/local_scanner.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Provides the active [AudioEngineService]. Override in tests with a fake.
final audioEngineProvider = Provider<AudioEngineService>((ref) {
  final engine = MediaKitAudioEngine();
  ref.onDispose(() {
    unawaited(engine.dispose());
  });
  return engine;
});

/// Provides persistent SQLite library storage. Override in tests with
/// [InMemoryLibraryRepository] or [SqliteLibraryRepository.inMemory].
final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  final repo = SqliteLibraryRepository();
  ref.onDispose(() {
    unawaited(repo.dispose());
  });
  return repo;
});

final localScannerProvider = Provider<LocalAudioScanner>((ref) {
  return const LocalAudioScanner();
});

final playerControllerProvider =
    NotifierProvider<PlayerController, EvalPlayerState>(PlayerController.new);

/// Mediates between [AudioEngineService], [LibraryRepository], and Bento UI.
class PlayerController extends Notifier<EvalPlayerState> {
  static const _kVolumeSettingKey = 'player_volume';

  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _disposed = false;

  AudioEngineService get _engine => ref.read(audioEngineProvider);
  LibraryRepository get _repository => ref.read(libraryRepositoryProvider);
  LocalAudioScanner get _scanner => ref.read(localScannerProvider);

  @override
  EvalPlayerState build() {
    _disposed = false;
    _cancelSubscriptions();
    _bindEngineStreams();
    ref.onDispose(() {
      _disposed = true;
      _cancelSubscriptions();
    });

    unawaited(_hydrateFromDatabase());
    return const EvalPlayerState();
  }

  Future<void> _hydrateFromDatabase() async {
    try {
      await _repository.initialize();
      final savedTracks = await _repository.getAllTracks();
      final savedFolders = await _repository.getWatchedFolders();
      final savedVolumeRaw = await _repository.getSetting(_kVolumeSettingKey);
      final savedVolume =
          double.tryParse(savedVolumeRaw ?? '')?.clamp(0.0, 1.0) ?? 0.85;

      if (_disposed) return;

      await _engine.setVolume(savedVolume);
      if (_disposed) return;

      state = state.copyWith(
        libraryTracks: savedTracks,
        queue: savedTracks,
        watchedFolders: savedFolders,
        volume: savedVolume,
        isHydrated: true,
      );
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        isHydrated: true,
        lastError: 'Failed to load local SQLite library: $e',
      );
    }
  }

  void _bindEngineStreams() {
    _subscriptions.add(
      _engine.playingStream.listen((playing) {
        if (!_disposed) state = state.copyWith(isPlaying: playing);
      }),
    );

    _subscriptions.add(
      _engine.positionStream.listen((pos) {
        if (!_disposed) state = state.copyWith(position: pos);
      }),
    );

    _subscriptions.add(
      _engine.durationStream.listen((dur) {
        if (!_disposed) state = state.copyWith(duration: dur);
      }),
    );

    _subscriptions.add(
      _engine.volumeStream.listen((vol) {
        if (!_disposed) state = state.copyWith(volume: vol);
      }),
    );

    _subscriptions.add(
      _engine.currentIndexStream.listen((idx) {
        if (!_disposed && idx >= 0 && idx < state.queue.length) {
          state = state.copyWith(currentIndex: idx);
        }
      }),
    );

    _subscriptions.add(
      _engine.techSpecsStream.listen((specs) {
        if (!_disposed) state = state.copyWith(techSpecs: specs);
      }),
    );

    _subscriptions.add(
      _engine.errorStream.listen((error) {
        if (!_disposed && error.trim().isNotEmpty) {
          state = state.copyWith(lastError: error);
        }
      }),
    );
  }

  void _cancelSubscriptions() {
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
  }

  /// Loads tracks into active playback queue and persists them into SQLite.
  Future<void> loadTracks(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
    bool persistToLibrary = true,
  }) async {
    if (tracks.isEmpty) return;

    if (persistToLibrary) {
      await _repository.upsertTracks(tracks);
    }
    final allLibraryTracks =
        persistToLibrary ? await _repository.getAllTracks() : state.libraryTracks;
    if (_disposed) return;

    final safeIndex = initialIndex.clamp(0, tracks.length - 1);
    final selected = tracks[safeIndex];

    state = state.copyWith(
      libraryTracks:
          allLibraryTracks.isEmpty ? List.unmodifiable(tracks) : allLibraryTracks,
      queue: List.unmodifiable(tracks),
      currentIndex: safeIndex,
      position: Duration.zero,
      techSpecs: AudioTechSpecs(
        codec: selected.extension,
        sampleRateHz: selected.sampleRateHz,
        bitrateBps: selected.bitrateBps?.toDouble(),
      ),
      clearError: true,
    );

    await _engine.setQueue(tracks, initialIndex: safeIndex);
  }

  Future<void> pickLocalFiles() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Select Lossless / Audio Files',
        type: FileType.custom,
        allowedExtensions: kSupportedAudioExtensions,
      );
      if (files.isEmpty) return;

      final paths = files
          .map((f) => f.path)
          .whereType<String>()
          .where((path) => path.isNotEmpty)
          .toList(growable: false);
      if (paths.isEmpty) return;

      state = state.copyWith(isScanning: true, clearError: true);
      final coverDir = await _repository.getCoverCacheDirectory();
      final result = await _scanner.scanFilesInIsolate(
        paths,
        coverCacheDir: coverDir,
      );

      if (_disposed) return;
      state = state.copyWith(
        isScanning: false,
        lastScanElapsedMs: result.elapsedMs,
      );

      await loadTracks(result.tracks, initialIndex: 0);
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        isScanning: false,
        lastError: 'Unable to open audio files: $e',
      );
    }
  }

  Future<void> pickMusicFolder() async {
    try {
      final uri = await FilePicker.pickDirectory(
        dialogTitle: 'Select Music Folder',
      );
      if (uri == null) return;

      final folderPath = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
      await scanAndImportFolder(folderPath);
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        isScanning: false,
        lastError: 'Folder scan failed: $e',
      );
    }
  }

  Future<void> scanAndImportFolder(String folderPath) async {
    state = state.copyWith(isScanning: true, clearError: true);
    try {
      final coverDir = await _repository.getCoverCacheDirectory();
      final result = await _scanner.scanDirectoryInIsolate(
        folderPath,
        coverCacheDir: coverDir,
      );

      if (_disposed) return;
      state = state.copyWith(
        isScanning: false,
        lastScanElapsedMs: result.elapsedMs,
      );

      if (result.tracks.isEmpty) {
        state = state.copyWith(
          lastError: 'No supported audio files found in selected folder.',
        );
        return;
      }

      await _repository.addWatchedFolder(folderPath);
      final updatedFolders = await _repository.getWatchedFolders();
      if (_disposed) return;

      state = state.copyWith(watchedFolders: updatedFolders);
      await loadTracks(result.tracks, initialIndex: 0);
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        isScanning: false,
        lastError: 'Background folder scan failed: $e',
      );
    }
  }

  Future<void> rescanWatchedFolders() async {
    if (state.watchedFolders.isEmpty || state.isScanning) return;
    state = state.copyWith(isScanning: true, clearError: true);
    try {
      final coverDir = await _repository.getCoverCacheDirectory();
      var totalElapsedMs = 0;
      final collected = <AudioTrack>[];

      for (final folder in state.watchedFolders) {
        final result = await _scanner.scanDirectoryInIsolate(
          folder,
          coverCacheDir: coverDir,
        );
        totalElapsedMs += result.elapsedMs;
        collected.addAll(result.tracks);
      }

      await _repository.upsertTracks(collected);
      final allTracks = await _repository.getAllTracks();
      if (_disposed) return;

      state = state.copyWith(
        libraryTracks: allTracks,
        isScanning: false,
        lastScanElapsedMs: totalElapsedMs,
      );
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        isScanning: false,
        lastError: 'Rescan failed: $e',
      );
    }
  }

  Future<void> clearLibrary() async {
    await stop();
    await _repository.clearTracks();
    if (_disposed) return;
    state = state.copyWith(
      libraryTracks: const [],
      queue: const [],
      currentIndex: -1,
      searchQuery: '',
      techSpecs: const AudioTechSpecs(),
      clearError: true,
    );
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setFilterMode(LibraryFilterMode mode) {
    state = state.copyWith(filterMode: mode);
  }

  Future<void> playFromFilteredLibrary(int filteredIndex) async {
    final visible = state.filteredLibraryTracks;
    if (filteredIndex < 0 || filteredIndex >= visible.length) return;
    await loadTracks(
      visible,
      initialIndex: filteredIndex,
      persistToLibrary: false,
    );
  }

  Future<void> playOrPause() async {
    if (!state.hasTrack) {
      final visible = state.filteredLibraryTracks;
      if (visible.isNotEmpty) {
        await playFromFilteredLibrary(0);
      }
      return;
    }
    await _engine.playOrPause();
  }

  Future<void> stop() async {
    await _engine.stop();
    if (_disposed) return;
    state = state.copyWith(
      isPlaying: false,
      position: Duration.zero,
    );
  }

  Future<void> seek(Duration position) async {
    if (!state.hasTrack) return;
    state = state.copyWith(position: position);
    await _engine.seek(position);
  }

  Future<void> next() async {
    if (state.queue.isEmpty) return;
    await _engine.next();
  }

  Future<void> previous() async {
    if (state.queue.isEmpty) return;
    await _engine.previous();
  }

  Future<void> playIndex(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    final selected = state.queue[index];
    state = state.copyWith(
      currentIndex: index,
      techSpecs: AudioTechSpecs(
        codec: selected.extension,
        sampleRateHz: selected.sampleRateHz,
        bitrateBps: selected.bitrateBps?.toDouble(),
      ),
      clearError: true,
    );
    await _engine.jumpToIndex(index);
    await _engine.play();
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    state = state.copyWith(volume: clamped);
    await _engine.setVolume(clamped);
    unawaited(_repository.setSetting(_kVolumeSettingKey, clamped.toString()));
  }

  Future<void> toggleShuffle() async {
    final nextValue = !state.isShuffle;
    state = state.copyWith(isShuffle: nextValue);
    await _engine.setShuffle(nextValue);
  }

  Future<void> cycleLoopMode() async {
    final nextMode = switch (state.loopMode) {
      EvalLoopMode.off => EvalLoopMode.all,
      EvalLoopMode.all => EvalLoopMode.one,
      EvalLoopMode.one => EvalLoopMode.off,
    };
    state = state.copyWith(loopMode: nextMode);
    await _engine.setLoopMode(nextMode);
  }

  void dismissError() {
    state = state.copyWith(clearError: true);
  }
}
