import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/media_kit_audio_engine.dart';
import 'package:eval_audio/core/audio/smart_shuffle.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/library/local_scanner.dart';
import 'package:eval_audio/core/lyrics/lyrics_service.dart';
import 'package:eval_audio/core/metadata/metadata_extractor.dart';
import 'package:eval_audio/core/metadata/metadata_lookup_service.dart';
import 'package:eval_audio/core/splitter/ffmpeg_splitter_service.dart';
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

final metadataLookupProvider = Provider<MetadataLookupService>((ref) {
  final service = MetadataLookupService();
  ref.onDispose(service.dispose);
  return service;
});

final lyricsServiceProvider = Provider<LyricsService>((ref) {
  final service = LyricsService(repository: ref.read(libraryRepositoryProvider));
  ref.onDispose(service.dispose);
  return service;
});

final ffmpegSplitterProvider = Provider<FfmpegSplitterService>((ref) {
  return FfmpegSplitterService();
});

/// Injectable PRNG so Smart Shuffle tests can run deterministically.
final shuffleRandomProvider = Provider<Random>((ref) => Random());

final playerControllerProvider =
    NotifierProvider<PlayerController, EvalPlayerState>(PlayerController.new);

/// Mediates between [AudioEngineService], [LibraryRepository], and Bento UI.
class PlayerController extends Notifier<EvalPlayerState> {
  static const _kVolumeSettingKey = 'player_volume';
  static const _kPlaybackRateKey = 'playback_rate';
  static const _kReplayGainSettingKey = 'replaygain_mode';
  static const _kExclusiveAudioKey = 'wasapi_exclusive';
  static const _kCrossfadeSecondsKey = 'crossfade_seconds';

  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _disposed = false;

  AudioEngineService get _engine => ref.read(audioEngineProvider);
  LibraryRepository get _repository => ref.read(libraryRepositoryProvider);
  LocalAudioScanner get _scanner => ref.read(localScannerProvider);
  Random get _random => ref.read(shuffleRandomProvider);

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
      final savedRateRaw = await _repository.getSetting(_kPlaybackRateKey);
      final savedRgRaw = await _repository.getSetting(_kReplayGainSettingKey);
      final savedExclRaw = await _repository.getSetting(_kExclusiveAudioKey);
      final savedFadeRaw = await _repository.getSetting(_kCrossfadeSecondsKey);

      final savedVolume =
          double.tryParse(savedVolumeRaw ?? '')?.clamp(0.0, 1.0) ?? 0.85;
      final savedRate =
          double.tryParse(savedRateRaw ?? '')?.clamp(0.5, 3.0) ?? 1.0;
      final savedRg = EvalReplayGainMode.values.firstWhere(
        (m) => m.name == savedRgRaw,
        orElse: () => EvalReplayGainMode.track,
      );
      final savedExcl = savedExclRaw == 'true';
      final savedFade = int.tryParse(savedFadeRaw ?? '') ?? 0;

      if (_disposed) return;

      await _engine.setVolume(savedVolume);
      await _engine.setPlaybackRate(savedRate);
      await _engine.setReplayGainMode(savedRg);
      await _engine.setExclusiveAudio(savedExcl);
      await _engine.setCrossfadeSeconds(savedFade);
      if (_disposed) return;

      state = state.copyWith(
        libraryTracks: savedTracks,
        originalQueue: savedTracks,
        queue: savedTracks,
        watchedFolders: savedFolders,
        volume: savedVolume,
        playbackRate: savedRate,
        replayGainMode: savedRg,
        exclusiveAudio: savedExcl,
        crossfadeSeconds: savedFade,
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
      _engine.completedStream.listen((completed) {
        if (_disposed || !completed) return;
        unawaited(_handlePlaybackCompleted());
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
        if (_disposed || idx < 0 || idx >= state.queue.length) return;
        if (idx == state.currentIndex) return;

        final nextTrack = state.queue[idx];
        state = state.copyWith(
          currentIndex: idx,
          techSpecs: AudioTechSpecs(
            codec: nextTrack.extension,
            sampleRateHz: nextTrack.sampleRateHz,
            bitrateBps: nextTrack.bitrateBps?.toDouble(),
          ),
        );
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

  Future<void> _handlePlaybackCompleted() async {
    if (!state.isShuffle || state.loopMode != EvalLoopMode.all) return;
    if (state.originalQueue.length <= 1) return;

    final freshShuffled = SmartShuffleEngine.generateFreshCycle(
      tracks: state.originalQueue,
      avoidFirstId: state.currentTrack?.id,
      random: _random,
    );

    state = state.copyWith(
      queue: freshShuffled,
      currentIndex: 0,
      position: Duration.zero,
    );
    await _engine.setQueue(freshShuffled, initialIndex: 0);
  }

  void _cancelSubscriptions() {
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
  }

  /// Loads tracks into active playback queue and persists them into SQLite.
  /// Honors [state.isShuffle] using [SmartShuffleEngine] so emotional pacing
  /// stays smooth and artists don't clump together.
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

    final safeOriginalIndex = initialIndex.clamp(0, tracks.length - 1);
    final selected = tracks[safeOriginalIndex];
    final originalOrder = List<AudioTrack>.unmodifiable(tracks);

    final activeQueue = state.isShuffle && tracks.length > 1
        ? SmartShuffleEngine.generate(
            tracks: originalOrder,
            anchorTrack: selected,
            random: _random,
          )
        : originalOrder;
    final activeIndex = state.isShuffle && tracks.length > 1
        ? 0
        : safeOriginalIndex;

    state = state.copyWith(
      libraryTracks:
          allLibraryTracks.isEmpty ? originalOrder : allLibraryTracks,
      originalQueue: originalOrder,
      queue: activeQueue,
      currentIndex: activeIndex,
      position: Duration.zero,
      techSpecs: AudioTechSpecs(
        codec: selected.extension,
        sampleRateHz: selected.sampleRateHz,
        bitrateBps: selected.bitrateBps?.toDouble(),
      ),
      clearError: true,
    );

    await _engine.setQueue(activeQueue, initialIndex: activeIndex);
  }

  /// Imports dropped audio files and/or folders directly from Windows Explorer.
  Future<void> importDroppedPaths(List<String> droppedPaths) async {
    if (droppedPaths.isEmpty || state.isScanning) return;

    state = state.copyWith(isScanning: true, clearError: true);
    try {
      final coverDir = await _repository.getCoverCacheDirectory();
      final collectedTracks = <AudioTrack>[];
      final looseAudioFiles = <String>[];
      var totalElapsedMs = 0;

      for (final rawPath in droppedPaths) {
        final type = FileSystemEntity.typeSync(rawPath);
        if (type == FileSystemEntityType.directory) {
          final result = await _scanner.scanDirectoryInIsolate(
            rawPath,
            coverCacheDir: coverDir,
          );
          totalElapsedMs += result.elapsedMs;
          if (result.tracks.isNotEmpty) {
            await _repository.addWatchedFolder(rawPath);
            collectedTracks.addAll(result.tracks);
          }
        } else if (type == FileSystemEntityType.file &&
            _scanner.isSupportedAudioFile(rawPath)) {
          looseAudioFiles.add(rawPath);
        }
      }

      if (looseAudioFiles.isNotEmpty) {
        final result = await _scanner.scanFilesInIsolate(
          looseAudioFiles,
          coverCacheDir: coverDir,
        );
        totalElapsedMs += result.elapsedMs;
        collectedTracks.addAll(result.tracks);
      }

      final updatedFolders = await _repository.getWatchedFolders();
      if (_disposed) return;

      state = state.copyWith(
        isScanning: false,
        watchedFolders: updatedFolders,
        lastScanElapsedMs: totalElapsedMs,
      );

      if (collectedTracks.isEmpty) {
        state = state.copyWith(
          lastError: 'Dropped items contain no supported audio files.',
        );
        return;
      }

      await loadTracks(collectedTracks, initialIndex: 0);
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        isScanning: false,
        lastError: 'Drag & drop import failed: $e',
      );
    }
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
      originalQueue: const [],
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

    final isAtEnd = state.currentIndex >= state.queue.length - 1;
    if (state.isShuffle && isAtEnd && state.originalQueue.length > 1) {
      final fresh = SmartShuffleEngine.generateFreshCycle(
        tracks: state.originalQueue,
        avoidFirstId: state.currentTrack?.id,
        random: _random,
      );
      state = state.copyWith(
        queue: fresh,
        currentIndex: 0,
        position: Duration.zero,
      );
      await _engine.setQueue(fresh, initialIndex: 0);
      return;
    }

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

  Future<void> adjustVolume(double delta) => setVolume(state.volume + delta);

  /// Sets playback speed smoothly from `0.5x` to `3.0x` (with pitch correction).
  Future<void> setPlaybackRate(double rate) async {
    final clamped = ((rate.clamp(0.5, 3.0)) * 20).round() / 20.0;
    state = state.copyWith(playbackRate: clamped);
    await _engine.setPlaybackRate(clamped);
    unawaited(_repository.setSetting(_kPlaybackRateKey, clamped.toString()));
  }

  /// Toggles Smart Balanced Shuffle cleanly without interrupting audio.
  Future<void> toggleShuffle() async {
    final nextShuffle = !state.isShuffle;
    final currentTrack = state.currentTrack;
    final baseOrder = state.originalQueue.isNotEmpty
        ? state.originalQueue
        : state.queue;

    if (currentTrack == null || baseOrder.length <= 1) {
      state = state.copyWith(isShuffle: nextShuffle);
      return;
    }

    if (nextShuffle) {
      final shuffled = SmartShuffleEngine.generate(
        tracks: baseOrder,
        anchorTrack: currentTrack,
        random: _random,
      );
      state = state.copyWith(
        isShuffle: true,
        originalQueue: baseOrder,
        queue: shuffled,
        currentIndex: 0,
      );
      await _engine.replaceQueueKeepingCurrent(shuffled, currentIndex: 0);
      await _syncEngineLoopMode();
    } else {
      final restoredIndex =
          baseOrder.indexWhere((t) => t.id == currentTrack.id);
      final safeIndex = restoredIndex >= 0 ? restoredIndex : 0;
      state = state.copyWith(
        isShuffle: false,
        queue: baseOrder,
        currentIndex: safeIndex,
      );
      await _engine.replaceQueueKeepingCurrent(
        baseOrder,
        currentIndex: safeIndex,
      );
      await _syncEngineLoopMode();
    }
  }

  Future<void> cycleLoopMode() async {
    final nextMode = switch (state.loopMode) {
      EvalLoopMode.off => EvalLoopMode.all,
      EvalLoopMode.all => EvalLoopMode.one,
      EvalLoopMode.one => EvalLoopMode.off,
    };
    state = state.copyWith(loopMode: nextMode);
    await _syncEngineLoopMode();
  }

  Future<void> cycleCrossfade() async {
    final nextSeconds = switch (state.crossfadeSeconds) {
      0 => 2,
      2 => 4,
      _ => 0,
    };
    state = state.copyWith(crossfadeSeconds: nextSeconds);
    await _engine.setCrossfadeSeconds(nextSeconds);
    unawaited(
      _repository.setSetting(_kCrossfadeSecondsKey, nextSeconds.toString()),
    );
  }

  Future<void> cycleReplayGain() async {
    final nextMode = switch (state.replayGainMode) {
      EvalReplayGainMode.off => EvalReplayGainMode.track,
      EvalReplayGainMode.track => EvalReplayGainMode.album,
      EvalReplayGainMode.album => EvalReplayGainMode.off,
    };
    state = state.copyWith(replayGainMode: nextMode);
    await _engine.setReplayGainMode(nextMode);
    unawaited(
      _repository.setSetting(_kReplayGainSettingKey, nextMode.name),
    );
  }

  Future<void> toggleExclusiveAudio() async {
    final nextExclusive = !state.exclusiveAudio;
    state = state.copyWith(exclusiveAudio: nextExclusive);
    await _engine.setExclusiveAudio(nextExclusive);
    unawaited(
      _repository.setSetting(_kExclusiveAudioKey, nextExclusive.toString()),
    );
  }

  Future<void> _syncEngineLoopMode() {
    if (state.isShuffle && state.loopMode == EvalLoopMode.all) {
      return _engine.setLoopMode(EvalLoopMode.off);
    }
    return _engine.setLoopMode(state.loopMode);
  }

  void dismissError() {
    state = state.copyWith(clearError: true);
  }

  /// Saves edited/auto-tagged metadata into SQLite, updates active playback
  /// queues without interrupting audio, and optionally writes tags to disk.
  Future<bool> updateTrackMetadata(
    AudioTrack updatedTrack, {
    bool writeToFile = false,
  }) async {
    await _repository.upsertTracks([updatedTrack]);
    var wroteFile = false;
    if (writeToFile && !updatedTrack.isRemoteStream) {
      wroteFile = MetadataExtractor.writeTagsToFile(updatedTrack);
    }
    if (_disposed) return wroteFile;

    List<AudioTrack> replaceIn(List<AudioTrack> list) {
      return list
          .map((t) => t.id == updatedTrack.id ? updatedTrack : t)
          .toList(growable: false);
    }

    state = state.copyWith(
      libraryTracks: replaceIn(state.libraryTracks),
      originalQueue: replaceIn(state.originalQueue),
      queue: replaceIn(state.queue),
      clearError: true,
    );
    return wroteFile;
  }

  /// Scans newly split album files in a background Isolate, attaches extracted
  /// 1:1 album cover art when present, saves to SQLite, and starts playback.
  Future<void> importSplitAlbum(
    List<String> outputFilePaths, {
    String? albumCoverPath,
  }) async {
    if (outputFilePaths.isEmpty) return;

    state = state.copyWith(isScanning: true, clearError: true);
    try {
      final coverDir = await _repository.getCoverCacheDirectory();
      final result = await _scanner.scanFilesInIsolate(
        outputFilePaths,
        coverCacheDir: coverDir,
      );
      if (_disposed) return;

      final tracks = result.tracks.map((t) {
        if (!t.hasCoverArt && albumCoverPath != null) {
          return t.copyWith(coverArtPath: albumCoverPath);
        }
        return t;
      }).toList(growable: false);

      state = state.copyWith(
        isScanning: false,
        lastScanElapsedMs: result.elapsedMs,
      );

      await loadTracks(tracks, initialIndex: 0, persistToLibrary: true);
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        isScanning: false,
        lastError: 'Failed to import split album: $e',
      );
    }
  }
}
