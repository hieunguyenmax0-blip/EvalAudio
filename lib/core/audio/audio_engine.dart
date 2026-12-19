import 'package:eval_audio/core/audio/track_model.dart';

/// Repeat modes supported by EvalAudio's core playback engine.
enum EvalLoopMode {
  off,
  all,
  one,
}

/// Loudness normalization modes mapped to libmpv ReplayGain.
enum EvalReplayGainMode {
  off,
  track,
  album,
}

/// Platform-agnostic interface separating Audio Engine logic from UI & state.
abstract class AudioEngineService {
  Stream<bool> get playingStream;
  Stream<bool> get completedStream;
  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<double> get volumeStream;
  Stream<int> get currentIndexStream;
  Stream<AudioTechSpecs> get techSpecsStream;
  Stream<String> get errorStream;

  Future<void> setQueue(List<AudioTrack> tracks, {int initialIndex = 0});

  /// Replaces the surrounding queue while keeping the currently playing track
  /// uninterrupted (used for glitch-free Shuffle ON/OFF transitions).
  Future<void> replaceQueueKeepingCurrent(
    List<AudioTrack> tracks, {
    required int currentIndex,
  });

  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> next();
  Future<void> previous();
  Future<void> jumpToIndex(int index);
  Future<void> setVolume(double volume);
  Future<void> setPlaybackRate(double rate);
  Future<void> setLoopMode(EvalLoopMode mode);

  /// Configures ReplayGain loudness normalization (`off`, `track`, `album`).
  Future<void> setReplayGainMode(EvalReplayGainMode mode);

  /// Enables/disables WASAPI Exclusive bit-perfect output on Windows.
  Future<void> setExclusiveAudio(bool enabled);

  /// Sets smooth cosine transition duration in seconds (`0` = pure Gapless).
  Future<void> setCrossfadeSeconds(int seconds);

  Future<void> dispose();
}
