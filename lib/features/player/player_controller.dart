import 'dart:async';
import 'dart:convert';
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
import 'package:eval_audio/core/platform/android_media_bridge.dart';
import 'package:eval_audio/core/settings/settings_store.dart';
import 'package:eval_audio/core/splitter/ffmpeg_splitter_service.dart';
import 'package:eval_audio/core/sync/lan_sync_client.dart';
import 'package:eval_audio/core/sync/lan_sync_server.dart';
import 'package:eval_audio/core/sync/sync_models.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/features/settings/settings_models.dart';
import 'package:eval_audio/ui/theme/cover_color_extractor.dart';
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

final platformMediaBridgeProvider = Provider<PlatformMediaBridge>((ref) {
  final bridge = AndroidPlatformMediaBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});

/// Provides physical dual-file settings persistence (`shared_settings.json` +
/// `local_settings.json`), automatically falling back to [InMemorySettingsStore]
/// when running under an in-memory test [LibraryRepository].
final settingsStoreProvider = Provider<SettingsStore>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  if (repo.isInMemory) {
    return InMemorySettingsStore();
  }
  return JsonFileSettingsStore();
});

final lanSyncServerProvider = Provider<LanSyncServer>((ref) {
  final server = LanSyncServer(
    repository: ref.read(libraryRepositoryProvider),
    settingsStore: ref.read(settingsStoreProvider),
    onHostDataChanged: () async {
      final ctrl = ref.read(playerControllerProvider.notifier);
      await ctrl.reloadLibraryFromDatabase();
      await ctrl.reloadSharedSettingsFromStore();
    },
  );
  ref.onDispose(() {
    unawaited(server.stop());
  });
  return server;
});

final lanSyncClientProvider = Provider<LanSyncClient>((ref) {
  final client = LanSyncClient();
  ref.onDispose(client.dispose);
  return client;
});

/// Injectable PRNG so Smart Shuffle tests can run deterministically.
final shuffleRandomProvider = Provider<Random>((ref) => Random());

final playerControllerProvider =
    NotifierProvider<PlayerController, EvalPlayerState>(PlayerController.new);

/// Async dynamic cover-art color palette provider feeding [AmbientGlowBackdrop].
final ambientPaletteProvider = FutureProvider<AmbientPalette>((ref) async {
  final coverPath = ref.watch(
    playerControllerProvider.select((s) => s.currentTrack?.coverArtPath),
  );
  final isLossless = ref.watch(
    playerControllerProvider.select((s) => s.currentTrack?.isLossless ?? false),
  );
  return CoverColorExtractor.extractFromFile(coverPath, isLossless: isLossless);
});

/// Mediates between [AudioEngineService], [LibraryRepository], and Bento UI.
class PlayerController extends Notifier<EvalPlayerState> {
  static const _kVolumeSettingKey = 'player_volume';
  static const _kPlaybackRateKey = 'playback_rate';
  static const _kReplayGainSettingKey = 'replaygain_mode';
  static const _kExclusiveAudioKey = 'wasapi_exclusive';
  static const _kCrossfadeSecondsKey = 'crossfade_seconds';
  static const _kGaplessKey = 'gapless_playback';
  static const _kMonoAudioKey = 'mono_audio';
  static const _kAudioDeviceKey = 'audio_output_device';
  static const _kEqEnabledKey = 'eq_enabled';
  static const _kEqPresetKey = 'eq_preset_id';
  static const _kEqBandsKey = 'eq_bands_db';
  static const _kAmbientGlowKey = 'ambient_glow_enabled';
  static const _kThemeSurfaceKey = 'theme_surface_mode';
  static const _kAlbumArtStyleKey = 'album_art_style';
  static const _kLyricsFontScaleKey = 'lyrics_font_scale';
  static const _kLyricsAlignmentKey = 'lyrics_alignment';
  static const _kHapticsEnabledKey = 'haptics_enabled';
  static const _kAutoScanKey = 'auto_scan_startup';
  static const _kPreloadNextKey = 'preload_next_track';
  static const _kWifiOnlySyncKey = 'wifi_only_sync';
  static const _kResumeDevicesKey = 'resume_across_devices';
  static const _kPauseHistoryKey = 'pause_history';
  static const _kRecentHistoryKey = 'recent_track_ids';

  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _disposed = false;
  DateTime? _lastMediaPositionSync;
  DateTime? _lastResumePersist;
  double? _preDuckVolume;
  Timer? _sleepTimer;
  bool _hasUserMutatedSettings = false;
  SharedSettingsDoc _sharedSettings = SharedSettingsDoc.defaults();
  LocalSettingsDoc _localSettings = LocalSettingsDoc.defaults();

  AudioEngineService get _engine => ref.read(audioEngineProvider);
  LibraryRepository get _repository => ref.read(libraryRepositoryProvider);
  SettingsStore get _settingsStore => ref.read(settingsStoreProvider);
  LocalAudioScanner get _scanner => ref.read(localScannerProvider);
  Random get _random => ref.read(shuffleRandomProvider);
  PlatformMediaBridge get _mediaBridge => ref.read(platformMediaBridgeProvider);

  @override
  EvalPlayerState build() {
    _disposed = false;
    _cancelSubscriptions();
    _bindEngineStreams();
    ref.onDispose(() {
      _disposed = true;
      _sleepTimer?.cancel();
      _cancelSubscriptions();
    });

    unawaited(_hydrateFromDatabase());
    return const EvalPlayerState();
  }

  Future<void> _hydrateFromDatabase() async {
    try {
      await _repository.initialize();
      final savedTracks = await _repository.getAllTracks();
      final savedPlaylists = await _repository.getPlaylists();
      final savedFolders = await _repository.getWatchedFolders();

      // Rule 1 & Rule 3: Load split `shared_settings.json` & `local_settings.json`
      // (with automatic schema_version migration). On first boot after upgrading
      // from legacy SQLite `app_settings`, migrate existing keys seamlessly once.
      SharedSettingsDoc shared;
      LocalSettingsDoc local;
      if (await _settingsStore.hasPersistedFiles()) {
        shared = await _settingsStore.loadShared();
        local = await _settingsStore.loadLocal();
      } else {
        final migrated = await _migrateLegacySqliteSettingsIfAny();
        shared = migrated.shared;
        local = migrated.local;
        await _settingsStore.saveShared(shared);
        await _settingsStore.saveLocal(local);
      }

      if (_disposed) return;
      if (_hasUserMutatedSettings) {
        // User or caller mutated settings before initial async hydration
        // completed — hydrate library & folders only without clobbering edits!
        state = state.copyWith(
          libraryTracks: savedTracks,
          playlists: savedPlaylists,
          originalQueue:
              state.originalQueue.isEmpty ? savedTracks : state.originalQueue,
          queue: state.queue.isEmpty ? savedTracks : state.queue,
          watchedFolders: savedFolders,
          isHydrated: true,
        );
        return;
      }
      _sharedSettings = shared;
      _localSettings = local;

      final savedVolume = local.volume;
      final savedRate = shared.playback.playbackRate;
      final savedRg = shared.dsp.replayGainMode;
      final savedExcl = local.exclusiveAudio;
      final savedFade = shared.playback.crossfadeSeconds;
      final savedGapless = shared.playback.gaplessPlayback;
      final savedMono = shared.dsp.monoAudio;
      final savedDevice = local.selectedAudioDeviceName;
      final savedEqOn = shared.dsp.eqEnabled;
      final savedEqPreset = shared.dsp.eqPresetId;
      final savedEqBands = shared.dsp.eqBandsDb;
      final savedTheme = shared.appearance.themeSurfaceMode;
      final savedGlow = savedTheme == EvalThemeSurfaceMode.ambientBlur;
      final savedArtStyle = shared.appearance.albumArtStyle;
      final savedFontScale = shared.lyrics.lyricsFontScale;
      final savedLyricsAlign = shared.lyrics.lyricsAlignment;
      final savedHaptics = local.hapticsEnabled;
      final savedAutoScan = local.autoScanOnStartup;
      final savedPreload = shared.playback.preloadNextTrack;
      final savedWifiSync = local.wifiOnlySync;
      final savedResume = shared.privacy.resumeAcrossDevices;
      final savedPauseHist = shared.privacy.pauseHistory;
      final savedRecent = local.recentTrackIds;

      await _engine.setVolume(savedVolume);
      await _engine.setPlaybackRate(savedRate);
      await _engine.setReplayGainMode(savedRg);
      await _engine.setExclusiveAudio(savedExcl);
      await _engine.setCrossfadeSeconds(savedFade);
      await _engine.setGaplessPlayback(savedGapless);
      await _engine.setMonoAudio(savedMono);
      await _engine.setEqualizer(enabled: savedEqOn, bandsDb: savedEqBands);
      if (savedDevice != 'auto') {
        await _engine.setAudioDevice(
          EvalAudioDevice(name: savedDevice, description: savedDevice),
        );
      }
      if (_disposed) return;

      final availableDevices = _engine.currentAudioDevices.isNotEmpty
          ? _engine.currentAudioDevices
          : const [EvalAudioDevice.auto];

      state = state.copyWith(
        libraryTracks: savedTracks,
        playlists: savedPlaylists,
        originalQueue: savedTracks,
        queue: savedTracks,
        watchedFolders: savedFolders,
        volume: savedVolume,
        playbackRate: savedRate,
        replayGainMode: savedRg,
        exclusiveAudio: savedExcl,
        crossfadeSeconds: savedFade,
        gaplessPlayback: savedGapless,
        monoAudio: savedMono,
        audioDevices: availableDevices,
        selectedAudioDeviceName: savedDevice,
        eqEnabled: savedEqOn,
        eqPresetId: savedEqPreset,
        eqBandsDb: savedEqBands,
        ambientGlowEnabled: savedGlow,
        themeSurfaceMode: savedTheme,
        albumArtStyle: savedArtStyle,
        lyricsFontScale: savedFontScale,
        lyricsAlignment: savedLyricsAlign,
        hapticsEnabled: savedHaptics,
        autoScanOnStartup: savedAutoScan,
        preloadNextTrack: savedPreload,
        wifiOnlySync: savedWifiSync,
        resumeAcrossDevices: savedResume,
        pauseHistory: savedPauseHist,
        recentTrackIds: savedRecent,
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
        if (_disposed) return;
        state = state.copyWith(isPlaying: playing);
        _syncPlatformMediaSession(force: true);
        if (!playing) {
          _persistResumePosition(force: true);
        }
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
        if (_disposed) return;
        state = state.copyWith(position: pos);
        _syncPlatformMediaSession(force: false);
        _persistResumePosition(force: false);
      }),
    );

    _subscriptions.add(
      _engine.durationStream.listen((dur) {
        if (_disposed) return;
        state = state.copyWith(duration: dur);
        _syncPlatformMediaSession(force: true);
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

        if (state.sleepTimerStopAfterTrack) {
          state = state.copyWith(clearSleepTimer: true);
          unawaited(_engine.pause());
          return;
        }

        final nextTrack = state.queue[idx];
        state = state.copyWith(
          currentIndex: idx,
          techSpecs: AudioTechSpecs(
            codec: nextTrack.extension,
            sampleRateHz: nextTrack.sampleRateHz,
            bitrateBps: nextTrack.bitrateBps?.toDouble(),
          ),
        );
        _recordHistoryIfAllowed(nextTrack.id);
        _syncPlatformMediaSession(force: true);
      }),
    );

    _subscriptions.add(
      _engine.audioDevicesStream.listen((devices) {
        if (_disposed || devices.isEmpty) return;
        state = state.copyWith(audioDevices: devices);
      }),
    );

    _subscriptions.add(
      _mediaBridge.actions.listen((action) {
        if (_disposed) return;
        unawaited(_handleNativeMediaAction(action));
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
          final cleanedError = error.replaceAll(r'\\?\', '');
          state = state.copyWith(lastError: cleanedError);
        }
      }),
    );
  }

  Future<void> _handleNativeMediaAction(NativeMediaAction action) async {
    switch (action.type) {
      case NativeMediaActionType.play:
        if (!state.isPlaying) {
          await playOrPause();
        }
      case NativeMediaActionType.pause:
        if (state.isPlaying) {
          await _engine.pause();
        }
      case NativeMediaActionType.next:
        await next();
      case NativeMediaActionType.previous:
        await previous();
      case NativeMediaActionType.stop:
        await stop();
      case NativeMediaActionType.seek:
        if (action.seekPosition != null) {
          await seek(action.seekPosition!);
        }
      case NativeMediaActionType.duck:
        final ducking = action.ducking ?? false;
        if (ducking) {
          _preDuckVolume ??= state.volume;
          await _engine.setVolume((_preDuckVolume! * 0.25).clamp(0.05, 1.0));
        } else if (_preDuckVolume != null) {
          final restore = _preDuckVolume!;
          _preDuckVolume = null;
          await _engine.setVolume(restore);
        }
    }
  }

  void _syncPlatformMediaSession({required bool force}) {
    final track = state.currentTrack;
    if (track == null) return;

    final now = DateTime.now();
    if (!force &&
        _lastMediaPositionSync != null &&
        now.difference(_lastMediaPositionSync!) < const Duration(seconds: 5)) {
      return;
    }
    _lastMediaPositionSync = now;

    unawaited(
      _mediaBridge.updateMediaState(
        title: track.title,
        artist: track.artist,
        album: track.album,
        coverPath: track.coverArtPath,
        isPlaying: state.isPlaying,
        position: state.position,
        duration: state.duration > Duration.zero
            ? state.duration
            : (track.duration ?? Duration.zero),
        playbackRate: state.playbackRate,
      ),
    );
  }

  Future<void> _handlePlaybackCompleted() async {
    if (state.sleepTimerStopAfterTrack) {
      state = state.copyWith(clearSleepTimer: true);
      await _engine.pause();
      return;
    }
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
    _syncPlatformMediaSession(force: true);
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
        final cleanPath = AudioTrack.normalizeLocalPath(rawPath);
        final type = FileSystemEntity.typeSync(cleanPath);
        if (type == FileSystemEntityType.directory) {
          final result = await _scanner.scanDirectoryInIsolate(
            cleanPath,
            coverCacheDir: coverDir,
          );
          totalElapsedMs += result.elapsedMs;
          if (result.tracks.isNotEmpty) {
            await _repository.addWatchedFolder(cleanPath);
            collectedTracks.addAll(result.tracks);
          }
        } else if (type == FileSystemEntityType.file &&
            _scanner.isSupportedAudioFile(cleanPath)) {
          looseAudioFiles.add(cleanPath);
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
      await _mediaBridge.requestAudioPermission();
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
          .map(AudioTrack.normalizeLocalPath)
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
      final granted = await _mediaBridge.requestAudioPermission();
      if (!granted) {
        if (!_disposed) {
          state = state.copyWith(
            lastError:
                'Audio storage permission is required on Android to scan folders.',
          );
        }
        return;
      }
      final uri = await FilePicker.pickDirectory(
        dialogTitle: 'Select Music Folder',
      );
      if (uri == null) return;

      final rawFolderPath = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
      final folderPath = AudioTrack.normalizeLocalPath(rawFolderPath);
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

  Future<void> removeWatchedFolder(String folderPath) async {
    await _repository.removeWatchedFolder(folderPath);
    final updated = await _repository.getWatchedFolders();
    if (!_disposed) {
      state = state.copyWith(watchedFolders: updated);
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
      filterMode: LibraryFilterMode.all,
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

  void setSortMode(LibrarySortMode mode) {
    state = state.copyWith(sortMode: mode);
  }

  Future<void> playTrackList(
    List<AudioTrack> tracks, {
    int startIndex = 0,
    bool shuffle = false,
  }) async {
    if (tracks.isEmpty) return;
    if (shuffle && !state.isShuffle) {
      state = state.copyWith(isShuffle: true);
    }
    await loadTracks(
      tracks,
      initialIndex: startIndex.clamp(0, tracks.length - 1),
      persistToLibrary: false,
    );
  }

  /// Inserts [track] immediately after the currently playing song without
  /// interrupting audio playback.
  Future<void> playNext(AudioTrack track) async {
    if (!state.hasTrack || state.queue.isEmpty) {
      await loadTracks([track], initialIndex: 0, persistToLibrary: false);
      return;
    }

    final current = state.currentTrack!;
    final nextQueue = List<AudioTrack>.from(state.queue);
    final insertPos = (state.currentIndex + 1).clamp(0, nextQueue.length);

    // Avoid duplicate right next to current track if already in queue later.
    final existingLater = nextQueue.indexWhere(
      (t) => t.id == track.id,
      insertPos,
    );
    if (existingLater >= 0) {
      nextQueue.removeAt(existingLater);
    }
    nextQueue.insert(insertPos, track);

    final nextCurrentIdx = nextQueue.indexWhere((t) => t.id == current.id);
    final safeIdx = nextCurrentIdx >= 0 ? nextCurrentIdx : state.currentIndex;

    state = state.copyWith(
      queue: List<AudioTrack>.unmodifiable(nextQueue),
      currentIndex: safeIdx,
    );
    await _engine.replaceQueueKeepingCurrent(nextQueue, currentIndex: safeIdx);
  }

  /// Appends [track] to the end of the active queue without interrupting audio.
  Future<void> addToQueue(AudioTrack track) async {
    if (!state.hasTrack || state.queue.isEmpty) {
      await loadTracks([track], initialIndex: 0, persistToLibrary: false);
      return;
    }
    final nextQueue = [...state.queue, track];
    state = state.copyWith(queue: List<AudioTrack>.unmodifiable(nextQueue));
    await _engine.replaceQueueKeepingCurrent(
      nextQueue,
      currentIndex: state.currentIndex,
    );
  }

  /// Reorders the active playback queue (used by drag-and-drop Up Next list)
  /// without interrupting the currently playing track.
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (state.queue.length <= 1) return;
    if (oldIndex < 0 || oldIndex >= state.queue.length) return;
    var target = newIndex;
    if (oldIndex < target) target -= 1;
    target = target.clamp(0, state.queue.length - 1);
    if (oldIndex == target) return;

    final currentId = state.currentTrack?.id;
    final nextQueue = List<AudioTrack>.from(state.queue);
    final moved = nextQueue.removeAt(oldIndex);
    nextQueue.insert(target, moved);

    final nextCurrentIdx = currentId == null
        ? state.currentIndex
        : nextQueue.indexWhere((t) => t.id == currentId);
    final safeIdx = nextCurrentIdx >= 0 ? nextCurrentIdx : 0;

    state = state.copyWith(
      queue: List<AudioTrack>.unmodifiable(nextQueue),
      currentIndex: safeIdx,
    );
    await _engine.replaceQueueKeepingCurrent(nextQueue, currentIndex: safeIdx);
  }

  /// Removes a single track from SQLite library & active queue cleanly.
  Future<void> removeTrackFromLibrary(String trackId) async {
    await _repository.deleteTrack(trackId);
    final updatedPlaylists = await _repository.getPlaylists();
    if (_disposed) return;

    final remainingLib = state.libraryTracks
        .where((t) => t.id != trackId)
        .toList(growable: false);
    final remainingOrig = state.originalQueue
        .where((t) => t.id != trackId)
        .toList(growable: false);
    final wasPlayingRemoved = state.currentTrack?.id == trackId;
    final currentId = state.currentTrack?.id;
    final remainingQueue =
        state.queue.where((t) => t.id != trackId).toList(growable: false);

    if (wasPlayingRemoved) {
      if (remainingQueue.isEmpty) {
        await stop();
        state = state.copyWith(
          libraryTracks: remainingLib,
          playlists: updatedPlaylists,
          originalQueue: const [],
          queue: const [],
          currentIndex: -1,
        );
      } else {
        final nextIdx = state.currentIndex.clamp(0, remainingQueue.length - 1);
        state = state.copyWith(
          libraryTracks: remainingLib,
          playlists: updatedPlaylists,
          originalQueue: remainingOrig,
          queue: remainingQueue,
          currentIndex: nextIdx,
        );
        await _engine.setQueue(remainingQueue, initialIndex: nextIdx);
      }
    } else {
      final safeIdx = currentId == null
          ? -1
          : remainingQueue.indexWhere((t) => t.id == currentId);
      state = state.copyWith(
        libraryTracks: remainingLib,
        playlists: updatedPlaylists,
        originalQueue: remainingOrig,
        queue: remainingQueue,
        currentIndex: safeIdx,
      );
      if (safeIdx >= 0 && remainingQueue.isNotEmpty) {
        await _engine.replaceQueueKeepingCurrent(
          remainingQueue,
          currentIndex: safeIdx,
        );
      }
    }
  }

  Future<PlaylistRecord> createPlaylist(String name) async {
    final created = await _repository.createPlaylist(name);
    final updated = await _repository.getPlaylists();
    if (!_disposed) {
      state = state.copyWith(playlists: updated);
    }
    return created;
  }

  Future<void> deletePlaylist(String playlistId) async {
    await _repository.deletePlaylist(playlistId);
    final updated = await _repository.getPlaylists();
    if (!_disposed) {
      state = state.copyWith(playlists: updated);
    }
  }

  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    await _repository.addTrackToPlaylist(playlistId, trackId);
    final updated = await _repository.getPlaylists();
    if (!_disposed) {
      state = state.copyWith(playlists: updated);
    }
  }

  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId,
  ) async {
    await _repository.removeTrackFromPlaylist(playlistId, trackId);
    final updated = await _repository.getPlaylists();
    if (!_disposed) {
      state = state.copyWith(playlists: updated);
    }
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
    await _mediaBridge.stopMediaService();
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
    _syncPlatformMediaSession(force: true);
    _persistResumePosition(force: true);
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
    await _persistLocal((l) => l.copyWith(volume: clamped));
  }

  Future<void> adjustVolume(double delta) => setVolume(state.volume + delta);

  /// Sets playback speed smoothly from `0.5x` to `3.0x` (with pitch correction).
  Future<void> setPlaybackRate(double rate) async {
    final clamped = ((rate.clamp(0.5, 3.0)) * 20).round() / 20.0;
    state = state.copyWith(playbackRate: clamped);
    await _engine.setPlaybackRate(clamped);
    _syncPlatformMediaSession(force: true);
    await _persistShared(
      (s, now) => s.copyWith(
        playback: s.playback.copyWith(updatedAtUtc: now, playbackRate: clamped),
      ),
    );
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

  Future<void> toggleAmbientGlow() async {
    final nextGlow = !state.ambientGlowEnabled;
    final nextMode = nextGlow
        ? EvalThemeSurfaceMode.ambientBlur
        : EvalThemeSurfaceMode.nothingDark;
    await setThemeSurfaceMode(nextMode);
  }

  /// Sets exact crossfade duration (`0` = pure Gapless, `1..12` seconds).
  Future<void> setCrossfadeSeconds(int seconds) async {
    final clamped = seconds.clamp(0, 12);
    state = state.copyWith(crossfadeSeconds: clamped);
    await _engine.setCrossfadeSeconds(clamped);
    await _persistShared(
      (s, now) => s.copyWith(
        playback:
            s.playback.copyWith(updatedAtUtc: now, crossfadeSeconds: clamped),
      ),
    );
  }

  Future<void> setReplayGainMode(EvalReplayGainMode mode) async {
    state = state.copyWith(replayGainMode: mode);
    await _engine.setReplayGainMode(mode);
    await _persistShared(
      (s, now) => s.copyWith(
        dsp: s.dsp.copyWith(updatedAtUtc: now, replayGainMode: mode),
      ),
    );
  }

  Future<void> setExclusiveAudio(bool enabled) async {
    state = state.copyWith(exclusiveAudio: enabled);
    await _engine.setExclusiveAudio(enabled);
    await _persistLocal((l) => l.copyWith(exclusiveAudio: enabled));
  }

  Future<void> setGaplessPlayback(bool enabled) async {
    state = state.copyWith(gaplessPlayback: enabled);
    await _engine.setGaplessPlayback(enabled);
    await _persistShared(
      (s, now) => s.copyWith(
        playback:
            s.playback.copyWith(updatedAtUtc: now, gaplessPlayback: enabled),
      ),
    );
  }

  Future<void> setMonoAudio(bool enabled) async {
    state = state.copyWith(monoAudio: enabled);
    await _engine.setMonoAudio(enabled);
    await _persistShared(
      (s, now) => s.copyWith(
        dsp: s.dsp.copyWith(updatedAtUtc: now, monoAudio: enabled),
      ),
    );
  }

  Future<void> selectAudioDevice(EvalAudioDevice device) async {
    state = state.copyWith(selectedAudioDeviceName: device.name);
    await _engine.setAudioDevice(device);
    await _persistLocal(
      (l) => l.copyWith(selectedAudioDeviceName: device.name),
    );
  }

  Future<void> setEqEnabled(bool enabled) async {
    state = state.copyWith(eqEnabled: enabled);
    await _engine.setEqualizer(enabled: enabled, bandsDb: state.eqBandsDb);
    await _persistShared(
      (s, now) => s.copyWith(
        dsp: s.dsp.copyWith(updatedAtUtc: now, eqEnabled: enabled),
      ),
    );
  }

  Future<void> applyEqPreset(String presetId) async {
    final preset = EqPreset.byId(presetId) ?? EqPreset.presets.first;
    final bands = EqPreset.normalizedBands(preset.bandsDb);
    state = state.copyWith(
      eqEnabled: true,
      eqPresetId: preset.id,
      eqBandsDb: bands,
    );
    await _engine.setEqualizer(enabled: true, bandsDb: bands);
    await _persistShared(
      (s, now) => s.copyWith(
        dsp: s.dsp.copyWith(
          updatedAtUtc: now,
          eqEnabled: true,
          eqPresetId: preset.id,
          eqBandsDb: bands,
        ),
      ),
    );
  }

  Future<void> setEqBand(int index, double gainDb) async {
    if (index < 0 || index >= kEqBandFrequenciesHz.length) return;
    final nextBands = List<double>.from(state.eqBandsDb);
    while (nextBands.length < kEqBandFrequenciesHz.length) {
      nextBands.add(0.0);
    }
    nextBands[index] = (gainDb.clamp(-12.0, 12.0) * 2).round() / 2.0;
    final frozen = List<double>.unmodifiable(nextBands);
    state = state.copyWith(
      eqEnabled: true,
      eqPresetId: 'custom',
      eqBandsDb: frozen,
    );
    await _engine.setEqualizer(enabled: true, bandsDb: frozen);
    await _persistShared(
      (s, now) => s.copyWith(
        dsp: s.dsp.copyWith(
          updatedAtUtc: now,
          eqEnabled: true,
          eqPresetId: 'custom',
          eqBandsDb: frozen,
        ),
      ),
    );
  }

  Future<void> resetEq() => applyEqPreset('flat');

  /// Schedules a countdown Sleep Timer (`minutes == null` cancels it).
  void setSleepTimerMinutes(int? minutes) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (minutes == null || minutes <= 0) {
      state = state.copyWith(clearSleepTimer: true);
      return;
    }
    final targetEnd = DateTime.now().add(Duration(minutes: minutes));
    state = state.copyWith(
      sleepTimerEndAt: targetEnd,
      sleepTimerStopAfterTrack: false,
    );
    _sleepTimer = Timer(Duration(minutes: minutes), () {
      if (_disposed) return;
      unawaited(_executeSleepTimerFadePause());
    });
  }

  void setSleepTimerEndOfTrack() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state = state.copyWith(
      clearSleepTimer: true,
    ).copyWith(sleepTimerStopAfterTrack: true);
  }

  Future<void> _executeSleepTimerFadePause() async {
    final originalVol = state.volume;
    if (state.isPlaying && originalVol > 0.05) {
      for (var step = 4; step >= 1; step--) {
        if (_disposed) return;
        await _engine.setVolume(originalVol * (step / 5.0));
        await Future<void>.delayed(const Duration(milliseconds: 220));
      }
    }
    if (_disposed) return;
    await _engine.pause();
    await _engine.setVolume(originalVol);
    state = state.copyWith(clearSleepTimer: true);
  }

  Future<void> setThemeSurfaceMode(EvalThemeSurfaceMode mode) async {
    final glow = mode == EvalThemeSurfaceMode.ambientBlur;
    state = state.copyWith(
      themeSurfaceMode: mode,
      ambientGlowEnabled: glow,
    );
    unawaited(_repository.setSetting(_kAmbientGlowKey, glow.toString()));
    await _persistShared(
      (s, now) => s.copyWith(
        appearance:
            s.appearance.copyWith(updatedAtUtc: now, themeSurfaceMode: mode),
      ),
    );
  }

  Future<void> setAlbumArtStyle(EvalAlbumArtStyle style) async {
    state = state.copyWith(albumArtStyle: style);
    await _persistShared(
      (s, now) => s.copyWith(
        appearance:
            s.appearance.copyWith(updatedAtUtc: now, albumArtStyle: style),
      ),
    );
  }

  Future<void> setLyricsFontScale(double scale) async {
    final clamped = (scale.clamp(0.85, 1.35) * 20).round() / 20.0;
    state = state.copyWith(lyricsFontScale: clamped);
    await _persistShared(
      (s, now) => s.copyWith(
        lyrics:
            s.lyrics.copyWith(updatedAtUtc: now, lyricsFontScale: clamped),
      ),
    );
  }

  Future<void> setLyricsAlignment(EvalLyricsAlignment alignment) async {
    state = state.copyWith(lyricsAlignment: alignment);
    await _persistShared(
      (s, now) => s.copyWith(
        lyrics:
            s.lyrics.copyWith(updatedAtUtc: now, lyricsAlignment: alignment),
      ),
    );
  }

  Future<void> cycleLyricsAlignment() {
    final next = switch (state.lyricsAlignment) {
      EvalLyricsAlignment.auto => EvalLyricsAlignment.left,
      EvalLyricsAlignment.left => EvalLyricsAlignment.center,
      EvalLyricsAlignment.center => EvalLyricsAlignment.auto,
    };
    return setLyricsAlignment(next);
  }

  Future<void> setHapticsEnabled(bool enabled) async {
    state = state.copyWith(hapticsEnabled: enabled);
    await _persistLocal((l) => l.copyWith(hapticsEnabled: enabled));
  }

  Future<void> setAutoScanOnStartup(bool enabled) async {
    state = state.copyWith(autoScanOnStartup: enabled);
    await _persistLocal((l) => l.copyWith(autoScanOnStartup: enabled));
  }

  Future<void> setPreloadNextTrack(bool enabled) async {
    state = state.copyWith(preloadNextTrack: enabled);
    await _persistShared(
      (s, now) => s.copyWith(
        playback:
            s.playback.copyWith(updatedAtUtc: now, preloadNextTrack: enabled),
      ),
    );
  }

  Future<void> setWifiOnlySync(bool enabled) async {
    state = state.copyWith(wifiOnlySync: enabled);
    await _persistLocal((l) => l.copyWith(wifiOnlySync: enabled));
  }

  Future<void> setResumeAcrossDevices(bool enabled) async {
    state = state.copyWith(resumeAcrossDevices: enabled);
    await _persistShared(
      (s, now) => s.copyWith(
        privacy:
            s.privacy.copyWith(updatedAtUtc: now, resumeAcrossDevices: enabled),
      ),
    );
  }

  void setPrivateSession(bool enabled) {
    state = state.copyWith(privateSession: enabled);
  }

  Future<void> setPauseHistory(bool enabled) async {
    state = state.copyWith(pauseHistory: enabled);
    await _persistShared(
      (s, now) => s.copyWith(
        privacy: s.privacy.copyWith(updatedAtUtc: now, pauseHistory: enabled),
      ),
    );
  }

  Future<void> clearListeningHistory() async {
    state = state.copyWith(recentTrackIds: const []);
    await _persistLocal((l) => l.copyWith(recentTrackIds: const []));
  }

  void _recordHistoryIfAllowed(String trackId) {
    if (state.privateSession || state.pauseHistory || trackId.isEmpty) return;
    final next = <String>[
      trackId,
      ...state.recentTrackIds.where((id) => id != trackId),
    ].take(60).toList(growable: false);
    state = state.copyWith(recentTrackIds: next);
    unawaited(_persistLocal((l) => l.copyWith(recentTrackIds: next)));
  }

  Future<void> _persistShared(
    SharedSettingsDoc Function(SharedSettingsDoc current, DateTime nowUtc)
        transform,
  ) async {
    _hasUserMutatedSettings = true;
    final now = DateTime.now().toUtc();
    _sharedSettings = transform(_sharedSettings, now);
    await _settingsStore.saveShared(_sharedSettings);
  }

  Future<void> _persistLocal(
    LocalSettingsDoc Function(LocalSettingsDoc current) transform,
  ) async {
    _hasUserMutatedSettings = true;
    final now = DateTime.now().toUtc();
    _localSettings = transform(_localSettings).copyWith(updatedAtUtc: now);
    await _settingsStore.saveLocal(_localSettings);
  }

  /// Hot-reloads `shared_settings.json` into active audio engine & UI state
  /// immediately after a 2-way LAN Sync merges newer branches from another device.
  Future<void> reloadSharedSettingsFromStore() async {
    final shared = await _settingsStore.loadShared();
    if (_disposed) return;
    _sharedSettings = shared;

    await _engine.setPlaybackRate(shared.playback.playbackRate);
    await _engine.setReplayGainMode(shared.dsp.replayGainMode);
    await _engine.setCrossfadeSeconds(shared.playback.crossfadeSeconds);
    await _engine.setGaplessPlayback(shared.playback.gaplessPlayback);
    await _engine.setMonoAudio(shared.dsp.monoAudio);
    await _engine.setEqualizer(
      enabled: shared.dsp.eqEnabled,
      bandsDb: shared.dsp.eqBandsDb,
    );
    if (_disposed) return;

    state = state.copyWith(
      playbackRate: shared.playback.playbackRate,
      replayGainMode: shared.dsp.replayGainMode,
      crossfadeSeconds: shared.playback.crossfadeSeconds,
      gaplessPlayback: shared.playback.gaplessPlayback,
      monoAudio: shared.dsp.monoAudio,
      eqEnabled: shared.dsp.eqEnabled,
      eqPresetId: shared.dsp.eqPresetId,
      eqBandsDb: shared.dsp.eqBandsDb,
      themeSurfaceMode: shared.appearance.themeSurfaceMode,
      ambientGlowEnabled:
          shared.appearance.themeSurfaceMode == EvalThemeSurfaceMode.ambientBlur,
      albumArtStyle: shared.appearance.albumArtStyle,
      lyricsFontScale: shared.lyrics.lyricsFontScale,
      lyricsAlignment: shared.lyrics.lyricsAlignment,
      preloadNextTrack: shared.playback.preloadNextTrack,
      resumeAcrossDevices: shared.privacy.resumeAcrossDevices,
      pauseHistory: shared.privacy.pauseHistory,
    );
  }

  Future<({SharedSettingsDoc shared, LocalSettingsDoc local})>
      _migrateLegacySqliteSettingsIfAny() async {
    final savedVolumeRaw = await _repository.getSetting(_kVolumeSettingKey);
    final savedRateRaw = await _repository.getSetting(_kPlaybackRateKey);
    final savedRgRaw = await _repository.getSetting(_kReplayGainSettingKey);
    final savedExclRaw = await _repository.getSetting(_kExclusiveAudioKey);
    final savedFadeRaw = await _repository.getSetting(_kCrossfadeSecondsKey);
    final savedGaplessRaw = await _repository.getSetting(_kGaplessKey);
    final savedMonoRaw = await _repository.getSetting(_kMonoAudioKey);
    final savedDeviceRaw = await _repository.getSetting(_kAudioDeviceKey);
    final savedEqOnRaw = await _repository.getSetting(_kEqEnabledKey);
    final savedEqPresetRaw = await _repository.getSetting(_kEqPresetKey);
    final savedEqBandsRaw = await _repository.getSetting(_kEqBandsKey);
    final savedGlowRaw = await _repository.getSetting(_kAmbientGlowKey);
    final savedThemeRaw = await _repository.getSetting(_kThemeSurfaceKey);
    final savedArtStyleRaw = await _repository.getSetting(_kAlbumArtStyleKey);
    final savedFontScaleRaw =
        await _repository.getSetting(_kLyricsFontScaleKey);
    final savedLyricsAlignRaw =
        await _repository.getSetting(_kLyricsAlignmentKey);
    final savedHapticsRaw = await _repository.getSetting(_kHapticsEnabledKey);
    final savedAutoScanRaw = await _repository.getSetting(_kAutoScanKey);
    final savedPreloadRaw = await _repository.getSetting(_kPreloadNextKey);
    final savedWifiSyncRaw = await _repository.getSetting(_kWifiOnlySyncKey);
    final savedResumeRaw = await _repository.getSetting(_kResumeDevicesKey);
    final savedPauseHistRaw = await _repository.getSetting(_kPauseHistoryKey);
    final savedRecentRaw = await _repository.getSetting(_kRecentHistoryKey);

    final hasLegacy = [
      savedVolumeRaw,
      savedRateRaw,
      savedRgRaw,
      savedExclRaw,
      savedFadeRaw,
      savedEqOnRaw,
      savedGlowRaw,
      savedThemeRaw,
    ].any((v) => v != null && v.isNotEmpty);

    if (!hasLegacy) {
      return (
        shared: SharedSettingsDoc.defaults(),
        local: LocalSettingsDoc.defaults(),
      );
    }

    final now = DateTime.now().toUtc();
    final savedTheme = EvalThemeSurfaceMode.values.firstWhere(
      (m) => m.name == savedThemeRaw,
      orElse: () => savedGlowRaw == 'false'
          ? EvalThemeSurfaceMode.nothingDark
          : EvalThemeSurfaceMode.ambientBlur,
    );
    final savedArt = EvalAlbumArtStyle.values.firstWhere(
      (m) => m.name == savedArtStyleRaw,
      orElse: () => EvalAlbumArtStyle.vinylDisc,
    );
    final savedAlign = EvalLyricsAlignment.values.firstWhere(
      (m) => m.name == savedLyricsAlignRaw,
      orElse: () => EvalLyricsAlignment.auto,
    );
    final savedRg = EvalReplayGainMode.values.firstWhere(
      (m) => m.name == savedRgRaw,
      orElse: () => EvalReplayGainMode.track,
    );

    final shared = SharedSettingsDoc(
      schemaVersion: kCurrentSettingsSchemaVersion,
      dsp: SharedDspSettings(
        updatedAtUtc: now,
        eqEnabled: savedEqOnRaw == 'true',
        eqPresetId: savedEqPresetRaw ?? 'flat',
        eqBandsDb: _parseBands(savedEqBandsRaw),
        replayGainMode: savedRg,
        monoAudio: savedMonoRaw == 'true',
      ),
      playback: SharedPlaybackSettings(
        updatedAtUtc: now,
        playbackRate:
            double.tryParse(savedRateRaw ?? '')?.clamp(0.5, 3.0) ?? 1.0,
        gaplessPlayback: savedGaplessRaw != 'false',
        crossfadeSeconds: (int.tryParse(savedFadeRaw ?? '') ?? 0).clamp(0, 12),
        preloadNextTrack: savedPreloadRaw != 'false',
      ),
      appearance: SharedAppearanceSettings(
        updatedAtUtc: now,
        themeSurfaceMode: savedTheme,
        albumArtStyle: savedArt,
      ),
      lyrics: SharedLyricsSettings(
        updatedAtUtc: now,
        lyricsFontScale:
            double.tryParse(savedFontScaleRaw ?? '')?.clamp(0.85, 1.35) ?? 1.0,
        lyricsAlignment: savedAlign,
      ),
      privacy: SharedPrivacySettings(
        updatedAtUtc: now,
        resumeAcrossDevices: savedResumeRaw != 'false',
        pauseHistory: savedPauseHistRaw == 'true',
      ),
    );

    final local = LocalSettingsDoc(
      schemaVersion: kCurrentSettingsSchemaVersion,
      updatedAtUtc: now,
      volume: double.tryParse(savedVolumeRaw ?? '')?.clamp(0.0, 1.0) ?? 0.85,
      exclusiveAudio: savedExclRaw == 'true',
      selectedAudioDeviceName:
          (savedDeviceRaw != null && savedDeviceRaw.isNotEmpty)
              ? savedDeviceRaw
              : 'auto',
      hapticsEnabled: savedHapticsRaw != 'false',
      autoScanOnStartup: savedAutoScanRaw != 'false',
      wifiOnlySync: savedWifiSyncRaw != 'false',
      recentTrackIds: _parseStringList(savedRecentRaw),
    );

    return (shared: shared, local: local);
  }

  /// Scans actual cover cache & synced audio folders on disk for Settings.
  Future<EvalCacheStats> computeCacheStats() async {
    var coverBytes = 0;
    var coverCount = 0;
    var syncedBytes = 0;

    final coverDirPath = await _repository.getCoverCacheDirectory();
    if (coverDirPath != null) {
      final dir = Directory(coverDirPath);
      if (dir.existsSync()) {
        for (final entity in dir.listSync(recursive: true)) {
          if (entity is File) {
            coverCount++;
            coverBytes += entity.lengthSync();
          }
        }
      }
    }

    final syncedDirPath = await _repository.getSyncedAudioDirectory();
    if (syncedDirPath != null) {
      final dir = Directory(syncedDirPath);
      if (dir.existsSync()) {
        for (final entity in dir.listSync(recursive: true)) {
          if (entity is File) {
            syncedBytes += entity.lengthSync();
          }
        }
      }
    }

    final cachedLyrics = await _repository.getAllCachedLyrics();
    return EvalCacheStats(
      coverCacheBytes: coverBytes,
      syncedAudioBytes: syncedBytes,
      cachedLyricsCount: cachedLyrics.length,
      coverFileCount: coverCount,
    );
  }

  /// Clears cached cover artwork files safely and refreshes track references.
  Future<int> clearCoverArtCache() async {
    var deleted = 0;
    final coverDirPath = await _repository.getCoverCacheDirectory();
    if (coverDirPath != null) {
      final dir = Directory(coverDirPath);
      if (dir.existsSync()) {
        for (final entity in dir.listSync()) {
          if (entity is File) {
            try {
              entity.deleteSync();
              deleted++;
            } catch (_) {}
          }
        }
      }
    }
    return deleted;
  }

  /// Exports full Schema v2 portable backup (`shared_settings` +
  /// `local_settings` + Favorites + Custom Playlists) to JSON.
  String exportBackupJson() {
    final payload = <String, dynamic>{
      'format': 'evalaudio_backup_v2',
      'schema_version': kCurrentSettingsSchemaVersion,
      'exportedAtUtc': DateTime.now().toUtc().toIso8601String(),
      'shared_settings': _sharedSettings.toJson(),
      'local_settings': _localSettings.toJson(),
      'favoriteTrackIds': state.favoriteTracks.map((t) => t.id).toList(),
      'playlists': state.playlists
          .map((pl) => {'name': pl.name, 'trackIds': pl.trackIds})
          .toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Restores Schema v1 (auto-migrated) or Schema v2 backup JSON cleanly
  /// without crashing on missing or newly added keys.
  Future<String> importBackupJson(String rawJson) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid EvalAudio backup JSON file.');
    }
    final format = decoded['format'] as String? ?? '';
    final isV2 = format == 'evalaudio_backup_v2' ||
        decoded['shared_settings'] is Map;
    final isV1 = format == 'evalaudio_backup_v1' && decoded['settings'] is Map;
    if (!isV2 && !isV1) {
      throw const FormatException('Invalid EvalAudio backup JSON file.');
    }

    final SharedSettingsDoc importedShared;
    final LocalSettingsDoc importedLocal;
    if (isV2) {
      importedShared = SharedSettingsDoc.fromJson(
        (decoded['shared_settings'] as Map?)?.cast<String, dynamic>() ??
            const {},
      );
      importedLocal = LocalSettingsDoc.fromJson(
        (decoded['local_settings'] as Map?)?.cast<String, dynamic>() ??
            const {},
      );
    } else {
      // Seamless v1 flat backup -> v2 split schema migration via SettingsMigrator!
      final legacyFlat =
          (decoded['settings'] as Map).cast<String, dynamic>();
      importedShared = SharedSettingsDoc.fromJson(legacyFlat);
      importedLocal = LocalSettingsDoc.fromJson(legacyFlat);
    }

    _sharedSettings = importedShared;
    _localSettings = importedLocal;
    await _settingsStore.saveShared(importedShared);
    await _settingsStore.saveLocal(importedLocal);
    await reloadSharedSettingsFromStore();

    await setVolume(importedLocal.volume);
    await setExclusiveAudio(importedLocal.exclusiveAudio);
    await setHapticsEnabled(importedLocal.hapticsEnabled);
    await setAutoScanOnStartup(importedLocal.autoScanOnStartup);
    await setWifiOnlySync(importedLocal.wifiOnlySync);

    var restoredPlaylists = 0;
    final playlistsRaw = decoded['playlists'];
    if (playlistsRaw is List) {
      final existingNames = state.playlists.map((p) => p.name).toSet();
      for (final item in playlistsRaw.whereType<Map<String, dynamic>>()) {
        final name = (item['name'] as String? ?? '').trim();
        if (name.isEmpty || existingNames.contains(name)) continue;
        final created = await createPlaylist(name);
        final ids =
            (item['trackIds'] as List?)?.whereType<String>().toList() ?? [];
        for (final tid in ids) {
          await addTrackToPlaylist(created.id, tid);
        }
        restoredPlaylists++;
      }
    }

    final favIds =
        (decoded['favoriteTrackIds'] as List?)?.whereType<String>().toSet() ??
            const <String>{};
    if (favIds.isNotEmpty) {
      final toUpdate = state.libraryTracks
          .where((t) => favIds.contains(t.id) && !t.isFavorite)
          .map((t) => t.copyWith(isFavorite: true))
          .toList(growable: false);
      if (toUpdate.isNotEmpty) {
        await _repository.upsertTracks(toUpdate);
        await reloadLibraryFromDatabase();
      }
    }

    return 'Restored Schema v$kCurrentSettingsSchemaVersion settings'
        '${restoredPlaylists > 0 ? ' + $restoredPlaylists playlists' : ''}.';
  }

  /// Restores all Audio, UI, Library & Privacy preferences to clean defaults
  /// without deleting local music tracks.
  Future<void> resetAllSettings() async {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    final now = DateTime.now().toUtc();
    _sharedSettings = SharedSettingsDoc(
      schemaVersion: kCurrentSettingsSchemaVersion,
      dsp: SharedDspSettings(updatedAtUtc: now),
      playback: SharedPlaybackSettings(updatedAtUtc: now),
      appearance: SharedAppearanceSettings(updatedAtUtc: now),
      lyrics: SharedLyricsSettings(updatedAtUtc: now),
      privacy: SharedPrivacySettings(updatedAtUtc: now),
    );
    _localSettings = LocalSettingsDoc(
      schemaVersion: kCurrentSettingsSchemaVersion,
      updatedAtUtc: now,
    );
    await _settingsStore.saveShared(_sharedSettings);
    await _settingsStore.saveLocal(_localSettings);

    await _engine.setVolume(0.85);
    await _engine.setExclusiveAudio(false);
    await _engine.setAudioDevice(EvalAudioDevice.auto);
    await reloadSharedSettingsFromStore();
    state = state.copyWith(
      volume: 0.85,
      exclusiveAudio: false,
      selectedAudioDeviceName: 'auto',
      hapticsEnabled: true,
      autoScanOnStartup: true,
      wifiOnlySync: true,
      clearSleepTimer: true,
      privateSession: false,
    );
  }

  static List<double> _parseBands(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return EqPreset.presets.first.bandsDb;
    }
    final parsed = raw
        .split(',')
        .map((s) => double.tryParse(s.trim()) ?? 0.0)
        .toList(growable: false);
    return EqPreset.normalizedBands(parsed);
  }

  static List<String> _parseStringList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toList(growable: false);
      }
    } catch (_) {}
    return const [];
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
    final previous = state.libraryTracks
        .where((t) => t.id == updatedTrack.id)
        .firstOrNull;
    final identityChanged = previous != null &&
        (previous.title.trim() != updatedTrack.title.trim() ||
            previous.artist.trim() != updatedTrack.artist.trim());

    final stamped = updatedTrack.copyWith(
      updatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
    await _repository.upsertTracks([stamped]);
    if (identityChanged) {
      // Clear stale lyrics cached under an old placeholder/split title so
      // LyricsCard & FullscreenLyricsScreen fetch fresh synced lyrics right away.
      await _repository.deleteCachedLyrics(stamped.id);
    }
    var wroteFile = false;
    if (writeToFile && !stamped.isRemoteStream) {
      wroteFile = MetadataExtractor.writeTagsToFile(stamped);
    }
    if (_disposed) return wroteFile;

    List<AudioTrack> replaceIn(List<AudioTrack> list) {
      return list
          .map((t) => t.id == stamped.id ? stamped : t)
          .toList(growable: false);
    }

    state = state.copyWith(
      libraryTracks: replaceIn(state.libraryTracks),
      originalQueue: replaceIn(state.originalQueue),
      queue: replaceIn(state.queue),
      clearError: true,
    );
    _syncPlatformMediaSession(force: true);
    return wroteFile;
  }

  /// Assigns one or many tracks into [albumName] (e.g. creating a new Album or
  /// adding songs into an existing Album) while strictly preserving every
  /// track's own title.
  Future<void> assignTracksToAlbum({
    required List<String> trackIds,
    required String albumName,
    String? artistOverride,
    String? coverArtPath,
    bool overwriteExistingCover = false,
    bool writeToFiles = false,
  }) async {
    final cleanAlbum =
        albumName.trim().isEmpty ? 'Single / Local' : albumName.trim();
    if (trackIds.isEmpty) return;

    final idSet = trackIds.toSet();
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final cleanArtist =
        (artistOverride != null && artistOverride.trim().isNotEmpty)
            ? artistOverride.trim()
            : null;

    final updatedTracks = <AudioTrack>[];
    for (final track in state.libraryTracks) {
      if (!idSet.contains(track.id)) continue;
      final shouldSetCover = coverArtPath != null &&
          coverArtPath.isNotEmpty &&
          (overwriteExistingCover || !track.hasCoverArt);
      final next = track.copyWith(
        album: cleanAlbum,
        artist: cleanArtist ?? track.artist,
        coverArtPath: shouldSetCover ? coverArtPath : track.coverArtPath,
        updatedAtMs: nowMs,
      );
      updatedTracks.add(next);
    }
    if (updatedTracks.isEmpty) return;

    await _repository.upsertTracks(updatedTracks);
    if (writeToFiles) {
      for (final t in updatedTracks) {
        if (!t.isRemoteStream) {
          MetadataExtractor.writeTagsToFile(t);
        }
      }
    }
    if (_disposed) return;

    final byId = {for (final t in updatedTracks) t.id: t};
    List<AudioTrack> replaceAll(List<AudioTrack> list) {
      return list.map((t) => byId[t.id] ?? t).toList(growable: false);
    }

    state = state.copyWith(
      libraryTracks: replaceAll(state.libraryTracks),
      originalQueue: replaceAll(state.originalQueue),
      queue: replaceAll(state.queue),
      clearError: true,
    );
    _syncPlatformMediaSession(force: true);
  }

  /// Batch-updates an entire Album's name, optional artist, and optional cover
  /// art across all tracks in [album] without altering any track's title.
  Future<void> updateAlbumDetails({
    required AlbumCollection album,
    required String newAlbumName,
    String? newArtist,
    bool applyArtistToAll = false,
    String? newCoverArtPath,
    bool clearCoverArt = false,
    bool coverChanged = false,
    bool writeToFiles = false,
  }) async {
    final cleanAlbum =
        newAlbumName.trim().isEmpty ? album.name : newAlbumName.trim();
    final idSet = album.tracks.map((t) => t.id).toSet();
    if (idSet.isEmpty) return;

    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final cleanArtist =
        (applyArtistToAll && newArtist != null && newArtist.trim().isNotEmpty)
            ? newArtist.trim()
            : null;

    final updatedTracks = <AudioTrack>[];
    for (final track in state.libraryTracks) {
      if (!idSet.contains(track.id)) continue;
      final next = track.copyWith(
        album: cleanAlbum,
        artist: cleanArtist ?? track.artist,
        coverArtPath: coverChanged
            ? (clearCoverArt ? null : newCoverArtPath)
            : track.coverArtPath,
        clearCoverArt: coverChanged && clearCoverArt,
        updatedAtMs: nowMs,
      );
      updatedTracks.add(next);
    }
    if (updatedTracks.isEmpty) return;

    await _repository.upsertTracks(updatedTracks);
    if (writeToFiles) {
      for (final t in updatedTracks) {
        if (!t.isRemoteStream) {
          MetadataExtractor.writeTagsToFile(t);
        }
      }
    }
    if (_disposed) return;

    final byId = {for (final t in updatedTracks) t.id: t};
    List<AudioTrack> replaceAll(List<AudioTrack> list) {
      return list.map((t) => byId[t.id] ?? t).toList(growable: false);
    }

    state = state.copyWith(
      libraryTracks: replaceAll(state.libraryTracks),
      originalQueue: replaceAll(state.originalQueue),
      queue: replaceAll(state.queue),
      clearError: true,
    );
    _syncPlatformMediaSession(force: true);
  }

  /// Removes a song from its current Album (moves it back to `Single / Local`)
  /// without deleting the song from the library.
  Future<void> removeTrackFromAlbum(AudioTrack track) async {
    await assignTracksToAlbum(
      trackIds: [track.id],
      albumName: 'Single / Local',
      writeToFiles: false,
    );
  }

  /// Toggles favorite status with a fresh UTC timestamp for LAN Sync LWW.
  Future<void> toggleFavorite(AudioTrack track) async {
    final toggled = track.copyWith(
      isFavorite: !track.isFavorite,
      updatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );
    await updateTrackMetadata(toggled, writeToFile: false);
  }

  /// Reloads library tracks from SQLite (used after LAN Sync completes).
  Future<void> reloadLibraryFromDatabase() async {
    try {
      final savedTracks = await _repository.getAllTracks();
      final savedPlaylists = await _repository.getPlaylists();
      if (_disposed) return;

      final byId = {for (final t in savedTracks) t.id: t};
      List<AudioTrack> refreshList(List<AudioTrack> list) {
        return list
            .map((t) => byId[t.id] ?? t)
            .toList(growable: false);
      }

      state = state.copyWith(
        libraryTracks: savedTracks,
        playlists: savedPlaylists,
        originalQueue:
            state.originalQueue.isEmpty ? savedTracks : refreshList(state.originalQueue),
        queue: state.queue.isEmpty ? savedTracks : refreshList(state.queue),
        clearError: true,
      );
      _syncPlatformMediaSession(force: true);
    } catch (_) {}
  }

  /// Resumes playback at the latest synced track & position from LAN Sync.
  Future<bool> resumeFromSyncedPosition() async {
    final trackKey = await _repository.getSetting(kResumeTrackKeySetting);
    if (trackKey == null || trackKey.isEmpty) return false;
    final posRaw = await _repository.getSetting(kResumePositionMsSetting);
    final targetMs = int.tryParse(posRaw ?? '') ?? 0;

    final all = state.libraryTracks.isNotEmpty
        ? state.libraryTracks
        : await _repository.getAllTracks();
    final idx = all.indexWhere((t) => buildTrackSyncKey(t) == trackKey);
    if (idx < 0) return false;

    await loadTracks(all, initialIndex: idx, persistToLibrary: false);
    if (targetMs > 0) {
      await seek(Duration(milliseconds: targetMs));
    }
    return true;
  }

  void _persistResumePosition({required bool force}) {
    final track = state.currentTrack;
    if (track == null ||
        track.isRemoteStream ||
        !state.resumeAcrossDevices ||
        state.privateSession) {
      return;
    }

    final now = DateTime.now().toUtc();
    if (!force &&
        _lastResumePersist != null &&
        now.difference(_lastResumePersist!) < const Duration(seconds: 10)) {
      return;
    }
    _lastResumePersist = now;

    unawaited(
      _repository.setSetting(kResumeTrackKeySetting, buildTrackSyncKey(track)),
    );
    unawaited(
      _repository.setSetting(
        kResumePositionMsSetting,
        state.position.inMilliseconds.toString(),
      ),
    );
    unawaited(
      _repository.setSetting(
        kResumeUpdatedAtMsSetting,
        now.millisecondsSinceEpoch.toString(),
      ),
    );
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
