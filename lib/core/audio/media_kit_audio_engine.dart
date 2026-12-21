import 'dart:async';
import 'dart:math' as math;

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;

/// [AudioEngineService] backed by `media_kit` (`libmpv`) for Lossless / Hi-Res
/// audio playback with Gapless Playback, ReplayGain, WASAPI Exclusive, and
/// Cosine Smooth Fade transitions.
class MediaKitAudioEngine implements AudioEngineService {
  MediaKitAudioEngine({Player? player})
      : _player = player ?? Player(configuration: const PlayerConfiguration()) {
    _bindStreams();
    unawaited(_configureAudiophileDefaults());
  }

  final Player _player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final StreamController<AudioTechSpecs> _specsController =
      StreamController<AudioTechSpecs>.broadcast();
  final StreamController<int> _indexController =
      StreamController<int>.broadcast();
  final StreamController<double> _volumeController =
      StreamController<double>.broadcast();
  final StreamController<List<EvalAudioDevice>> _devicesController =
      StreamController<List<EvalAudioDevice>>.broadcast();

  List<AudioTrack> _currentQueue = const [];
  List<EvalAudioDevice> _cachedDevices = const [EvalAudioDevice.auto];
  AudioTechSpecs _latestSpecs = const AudioTechSpecs();
  bool _isMutatingQueue = false;

  double _targetVolume = 0.85;
  double _playbackRate = 1.0;
  double _lastAppliedGain = 1.0;
  int _crossfadeSeconds = 0;
  int _lastTrackIndex = -1;
  bool _isUnloadedByStop = false;
  bool _applyFadeInOnCurrentTrack = false;
  Duration _currentDuration = Duration.zero;

  Future<void> _configureAudiophileDefaults() async {
    await _setMpvProperty('gapless-audio', 'yes');
    await _setMpvProperty('replaygain-clip', 'no');
    await _setMpvProperty('audio-pitch-correction', 'yes');
  }

  Future<void> _setMpvProperty(String key, String value) async {
    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty(key, value);
      } catch (_) {
        // Ignore unsupported platform-specific mpv options gracefully.
      }
    }
  }

  void _bindStreams() {
    _subscriptions.add(
      _player.stream.audioParams.listen((params) {
        final currentCodec = _activeTrackExtension;
        _latestSpecs = _latestSpecs.copyWith(
          codec: currentCodec,
          sampleFormat: params.format,
          sampleRateHz: params.sampleRate,
          channels: params.hrChannels ?? params.channels,
        );
        _specsController.add(_latestSpecs);
      }),
    );

    _subscriptions.add(
      _player.stream.audioBitrate.listen((bitrate) {
        _latestSpecs = _latestSpecs.copyWith(
          codec: _activeTrackExtension,
          bitrateBps: bitrate,
        );
        _specsController.add(_latestSpecs);
      }),
    );

    _subscriptions.add(
      _player.stream.duration.listen((duration) {
        _currentDuration = duration;
      }),
    );

    _subscriptions.add(
      _player.stream.position.listen(_handleFadeEnvelope),
    );

    _subscriptions.add(
      _player.stream.audioDevices.listen((devices) {
        _cachedDevices = _mapDevices(devices);
        _devicesController.add(_cachedDevices);
      }),
    );

    _subscriptions.add(
      _player.stream.playlist.listen((playlist) {
        if (_isMutatingQueue) return;

        final index = playlist.index;
        if (index >= 0 && index < _currentQueue.length) {
          if (_lastTrackIndex != -1 && index != _lastTrackIndex) {
            _applyFadeInOnCurrentTrack = _crossfadeSeconds > 0;
          }
          _lastTrackIndex = index;
          _indexController.add(index);

          final ext = _currentQueue[index].extension;
          if (ext != _latestSpecs.codec) {
            _latestSpecs = _latestSpecs.copyWith(codec: ext);
            _specsController.add(_latestSpecs);
          }
        }
      }),
    );
  }

  /// Applies a smooth cosine fade-out at the end of a track and cosine fade-in
  /// at the start of the next track when crossfade is enabled (`> 0s`).
  void _handleFadeEnvelope(Duration position) {
    if (_crossfadeSeconds <= 0) {
      if (_lastAppliedGain != 1.0) {
        _lastAppliedGain = 1.0;
        unawaited(_player.setVolume(_targetVolume * 100.0));
      }
      return;
    }

    final halfFadeMs = (_crossfadeSeconds * 500).clamp(500, 4000);
    final totalMs = _currentDuration.inMilliseconds;
    final posMs = position.inMilliseconds;

    var gain = 1.0;

    if (_applyFadeInOnCurrentTrack && posMs < halfFadeMs) {
      final t = (posMs / halfFadeMs).clamp(0.0, 1.0);
      gain = 0.5 * (1.0 - math.cos(math.pi * t));
    } else if (_applyFadeInOnCurrentTrack && posMs >= halfFadeMs) {
      _applyFadeInOnCurrentTrack = false;
    }

    if (totalMs > halfFadeMs * 2 && posMs > totalMs - halfFadeMs) {
      final remainingMs = (totalMs - posMs).clamp(0, halfFadeMs);
      final t = (remainingMs / halfFadeMs).clamp(0.0, 1.0);
      final fadeOutGain = 0.5 * (1.0 - math.cos(math.pi * t));
      gain = math.min(gain, fadeOutGain);
    }

    if ((gain - _lastAppliedGain).abs() >= 0.02 ||
        (gain == 1.0 && _lastAppliedGain != 1.0)) {
      _lastAppliedGain = gain;
      unawaited(_player.setVolume((_targetVolume * gain).clamp(0.0, 1.0) * 100.0));
    }
  }

  String? get _activeTrackExtension {
    final index = _player.state.playlist.index;
    if (index >= 0 && index < _currentQueue.length) {
      return _currentQueue[index].extension;
    }
    return _latestSpecs.codec;
  }

  @override
  Stream<bool> get playingStream => _player.stream.playing;

  @override
  Stream<bool> get completedStream => _player.stream.completed;

  @override
  Stream<Duration> get positionStream => _player.stream.position;

  @override
  Stream<Duration> get durationStream => _player.stream.duration;

  @override
  Stream<double> get volumeStream => _volumeController.stream;

  @override
  Stream<int> get currentIndexStream => _indexController.stream;

  @override
  Stream<AudioTechSpecs> get techSpecsStream => _specsController.stream;

  @override
  Stream<String> get errorStream => _player.stream.error;

  @override
  Stream<List<EvalAudioDevice>> get audioDevicesStream =>
      _devicesController.stream;

  @override
  List<EvalAudioDevice> get currentAudioDevices => _cachedDevices;

  List<EvalAudioDevice> _mapDevices(List<AudioDevice> raw) {
    final mapped = <EvalAudioDevice>[EvalAudioDevice.auto];
    final seen = <String>{'auto'};
    for (final d in raw) {
      if (d.name.isEmpty || !seen.add(d.name)) continue;
      mapped.add(EvalAudioDevice(name: d.name, description: d.description));
    }
    return List.unmodifiable(mapped);
  }

  /// Pure deterministic libmpv `af` filter graph generator for the 10-band ISO
  /// equalizer (`lavfi=[equalizer=...]`), returning empty string when flat/off.
  static String buildEqualizerAfGraph({
    required bool enabled,
    required List<double> bandsDb,
  }) {
    if (!enabled || bandsDb.isEmpty) return '';
    final stages = <String>[];
    final count = math.min(kEqBandFrequenciesHz.length, bandsDb.length);
    for (var i = 0; i < count; i++) {
      final gain = bandsDb[i].clamp(-12.0, 12.0);
      if (gain.abs() < 0.05) continue;
      final freq = kEqBandFrequenciesHz[i];
      stages.add(
        'equalizer=f=$freq:t=q:w=1.41:g=${gain.toStringAsFixed(1)}',
      );
    }
    if (stages.isEmpty) return '';
    return 'lavfi=[${stages.join(',')}]';
  }

  Media _toMedia(AudioTrack track) {
    final cleanPath = track.isRemoteStream
        ? track.path
        : AudioTrack.normalizeLocalPath(track.path);
    return Media(cleanPath);
  }

  @override
  Future<void> setQueue(List<AudioTrack> tracks, {int initialIndex = 0}) async {
    _currentQueue = List.unmodifiable(tracks);
    if (tracks.isEmpty) {
      await stop();
      return;
    }

    final safeIndex = initialIndex.clamp(0, tracks.length - 1);
    final mediaItems = tracks.map(_toMedia).toList(growable: false);
    _lastTrackIndex = safeIndex;
    _isUnloadedByStop = false;
    _applyFadeInOnCurrentTrack = false;
    _lastAppliedGain = 1.0;

    _latestSpecs = AudioTechSpecs(
      codec: tracks[safeIndex].extension,
      sampleRateHz: tracks[safeIndex].sampleRateHz,
      bitrateBps: tracks[safeIndex].bitrateBps?.toDouble(),
    );
    _specsController.add(_latestSpecs);

    await _player.setVolume(_targetVolume * 100.0);
    await _player.setRate(_playbackRate);
    await _player.open(
      Playlist(mediaItems, index: safeIndex),
      play: true,
    );
  }

  @override
  Future<void> replaceQueueKeepingCurrent(
    List<AudioTrack> tracks, {
    required int currentIndex,
  }) async {
    if (tracks.isEmpty) {
      await stop();
      return;
    }

    final safeIndex = currentIndex.clamp(0, tracks.length - 1);
    final currentPlaylist = _player.state.playlist;

    if (currentPlaylist.medias.isEmpty) {
      _currentQueue = List.unmodifiable(tracks);
      _lastTrackIndex = safeIndex;
      await _player.open(
        Playlist(
          tracks.map(_toMedia).toList(growable: false),
          index: safeIndex,
        ),
        play: false,
      );
      return;
    }

    _isMutatingQueue = true;
    try {
      final mpvIndex = currentPlaylist.index.clamp(
        0,
        currentPlaylist.medias.length - 1,
      );
      final total = currentPlaylist.medias.length;

      for (var i = total - 1; i > mpvIndex; i--) {
        await _player.remove(i);
      }
      for (var i = mpvIndex - 1; i >= 0; i--) {
        await _player.remove(i);
      }
      for (var i = 0; i < safeIndex; i++) {
        await _player.add(_toMedia(tracks[i]));
        await _player.move(i + 1, i);
      }
      for (var i = safeIndex + 1; i < tracks.length; i++) {
        await _player.add(_toMedia(tracks[i]));
      }

      _currentQueue = List.unmodifiable(tracks);
      _lastTrackIndex = safeIndex;
    } finally {
      _isMutatingQueue = false;
    }
  }

  Future<bool> _reloadIfStopped() async {
    if (!_isUnloadedByStop && _player.state.playlist.medias.isNotEmpty) {
      return false;
    }
    if (_currentQueue.isEmpty) return false;

    final safeIndex = _lastTrackIndex.clamp(0, _currentQueue.length - 1);
    await setQueue(_currentQueue, initialIndex: safeIndex);
    return true;
  }

  @override
  Future<void> play() async {
    if (await _reloadIfStopped()) return;
    await _player.setVolume((_targetVolume * _lastAppliedGain) * 100.0);
    await _player.setRate(_playbackRate);
    await _player.play();
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> playOrPause() async {
    if (await _reloadIfStopped()) return;
    await _player.playOrPause();
  }

  @override
  Future<void> stop() async {
    _isUnloadedByStop = true;
    _applyFadeInOnCurrentTrack = false;
    _lastAppliedGain = 1.0;
    await _player.stop();
  }

  @override
  Future<void> seek(Duration position) async {
    _applyFadeInOnCurrentTrack = false;
    if (await _reloadIfStopped()) {
      await _player.seek(position);
      return;
    }
    await _player.seek(position);
  }

  @override
  Future<void> next() async {
    if (await _reloadIfStopped()) return;
    await _player.next();
  }

  @override
  Future<void> previous() async {
    if (await _reloadIfStopped()) return;
    await _player.previous();
  }

  @override
  Future<void> jumpToIndex(int index) async {
    _lastTrackIndex = index;
    if (_isUnloadedByStop || _player.state.playlist.medias.isEmpty) {
      if (_currentQueue.isNotEmpty) {
        await setQueue(_currentQueue, initialIndex: index);
      }
      return;
    }
    await _player.jump(index);
  }

  @override
  Future<void> setVolume(double volume) async {
    _targetVolume = volume.clamp(0.0, 1.0);
    _volumeController.add(_targetVolume);
    await _player.setVolume((_targetVolume * _lastAppliedGain) * 100.0);
  }

  @override
  Future<void> setPlaybackRate(double rate) async {
    _playbackRate = rate.clamp(0.5, 3.0);
    await _player.setRate(_playbackRate);
  }

  @override
  Future<void> setLoopMode(EvalLoopMode mode) {
    final playlistMode = switch (mode) {
      EvalLoopMode.off => PlaylistMode.none,
      EvalLoopMode.all => PlaylistMode.loop,
      EvalLoopMode.one => PlaylistMode.single,
    };
    return _player.setPlaylistMode(playlistMode);
  }

  @override
  Future<void> setAudioDevice(EvalAudioDevice device) async {
    try {
      if (device.name == 'auto') {
        await _player.setAudioDevice(AudioDevice.auto());
      } else {
        await _player.setAudioDevice(
          AudioDevice(device.name, device.description),
        );
      }
    } catch (_) {
      // Fallback gracefully if selected device was disconnected.
    }
  }

  @override
  Future<void> setReplayGainMode(EvalReplayGainMode mode) {
    final mpvValue = switch (mode) {
      EvalReplayGainMode.off => 'no',
      EvalReplayGainMode.track => 'track',
      EvalReplayGainMode.album => 'album',
    };
    return _setMpvProperty('replaygain', mpvValue);
  }

  @override
  Future<void> setExclusiveAudio(bool enabled) {
    return _setMpvProperty('audio-exclusive', enabled ? 'yes' : 'no');
  }

  @override
  Future<void> setGaplessPlayback(bool enabled) {
    return _setMpvProperty('gapless-audio', enabled ? 'yes' : 'no');
  }

  @override
  Future<void> setMonoAudio(bool enabled) {
    return _setMpvProperty('audio-channels', enabled ? 'mono' : 'auto-safe');
  }

  @override
  Future<void> setEqualizer({
    required bool enabled,
    required List<double> bandsDb,
  }) {
    final filter = buildEqualizerAfGraph(enabled: enabled, bandsDb: bandsDb);
    return _setMpvProperty('af', filter);
  }

  @override
  Future<void> setCrossfadeSeconds(int seconds) async {
    _crossfadeSeconds = seconds.clamp(0, 12);
    if (_crossfadeSeconds == 0) {
      _applyFadeInOnCurrentTrack = false;
      _lastAppliedGain = 1.0;
      await _player.setVolume(_targetVolume * 100.0);
    }
  }

  @override
  Future<void> dispose() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    await _volumeController.close();
    await _indexController.close();
    await _specsController.close();
    await _devicesController.close();
    await _player.dispose();
  }
}
