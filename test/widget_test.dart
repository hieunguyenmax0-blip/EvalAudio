import 'dart:async';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAudioEngine implements AudioEngineService {
  final _playingController = StreamController<bool>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _volumeController = StreamController<double>.broadcast();
  final _indexController = StreamController<int>.broadcast();
  final _specsController = StreamController<AudioTechSpecs>.broadcast();
  final _errorController = StreamController<String>.broadcast();

  List<AudioTrack> queue = const [];
  int currentIndex = 0;
  bool isPlaying = false;
  double volume = 0.85;
  EvalLoopMode loopMode = EvalLoopMode.off;
  bool shuffle = false;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<Duration> get durationStream => _durationController.stream;

  @override
  Stream<double> get volumeStream => _volumeController.stream;

  @override
  Stream<int> get currentIndexStream => _indexController.stream;

  @override
  Stream<AudioTechSpecs> get techSpecsStream => _specsController.stream;

  @override
  Stream<String> get errorStream => _errorController.stream;

  @override
  Future<void> setQueue(List<AudioTrack> tracks, {int initialIndex = 0}) async {
    queue = List.unmodifiable(tracks);
    currentIndex = initialIndex;
    isPlaying = true;
    _indexController.add(currentIndex);
    _playingController.add(true);
    _durationController.add(const Duration(minutes: 4, seconds: 12));
    _specsController.add(
      AudioTechSpecs(
        codec: tracks[initialIndex].extension,
        sampleFormat: 's24p',
        sampleRateHz: 96000,
        bitrateBps: 2840000,
        channels: 'stereo',
      ),
    );
  }

  @override
  Future<void> play() async {
    isPlaying = true;
    _playingController.add(true);
  }

  @override
  Future<void> pause() async {
    isPlaying = false;
    _playingController.add(false);
  }

  @override
  Future<void> playOrPause() async {
    isPlaying ? await pause() : await play();
  }

  @override
  Future<void> stop() async {
    isPlaying = false;
    _playingController.add(false);
    _positionController.add(Duration.zero);
  }

  @override
  Future<void> seek(Duration position) async {
    _positionController.add(position);
  }

  @override
  Future<void> next() async {
    if (currentIndex + 1 < queue.length) {
      currentIndex++;
      _indexController.add(currentIndex);
    }
  }

  @override
  Future<void> previous() async {
    if (currentIndex > 0) {
      currentIndex--;
      _indexController.add(currentIndex);
    }
  }

  @override
  Future<void> jumpToIndex(int index) async {
    currentIndex = index;
    _indexController.add(currentIndex);
  }

  @override
  Future<void> setVolume(double v) async {
    volume = v;
    _volumeController.add(v);
  }

  @override
  Future<void> setLoopMode(EvalLoopMode mode) async {
    loopMode = mode;
  }

  @override
  Future<void> setShuffle(bool enabled) async {
    shuffle = enabled;
  }

  @override
  Future<void> dispose() async {
    await _playingController.close();
    await _positionController.close();
    await _durationController.close();
    await _volumeController.close();
    await _indexController.close();
    await _specsController.close();
    await _errorController.close();
  }
}

void main() {
  test('AudioTrack parses Artist - Title and detects lossless format', () {
    final track = AudioTrack.fromFilePath(
      r'C:\Music\Album Việt\Đen - Mang Tiền Về Cho Mẹ.flac',
    );
    expect(track.artist, 'Đen');
    expect(track.title, 'Mang Tiền Về Cho Mẹ');
    expect(track.album, 'Album Việt');
    expect(track.extension, 'FLAC');
    expect(track.isLossless, isTrue);
  });

  test('PlayerController manages queue, transport, and Hi-Res telemetry',
      () async {
    final fakeEngine = FakeAudioEngine();
    final container = ProviderContainer(
      overrides: [audioEngineProvider.overrideWithValue(fakeEngine)],
    );
    addTearDown(container.dispose);

    final controller = container.read(playerControllerProvider.notifier);
    final tracks = [
      AudioTrack.fromFilePath(r'C:\Music\Live\Artist A - Track One.flac'),
      AudioTrack.fromFilePath(r'C:\Music\Live\Artist B - Track Two.wav'),
    ];

    await controller.loadTracks(tracks);
    await Future<void>.delayed(Duration.zero);

    final loaded = container.read(playerControllerProvider);
    expect(loaded.queue.length, 2);
    expect(loaded.currentIndex, 0);
    expect(loaded.isPlaying, isTrue);
    expect(loaded.techSpecs.isHiRes, isTrue);
    expect(loaded.techSpecs.formattedSampleRate, '96 KHZ');
    expect(loaded.techSpecs.formattedBitDepth, '24-BIT');

    await controller.next();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(playerControllerProvider).currentIndex, 1);

    await controller.playOrPause();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(playerControllerProvider).isPlaying, isFalse);

    await controller.cycleLoopMode();
    expect(container.read(playerControllerProvider).loopMode, EvalLoopMode.all);

    await controller.toggleShuffle();
    expect(container.read(playerControllerProvider).isShuffle, isTrue);
  });

  testWidgets('EvalAudioApp renders Desktop Bento Grid cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeEngine = FakeAudioEngine();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [audioEngineProvider.overrideWithValue(fakeEngine)],
        child: const EvalAudioApp(),
      ),
    );

    expect(find.text('EVALAUDIO'), findsOneWidget);
    expect(find.text('WINDOWS // BENTO GRID'), findsOneWidget);
    expect(find.text('NOW PLAYING'), findsOneWidget);
    expect(find.text('SIGNAL TELEMETRY'), findsOneWidget);
    expect(find.text('TRANSPORT & GAIN'), findsOneWidget);
  });

  testWidgets('EvalAudioApp adapts to Mobile Bento layout cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeEngine = FakeAudioEngine();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [audioEngineProvider.overrideWithValue(fakeEngine)],
        child: const EvalAudioApp(),
      ),
    );

    expect(find.text('EVALAUDIO'), findsOneWidget);
    expect(find.text('MOBILE // ADAPTIVE'), findsOneWidget);
    expect(find.text('NOW PLAYING'), findsOneWidget);
  });
}
