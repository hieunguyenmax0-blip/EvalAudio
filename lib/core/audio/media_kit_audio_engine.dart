import 'dart:async';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;

/// [AudioEngineService] backed by `media_kit` (`libmpv`) for Lossless / Hi-Res
/// audio playback on Windows and Mobile.
class MediaKitAudioEngine implements AudioEngineService {
  MediaKitAudioEngine({Player? player})
      : _player = player ?? Player(configuration: const PlayerConfiguration()) {
    _bindStreams();
  }

  final Player _player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final StreamController<AudioTechSpecs> _specsController =
      StreamController<AudioTechSpecs>.broadcast();

  List<AudioTrack> _currentQueue = const [];
  AudioTechSpecs _latestSpecs = const AudioTechSpecs();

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
      _player.stream.playlist.listen((playlist) {
        final ext = _activeTrackExtension;
        if (ext != null && ext != _latestSpecs.codec) {
          _latestSpecs = _latestSpecs.copyWith(codec: ext);
          _specsController.add(_latestSpecs);
        }
      }),
    );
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
  Stream<Duration> get positionStream => _player.stream.position;

  @override
  Stream<Duration> get durationStream => _player.stream.duration;

  @override
  Stream<double> get volumeStream =>
      _player.stream.volume.map((v) => (v / 100.0).clamp(0.0, 1.0));

  @override
  Stream<int> get currentIndexStream =>
      _player.stream.playlist.map((playlist) => playlist.index);

  @override
  Stream<AudioTechSpecs> get techSpecsStream => _specsController.stream;

  @override
  Stream<String> get errorStream => _player.stream.error;

  @override
  Future<void> setQueue(List<AudioTrack> tracks, {int initialIndex = 0}) async {
    _currentQueue = List.unmodifiable(tracks);
    if (tracks.isEmpty) {
      await stop();
      return;
    }

    final safeIndex = initialIndex.clamp(0, tracks.length - 1);
    final mediaItems = tracks.map((t) => Media(t.path)).toList(growable: false);

    _latestSpecs = AudioTechSpecs(codec: tracks[safeIndex].extension);
    _specsController.add(_latestSpecs);

    await _player.open(
      Playlist(mediaItems, index: safeIndex),
      play: true,
    );
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> next() => _player.next();

  @override
  Future<void> previous() => _player.previous();

  @override
  Future<void> jumpToIndex(int index) => _player.jump(index);

  @override
  Future<void> setVolume(double volume) =>
      _player.setVolume((volume.clamp(0.0, 1.0)) * 100.0);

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
  Future<void> setShuffle(bool enabled) => _player.setShuffle(enabled);

  @override
  Future<void> dispose() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    await _specsController.close();
    await _player.dispose();
  }
}
