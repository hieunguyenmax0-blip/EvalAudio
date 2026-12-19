import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';

enum LibraryFilterMode {
  all,
  lossless,
  standard,
}

/// Immutable UI-facing state of EvalAudio's player and local library domain.
class EvalPlayerState {
  const EvalPlayerState({
    this.libraryTracks = const [],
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
    this.techSpecs = const AudioTechSpecs(),
    this.searchQuery = '',
    this.filterMode = LibraryFilterMode.all,
    this.watchedFolders = const [],
    this.lastScanElapsedMs,
    this.isScanning = false,
    this.isHydrated = false,
    this.lastError,
  });

  final List<AudioTrack> libraryTracks;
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
  final AudioTechSpecs techSpecs;
  final String searchQuery;
  final LibraryFilterMode filterMode;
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
    return libraryTracks.where((track) {
      final matchesFilter = switch (filterMode) {
        LibraryFilterMode.all => true,
        LibraryFilterMode.lossless => track.isLossless,
        LibraryFilterMode.standard => !track.isLossless,
      };
      return matchesFilter && track.matchesQuery(searchQuery);
    }).toList(growable: false);
  }

  int get losslessCount => libraryTracks.where((t) => t.isLossless).length;

  double get progress {
    final totalMs = duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  EvalPlayerState copyWith({
    List<AudioTrack>? libraryTracks,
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
    AudioTechSpecs? techSpecs,
    String? searchQuery,
    LibraryFilterMode? filterMode,
    List<String>? watchedFolders,
    int? lastScanElapsedMs,
    bool? isScanning,
    bool? isHydrated,
    String? lastError,
    bool clearError = false,
  }) {
    return EvalPlayerState(
      libraryTracks: libraryTracks ?? this.libraryTracks,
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
      techSpecs: techSpecs ?? this.techSpecs,
      searchQuery: searchQuery ?? this.searchQuery,
      filterMode: filterMode ?? this.filterMode,
      watchedFolders: watchedFolders ?? this.watchedFolders,
      lastScanElapsedMs: lastScanElapsedMs ?? this.lastScanElapsedMs,
      isScanning: isScanning ?? this.isScanning,
      isHydrated: isHydrated ?? this.isHydrated,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}
