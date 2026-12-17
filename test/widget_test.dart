import 'dart:async';
import 'dart:io';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/library/local_scanner.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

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
  test('AudioTrack parses Unicode Artist - Title and matches search queries', () {
    final track = AudioTrack.fromFilePath(
      r'C:\Music\Album Việt\Đen - Mang Tiền Về Cho Mẹ.flac',
    );
    expect(track.artist, 'Đen');
    expect(track.title, 'Mang Tiền Về Cho Mẹ');
    expect(track.album, 'Album Việt');
    expect(track.extension, 'FLAC');
    expect(track.isLossless, isTrue);
    expect(track.matchesQuery('mang tiền'), isTrue);
    expect(track.matchesQuery('flac'), isTrue);
    expect(track.matchesQuery('jazz'), isFalse);
  });

  test('SqliteLibraryRepository persists tracks, folders, and settings',
      () async {
    final repo = SqliteLibraryRepository.inMemory();
    addTearDown(repo.dispose);

    await repo.initialize();
    final tracks = [
      AudioTrack.fromFilePath(r'C:\Music\OST\Artist A - Song 01.flac').copyWith(
        duration: const Duration(minutes: 3, seconds: 45),
        sampleRateHz: 96000,
        trackNumber: 1,
      ),
      AudioTrack.fromFilePath(r'C:\Music\OST\告五人 - 愛人錯過.mp3').copyWith(
        duration: const Duration(minutes: 4, seconds: 52),
        trackNumber: 2,
      ),
    ];

    await repo.upsertTracks(tracks);
    await repo.addWatchedFolder(r'C:\Music\OST');
    await repo.setSetting('player_volume', '0.65');

    final loaded = await repo.getAllTracks();
    expect(loaded.length, 2);
    expect(loaded.first.sampleRateHz, 96000);
    expect(loaded.last.title, '愛人錯過');

    final folders = await repo.getWatchedFolders();
    expect(folders.length, 1);
    expect(await repo.getSetting('player_volume'), '0.65');

    await repo.clearTracks();
    expect(await repo.getAllTracks(), isEmpty);
  });

  test('LocalAudioScanner scans directory inside a background Isolate',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('eval_audio_scan_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    await File(p.join(tempDir.path, 'Band A - First Track.flac'))
        .writeAsBytes(const [0, 1, 2, 3]);
    await File(p.join(tempDir.path, 'Band B - Second Track.mp3'))
        .writeAsBytes(const [0, 1, 2, 3]);
    await File(p.join(tempDir.path, 'notes.txt')).writeAsString('ignore me');

    const scanner = LocalAudioScanner();
    final result = await scanner.scanDirectoryInIsolate(tempDir.path);

    expect(result.tracks.length, 2);
    expect(result.tracks.map((t) => t.extension), containsAll(['FLAC', 'MP3']));
    expect(result.elapsedMs, greaterThanOrEqualTo(0));
  });

  test('PlayerController persists library, filters lossless, and plays',
      () async {
    final fakeEngine = FakeAudioEngine();
    final repo = SqliteLibraryRepository.inMemory();
    final container = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(fakeEngine),
        libraryRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(playerControllerProvider.notifier);
    final tracks = [
      AudioTrack.fromFilePath(r'C:\Music\Live\Artist A - Track One.flac'),
      AudioTrack.fromFilePath(r'C:\Music\Live\Artist B - Track Two.mp3'),
    ];

    await controller.loadTracks(tracks);
    await Future<void>.delayed(Duration.zero);

    final loaded = container.read(playerControllerProvider);
    expect(loaded.libraryTracks.length, 2);
    expect(loaded.losslessCount, 1);
    expect(loaded.isPlaying, isTrue);
    expect(loaded.techSpecs.isHiRes, isTrue);

    controller.setFilterMode(LibraryFilterMode.lossless);
    expect(
      container.read(playerControllerProvider).filteredLibraryTracks.length,
      1,
    );

    controller.setFilterMode(LibraryFilterMode.all);
    controller.setSearchQuery('Track Two');
    final filtered =
        container.read(playerControllerProvider).filteredLibraryTracks;
    expect(filtered.length, 1);
    expect(filtered.first.extension, 'MP3');

    await controller.playFromFilteredLibrary(0);
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(playerControllerProvider).currentTrack?.title,
      'Track Two',
    );
  });

  testWidgets('EvalAudioApp renders Desktop Bento Grid with search & filters',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();
    await repo.upsertTracks([
      AudioTrack.fromFilePath(r'C:\Music\HiRes\Artist A - Lossless Demo.flac'),
      AudioTrack.fromFilePath(r'C:\Music\Pop\Artist B - Standard Demo.mp3'),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioEngineProvider.overrideWithValue(fakeEngine),
          libraryRepositoryProvider.overrideWithValue(repo),
        ],
        child: const EvalAudioApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('EVALAUDIO'), findsOneWidget);
    expect(find.text('WINDOWS // BENTO GRID'), findsOneWidget);
    expect(find.text('Lossless Demo'), findsOneWidget);
    expect(find.text('LOSSLESS (1)'), findsOneWidget);
  });

  testWidgets('EvalAudioApp adapts to Mobile Bento layout without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();
    await repo.upsertTracks([
      AudioTrack.fromFilePath(r'C:\Music\HiRes\Artist A - Lossless Demo.flac'),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioEngineProvider.overrideWithValue(fakeEngine),
          libraryRepositoryProvider.overrideWithValue(repo),
        ],
        child: const EvalAudioApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('EVALAUDIO'), findsOneWidget);
    expect(find.text('MOBILE // ADAPTIVE'), findsOneWidget);
    expect(find.text('Lossless Demo'), findsOneWidget);
  });
}
