import 'package:eval_audio/core/audio/track_model.dart';

/// Repeat modes supported by EvalAudio's core playback engine.
enum EvalLoopMode {
  off,
  all,
  one,
}

/// Platform-agnostic interface separating Audio Engine logic from UI & state.
abstract class AudioEngineService {
  Stream<bool> get playingStream;
  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<double> get volumeStream;
  Stream<int> get currentIndexStream;
  Stream<AudioTechSpecs> get techSpecsStream;
  Stream<String> get errorStream;

  Future<void> setQueue(List<AudioTrack> tracks, {int initialIndex = 0});
  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> next();
  Future<void> previous();
  Future<void> jumpToIndex(int index);
  Future<void> setVolume(double volume);
  Future<void> setLoopMode(EvalLoopMode mode);
  Future<void> setShuffle(bool enabled);
  Future<void> dispose();
}
