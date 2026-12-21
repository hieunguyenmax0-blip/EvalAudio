import 'package:eval_audio/core/audio/track_model.dart';

/// Standard 10-band ISO graphic equalizer center frequencies (Hz).
const List<int> kEqBandFrequenciesHz = [
  31,
  62,
  125,
  250,
  500,
  1000,
  2000,
  4000,
  8000,
  16000,
];

/// Compact labels matching [kEqBandFrequenciesHz].
const List<String> kEqBandLabels = [
  '31',
  '62',
  '125',
  '250',
  '500',
  '1K',
  '2K',
  '4K',
  '8K',
  '16K',
];

/// Hardware audio output endpoint reported by the native audio backend.
class EvalAudioDevice {
  const EvalAudioDevice({
    required this.name,
    required this.description,
  });

  static const EvalAudioDevice auto = EvalAudioDevice(
    name: 'auto',
    description: 'System Default Output',
  );

  final String name;
  final String description;

  String get displayLabel {
    if (name == 'auto') return 'System Default';
    final trimmed = description.trim();
    return trimmed.isNotEmpty ? trimmed : name;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EvalAudioDevice && other.name == name);

  @override
  int get hashCode => name.hashCode;
}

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
  Stream<List<EvalAudioDevice>> get audioDevicesStream;
  List<EvalAudioDevice> get currentAudioDevices;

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

  /// Selects a specific output endpoint (DAC / Headphones / System Default).
  Future<void> setAudioDevice(EvalAudioDevice device);

  /// Configures ReplayGain loudness normalization (`off`, `track`, `album`).
  Future<void> setReplayGainMode(EvalReplayGainMode mode);

  /// Enables/disables WASAPI Exclusive bit-perfect output on Windows.
  Future<void> setExclusiveAudio(bool enabled);

  /// Enables/disables native libmpv gapless track transitions.
  Future<void> setGaplessPlayback(bool enabled);

  /// Downmixes output to single-channel mono audio when enabled.
  Future<void> setMonoAudio(bool enabled);

  /// Applies a 10-band ISO graphic equalizer (`-12.0..+12.0 dB` per band).
  Future<void> setEqualizer({
    required bool enabled,
    required List<double> bandsDb,
  });

  /// Sets smooth cosine transition duration in seconds (`0` = pure Gapless).
  Future<void> setCrossfadeSeconds(int seconds);

  Future<void> dispose();
}
