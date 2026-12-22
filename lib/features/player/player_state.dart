import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/features/settings/settings_models.dart';

enum LibraryFilterMode {
  all,
  lossless,
  favorites,
  standard,
}

enum LibrarySortMode {
  albumTrack,
  titleAsc,
  artistAsc,
  recentlyAdded,
  losslessFirst,
  durationDesc,
}

extension LibrarySortModeLabel on LibrarySortMode {
  String get shortLabel => switch (this) {
        LibrarySortMode.albumTrack => 'ALBUM / TRACK',
        LibrarySortMode.titleAsc => 'TITLE A–Z',
        LibrarySortMode.artistAsc => 'ARTIST A–Z',
        LibrarySortMode.recentlyAdded => 'RECENT',
        LibrarySortMode.losslessFirst => 'LOSSLESS FIRST',
        LibrarySortMode.durationDesc => 'LONGEST',
      };
}

/// Auto-grouped Album view model derived from the local SQLite track library.
class AlbumCollection {
  const AlbumCollection({
    required this.key,
    required this.name,
    required this.artist,
    required this.tracks,
    this.coverArtPath,
  });

  final String key;
  final String name;
  final String artist;
  final List<AudioTrack> tracks;
  final String? coverArtPath;

  bool get hasLossless => tracks.any((t) => t.isLossless);

  Duration get totalDuration => tracks.fold(
        Duration.zero,
        (sum, t) => sum + (t.duration ?? Duration.zero),
      );
}

/// Auto-grouped Artist view model derived from the local SQLite track library.
class ArtistCollection {
  const ArtistCollection({
    required this.key,
    required this.name,
    required this.tracks,
    required this.albums,
    this.coverArtPath,
  });

  final String key;
  final String name;
  final List<AudioTrack> tracks;
  final List<AlbumCollection> albums;
  final String? coverArtPath;

  bool get hasLossless => tracks.any((t) => t.isLossless);
}

/// Immutable UI-facing state of EvalAudio's player and local library domain.
class EvalPlayerState {
  const EvalPlayerState({
    this.libraryTracks = const [],
    this.playlists = const [],
    this.originalQueue = const [],
    this.queue = const [],
    this.currentIndex = -1,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 0.85,
    this.playbackRate = 1.0,
    this.loopMode = EvalLoopMode.off,
    this.isShuffle = false,
    this.replayGainMode = EvalReplayGainMode.track,
    this.exclusiveAudio = false,
    this.crossfadeSeconds = 0,
    this.gaplessPlayback = true,
    this.monoAudio = false,
    this.audioDevices = const [EvalAudioDevice.auto],
    this.selectedAudioDeviceName = 'auto',
    this.eqEnabled = false,
    this.eqPresetId = 'flat',
    this.eqBandsDb = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.sleepTimerEndAt,
    this.sleepTimerStopAfterTrack = false,
    this.ambientGlowEnabled = true,
    this.themeSurfaceMode = EvalThemeSurfaceMode.ambientBlur,
    this.albumArtStyle = EvalAlbumArtStyle.vinylDisc,
    this.lyricsFontScale = 1.0,
    this.lyricsAlignment = EvalLyricsAlignment.auto,
    this.hapticsEnabled = true,
    this.autoScanOnStartup = true,
    this.preloadNextTrack = true,
    this.wifiOnlySync = true,
    this.resumeAcrossDevices = true,
    this.privateSession = false,
    this.pauseHistory = false,
    this.recentTrackIds = const [],
    this.techSpecs = const AudioTechSpecs(),
    this.searchQuery = '',
    this.filterMode = LibraryFilterMode.all,
    this.sortMode = LibrarySortMode.albumTrack,
    this.watchedFolders = const [],
    this.lastScanElapsedMs,
    this.isScanning = false,
    this.isHydrated = false,
    this.lastError,
  });

  final List<AudioTrack> libraryTracks;
  final List<PlaylistRecord> playlists;
  final List<AudioTrack> originalQueue;
  final List<AudioTrack> queue;
  final int currentIndex;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final double volume;
  final double playbackRate;
  final EvalLoopMode loopMode;
  final bool isShuffle;
  final EvalReplayGainMode replayGainMode;
  final bool exclusiveAudio;
  final int crossfadeSeconds;
  final bool gaplessPlayback;
  final bool monoAudio;
  final List<EvalAudioDevice> audioDevices;
  final String selectedAudioDeviceName;
  final bool eqEnabled;
  final String eqPresetId;
  final List<double> eqBandsDb;
  final DateTime? sleepTimerEndAt;
  final bool sleepTimerStopAfterTrack;
  final bool ambientGlowEnabled;
  final EvalThemeSurfaceMode themeSurfaceMode;
  final EvalAlbumArtStyle albumArtStyle;
  final double lyricsFontScale;
  final EvalLyricsAlignment lyricsAlignment;
  final bool hapticsEnabled;
  final bool autoScanOnStartup;
  final bool preloadNextTrack;
  final bool wifiOnlySync;
  final bool resumeAcrossDevices;
  final bool privateSession;
  final bool pauseHistory;
  final List<String> recentTrackIds;
  final AudioTechSpecs techSpecs;

  bool get isSleepTimerActive =>
      sleepTimerStopAfterTrack ||
      (sleepTimerEndAt != null && sleepTimerEndAt!.isAfter(DateTime.now()));

  EvalAudioDevice get selectedAudioDevice {
    for (final d in audioDevices) {
      if (d.name == selectedAudioDeviceName) return d;
    }
    return EvalAudioDevice.auto;
  }
  final String searchQuery;
  final LibraryFilterMode filterMode;
  final LibrarySortMode sortMode;
  final List<String> watchedFolders;
  final int? lastScanElapsedMs;
  final bool isScanning;
  final bool isHydrated;
  final String? lastError;

  AudioTrack? get currentTrack {
    if (currentIndex >= 0 && currentIndex < queue.length) {
      return queue[currentIndex];
    }
    return null;
  }

  bool get hasTrack => currentTrack != null;

  List<AudioTrack> get filteredLibraryTracks {
    final filtered = libraryTracks.where((track) {
      final matchesFilter = switch (filterMode) {
        LibraryFilterMode.all => true,
        LibraryFilterMode.lossless => track.isLossless,
        LibraryFilterMode.favorites => track.isFavorite,
        LibraryFilterMode.standard => !track.isLossless,
      };
      return matchesFilter && track.matchesQuery(searchQuery);
    }).toList();

    filtered.sort((a, b) => switch (sortMode) {
          LibrarySortMode.albumTrack => _compareAlbumTrack(a, b),
          LibrarySortMode.titleAsc =>
            a.title.toLowerCase().compareTo(b.title.toLowerCase()),
          LibrarySortMode.artistAsc => _compareArtistTitle(a, b),
          LibrarySortMode.recentlyAdded => b.updatedAtMs.compareTo(a.updatedAtMs),
          LibrarySortMode.losslessFirst => _compareLosslessFirst(a, b),
          LibrarySortMode.durationDesc => (b.duration?.inMilliseconds ?? 0)
              .compareTo(a.duration?.inMilliseconds ?? 0),
        });

    return List<AudioTrack>.unmodifiable(filtered);
  }

  List<AlbumCollection> get albums {
    final grouped = <String, List<AudioTrack>>{};
    for (final t in libraryTracks) {
      final albumKey = t.album.trim().isEmpty
          ? 'single / local'
          : t.album.trim().toLowerCase();
      grouped.putIfAbsent(albumKey, () => <AudioTrack>[]).add(t);
    }

    final collections = grouped.entries.map((entry) {
      final list = entry.value.toList()..sort(_compareAlbumTrack);
      final cover = list
          .map((t) => t.coverArtPath)
          .whereType<String>()
          .where((p) => p.isNotEmpty)
          .firstOrNull;
      final artists = list.map((t) => t.artist.trim()).toSet();
      final displayArtist =
          artists.length == 1 ? artists.first : 'Various Artists';

      return AlbumCollection(
        key: entry.key,
        name: list.first.album,
        artist: displayArtist,
        tracks: List<AudioTrack>.unmodifiable(list),
        coverArtPath: cover,
      );
    }).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return List<AlbumCollection>.unmodifiable(collections);
  }

  List<ArtistCollection> get artists {
    final grouped = <String, List<AudioTrack>>{};
    for (final t in libraryTracks) {
      final artistKey = t.artist.trim().isEmpty
          ? 'unknown artist'
          : t.artist.trim().toLowerCase();
      grouped.putIfAbsent(artistKey, () => <AudioTrack>[]).add(t);
    }

    final collections = grouped.entries.map((entry) {
      final list = entry.value.toList()..sort(_compareAlbumTrack);
      final cover = list
          .map((t) => t.coverArtPath)
          .whereType<String>()
          .where((p) => p.isNotEmpty)
          .firstOrNull;

      final albumGroups = <String, List<AudioTrack>>{};
      for (final t in list) {
        final aKey = t.album.trim().toLowerCase();
        albumGroups.putIfAbsent(aKey, () => <AudioTrack>[]).add(t);
      }
      final artistAlbums = albumGroups.entries.map((aEntry) {
        final aTracks = aEntry.value.toList()..sort(_compareAlbumTrack);
        final aCover = aTracks
            .map((t) => t.coverArtPath)
            .whereType<String>()
            .where((p) => p.isNotEmpty)
            .firstOrNull;
        return AlbumCollection(
          key: '${entry.key}__${aEntry.key}',
          name: aTracks.first.album,
          artist: list.first.artist,
          tracks: List<AudioTrack>.unmodifiable(aTracks),
          coverArtPath: aCover,
        );
      }).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

      return ArtistCollection(
        key: entry.key,
        name: list.first.artist,
        tracks: List<AudioTrack>.unmodifiable(list),
        albums: List<AlbumCollection>.unmodifiable(artistAlbums),
        coverArtPath: cover,
      );
    }).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return List<ArtistCollection>.unmodifiable(collections);
  }

  List<AudioTrack> get favoriteTracks =>
      libraryTracks.where((t) => t.isFavorite).toList(growable: false);

  int get losslessCount => libraryTracks.where((t) => t.isLossless).length;
  int get favoritesCount => libraryTracks.where((t) => t.isFavorite).length;

  List<AudioTrack> resolvePlaylistTracks(PlaylistRecord playlist) {
    final byId = {for (final t in libraryTracks) t.id: t};
    return playlist.trackIds
        .map((id) => byId[id])
        .whereType<AudioTrack>()
        .toList(growable: false);
  }

  double get progress {
    final totalMs = duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  static int _compareAlbumTrack(AudioTrack a, AudioTrack b) {
    final albumCmp = a.album.toLowerCase().compareTo(b.album.toLowerCase());
    if (albumCmp != 0) return albumCmp;
    final numA = a.trackNumber ?? 999999;
    final numB = b.trackNumber ?? 999999;
    if (numA != numB) return numA.compareTo(numB);
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  static int _compareArtistTitle(AudioTrack a, AudioTrack b) {
    final artCmp = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
    if (artCmp != 0) return artCmp;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  static int _compareLosslessFirst(AudioTrack a, AudioTrack b) {
    if (a.isLossless != b.isLossless) return a.isLossless ? -1 : 1;
    final srCmp = (b.sampleRateHz ?? 0).compareTo(a.sampleRateHz ?? 0);
    if (srCmp != 0) return srCmp;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  EvalPlayerState copyWith({
    List<AudioTrack>? libraryTracks,
    List<PlaylistRecord>? playlists,
    List<AudioTrack>? originalQueue,
    List<AudioTrack>? queue,
    int? currentIndex,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    double? volume,
    double? playbackRate,
    EvalLoopMode? loopMode,
    bool? isShuffle,
    EvalReplayGainMode? replayGainMode,
    bool? exclusiveAudio,
    int? crossfadeSeconds,
    bool? gaplessPlayback,
    bool? monoAudio,
    List<EvalAudioDevice>? audioDevices,
    String? selectedAudioDeviceName,
    bool? eqEnabled,
    String? eqPresetId,
    List<double>? eqBandsDb,
    DateTime? sleepTimerEndAt,
    bool? sleepTimerStopAfterTrack,
    bool clearSleepTimer = false,
    bool? ambientGlowEnabled,
    EvalThemeSurfaceMode? themeSurfaceMode,
    EvalAlbumArtStyle? albumArtStyle,
    double? lyricsFontScale,
    EvalLyricsAlignment? lyricsAlignment,
    bool? hapticsEnabled,
    bool? autoScanOnStartup,
    bool? preloadNextTrack,
    bool? wifiOnlySync,
    bool? resumeAcrossDevices,
    bool? privateSession,
    bool? pauseHistory,
    List<String>? recentTrackIds,
    AudioTechSpecs? techSpecs,
    String? searchQuery,
    LibraryFilterMode? filterMode,
    LibrarySortMode? sortMode,
    List<String>? watchedFolders,
    int? lastScanElapsedMs,
    bool? isScanning,
    bool? isHydrated,
    String? lastError,
    bool clearError = false,
  }) {
    return EvalPlayerState(
      libraryTracks: libraryTracks ?? this.libraryTracks,
      playlists: playlists ?? this.playlists,
      originalQueue: originalQueue ?? this.originalQueue,
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      volume: volume ?? this.volume,
      playbackRate: playbackRate ?? this.playbackRate,
      loopMode: loopMode ?? this.loopMode,
      isShuffle: isShuffle ?? this.isShuffle,
      replayGainMode: replayGainMode ?? this.replayGainMode,
      exclusiveAudio: exclusiveAudio ?? this.exclusiveAudio,
      crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
      gaplessPlayback: gaplessPlayback ?? this.gaplessPlayback,
      monoAudio: monoAudio ?? this.monoAudio,
      audioDevices: audioDevices ?? this.audioDevices,
      selectedAudioDeviceName:
          selectedAudioDeviceName ?? this.selectedAudioDeviceName,
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqPresetId: eqPresetId ?? this.eqPresetId,
      eqBandsDb: eqBandsDb ?? this.eqBandsDb,
      sleepTimerEndAt:
          clearSleepTimer ? null : (sleepTimerEndAt ?? this.sleepTimerEndAt),
      sleepTimerStopAfterTrack: clearSleepTimer
          ? false
          : (sleepTimerStopAfterTrack ?? this.sleepTimerStopAfterTrack),
      ambientGlowEnabled: ambientGlowEnabled ?? this.ambientGlowEnabled,
      themeSurfaceMode: themeSurfaceMode ?? this.themeSurfaceMode,
      albumArtStyle: albumArtStyle ?? this.albumArtStyle,
      lyricsFontScale: lyricsFontScale ?? this.lyricsFontScale,
      lyricsAlignment: lyricsAlignment ?? this.lyricsAlignment,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      autoScanOnStartup: autoScanOnStartup ?? this.autoScanOnStartup,
      preloadNextTrack: preloadNextTrack ?? this.preloadNextTrack,
      wifiOnlySync: wifiOnlySync ?? this.wifiOnlySync,
      resumeAcrossDevices: resumeAcrossDevices ?? this.resumeAcrossDevices,
      privateSession: privateSession ?? this.privateSession,
      pauseHistory: pauseHistory ?? this.pauseHistory,
      recentTrackIds: recentTrackIds ?? this.recentTrackIds,
      techSpecs: techSpecs ?? this.techSpecs,
      searchQuery: searchQuery ?? this.searchQuery,
      filterMode: filterMode ?? this.filterMode,
      sortMode: sortMode ?? this.sortMode,
      watchedFolders: watchedFolders ?? this.watchedFolders,
      lastScanElapsedMs: lastScanElapsedMs ?? this.lastScanElapsedMs,
      isScanning: isScanning ?? this.isScanning,
      isHydrated: isHydrated ?? this.isHydrated,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}
