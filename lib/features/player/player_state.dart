import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';

/// Immutable UI-facing state of EvalAudio's player domain.
class EvalPlayerState {
  const EvalPlayerState({
    this.queue = const [],
    this.currentIndex = -1,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.volume = 0.85,
    this.loopMode = EvalLoopMode.off,
    this.isShuffle = false,
    this.techSpecs = const AudioTechSpecs(),
    this.isScanning = false,
    this.lastError,
  });

  final List<AudioTrack> queue;
  final int currentIndex;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final double volume;
  final EvalLoopMode loopMode;
  final bool isShuffle;
  final AudioTechSpecs techSpecs;
  final bool isScanning;
  final String? lastError;

  AudioTrack? get currentTrack {
    if (currentIndex >= 0 && currentIndex < queue.length) {
      return queue[currentIndex];
    }
    return null;
  }

  bool get hasTrack => currentTrack != null;

  double get progress {
    final totalMs = duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  EvalPlayerState copyWith({
    List<AudioTrack>? queue,
    int? currentIndex,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    double? volume,
    EvalLoopMode? loopMode,
    bool? isShuffle,
    AudioTechSpecs? techSpecs,
    bool? isScanning,
    String? lastError,
    bool clearError = false,
  }) {
    return EvalPlayerState(
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      volume: volume ?? this.volume,
      loopMode: loopMode ?? this.loopMode,
      isShuffle: isShuffle ?? this.isShuffle,
      techSpecs: techSpecs ?? this.techSpecs,
      isScanning: isScanning ?? this.isScanning,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}
