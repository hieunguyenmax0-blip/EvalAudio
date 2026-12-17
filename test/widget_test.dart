import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/smart_shuffle.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/library/local_scanner.dart';
import 'package:eval_audio/core/lyrics/instrumental_detector.dart';
import 'package:eval_audio/core/lyrics/lrc_parser.dart';
import 'package:eval_audio/core/lyrics/netease_lyrics_provider.dart';
import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/main.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_waveform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class FakeAudioEngine implements AudioEngineService {
  final _playingController = StreamController<bool>.broadcast();
  final _completedController = StreamController<bool>.broadcast();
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
  EvalReplayGainMode replayGainMode = EvalReplayGainMode.off;
  bool exclusiveAudio = false;
  int crossfadeSeconds = 0;
  int replaceQueueCalls = 0;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<bool> get completedStream => _completedController.stream;

  void emitCompleted() => _completedController.add(true);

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
  Future<void> replaceQueueKeepingCurrent(
    List<AudioTrack> tracks, {
    required int currentIndex,
  }) async {
    replaceQueueCalls++;
    queue = List.unmodifiable(tracks);
    this.currentIndex = currentIndex;
  }

  @override
  Future<void> setLoopMode(EvalLoopMode mode) async {
    loopMode = mode;
  }

  @override
  Future<void> setReplayGainMode(EvalReplayGainMode mode) async {
    replayGainMode = mode;
  }

  @override
  Future<void> setExclusiveAudio(bool enabled) async {
    exclusiveAudio = enabled;
  }

  @override
  Future<void> setCrossfadeSeconds(int seconds) async {
    crossfadeSeconds = seconds;
  }

  @override
  Future<void> dispose() async {
    await _playingController.close();
    await _completedController.close();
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

  test('Shuffle keeps active track uninterrupted and reshuffles cleanly',
      () async {
    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();
    final container = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(fakeEngine),
        libraryRepositoryProvider.overrideWithValue(repo),
        shuffleRandomProvider.overrideWithValue(Random(42)),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(playerControllerProvider.notifier);
    final tracks = [
      AudioTrack.fromFilePath(r'C:\Music\A - Track 1.flac'),
      AudioTrack.fromFilePath(r'C:\Music\B - Track 2.flac'),
      AudioTrack.fromFilePath(r'C:\Music\C - Track 3.flac'),
      AudioTrack.fromFilePath(r'C:\Music\D - Track 4.flac'),
      AudioTrack.fromFilePath(r'C:\Music\E - Track 5.flac'),
    ];

    // Start playing the LAST track (Track 5).
    await controller.loadTracks(tracks, initialIndex: 4);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(playerControllerProvider).currentTrack?.title, 'Track 5');

    // Turn Shuffle ON while Track 5 is playing:
    // Track 5 MUST remain the active track at index 0 with zero jump!
    await controller.toggleShuffle();
    final afterShuffleOn = container.read(playerControllerProvider);
    expect(afterShuffleOn.isShuffle, isTrue);
    expect(afterShuffleOn.currentIndex, 0);
    expect(afterShuffleOn.currentTrack?.title, 'Track 5');
    expect(afterShuffleOn.queue.length, 5);
    expect(fakeEngine.replaceQueueCalls, 1);

    // Advance to next shuffled track (must NOT be Track 5).
    await controller.next();
    await Future<void>.delayed(Duration.zero);
    final nextShuffledTrack =
        container.read(playerControllerProvider).currentTrack!;
    expect(nextShuffledTrack.title, isNot('Track 5'));

    // Turn Shuffle OFF: original order restored, currently playing track stays unchanged!
    await controller.toggleShuffle();
    final afterShuffleOff = container.read(playerControllerProvider);
    expect(afterShuffleOff.isShuffle, isFalse);
    expect(afterShuffleOff.currentTrack?.id, nextShuffledTrack.id);
    expect(afterShuffleOff.queue.map((t) => t.title).toList(), [
      'Track 1',
      'Track 2',
      'Track 3',
      'Track 4',
      'Track 5',
    ]);

    // Turn Shuffle ON + Repeat All, simulate end-of-cycle completion -> fresh shuffle!
    await controller.toggleShuffle();
    await controller.cycleLoopMode(); // EvalLoopMode.all
    final trackBeforeEnd =
        container.read(playerControllerProvider).currentTrack!.id;
    fakeEngine.emitCompleted();
    await Future<void>.delayed(Duration.zero);

    final afterReshuffle = container.read(playerControllerProvider);
    expect(afterReshuffle.currentIndex, 0);
    expect(afterReshuffle.currentTrack?.id, isNot(trackBeforeEnd));
  });

  test('SmartShuffleEngine avoids back-to-back same artist when possible', () {
    final tracks = [
      AudioTrack.fromFilePath(r'C:\Music\A1.flac')
          .copyWith(artist: 'Sakamoto', album: '12', genre: 'Piano'),
      AudioTrack.fromFilePath(r'C:\Music\A2.flac')
          .copyWith(artist: 'Sakamoto', album: '12', genre: 'Piano'),
      AudioTrack.fromFilePath(r'C:\Music\A3.flac')
          .copyWith(artist: 'Sakamoto', album: 'async', genre: 'Ambient'),
      AudioTrack.fromFilePath(r'C:\Music\B1.flac')
          .copyWith(artist: 'Hisaishi', album: 'Works', genre: 'Piano'),
      AudioTrack.fromFilePath(r'C:\Music\C1.flac')
          .copyWith(artist: 'Accusefive', album: 'Live', genre: 'Indie'),
      AudioTrack.fromFilePath(r'C:\Music\D1.flac')
          .copyWith(artist: 'Debussy', album: 'Solo', genre: 'Piano'),
    ];

    final shuffled = SmartShuffleEngine.generate(
      tracks: tracks,
      anchorTrack: tracks.first,
      random: Random(7),
    );

    expect(shuffled.length, tracks.length);
    expect(shuffled.first.id, tracks.first.id);
    for (var i = 1; i < shuffled.length; i++) {
      expect(shuffled[i].artist, isNot(shuffled[i - 1].artist));
    }
  });

  test('Audiophile modes (Crossfade, ReplayGain, WASAPI) & Drag-Drop work',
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

    await controller.cycleCrossfade(); // 0 -> 2s
    expect(container.read(playerControllerProvider).crossfadeSeconds, 2);
    expect(fakeEngine.crossfadeSeconds, 2);

    await controller.cycleReplayGain(); // track -> album
    expect(
      container.read(playerControllerProvider).replayGainMode,
      EvalReplayGainMode.album,
    );
    expect(fakeEngine.replayGainMode, EvalReplayGainMode.album);

    await controller.toggleExclusiveAudio();
    expect(container.read(playerControllerProvider).exclusiveAudio, isTrue);
    expect(fakeEngine.exclusiveAudio, isTrue);

    final tempDir = await Directory.systemTemp.createTemp('eval_drop_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
    final droppedFile = File(p.join(tempDir.path, 'Ryuichi - Aqua.flac'));
    await droppedFile.writeAsBytes(const [0, 1, 2, 3]);

    await controller.importDroppedPaths([droppedFile.path]);
    final state = container.read(playerControllerProvider);
    expect(state.libraryTracks.length, 1);
    expect(state.currentTrack?.title, 'Aqua');
  });

  testWidgets('DotMatrixDisplay and DotMatrixWaveform render and seek on tap',
      (WidgetTester tester) async {
    final envA = DotMatrixWaveform.generateEnvelope('track_seed_1', 40);
    final envB = DotMatrixWaveform.generateEnvelope('track_seed_1', 40);
    expect(envA, equals(envB));
    expect(envA.every((v) => v >= 0.16 && v <= 1.0), isTrue);

    double? soughtRatio;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const DotMatrixDisplay(text: '17:55:08'),
              SizedBox(
                width: 300,
                child: DotMatrixWaveform(
                  progress: 0.25,
                  isPlaying: false,
                  enabled: true,
                  trackSeed: 'track_seed_1',
                  onSeekRatio: (r) => soughtRatio = r,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(DotMatrixDisplay), findsOneWidget);
    expect(find.byType(DotMatrixWaveform), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.byType(DotMatrixWaveform)));
    await tester.pump();
    expect(soughtRatio, isNotNull);
    expect(soughtRatio!, closeTo(0.5, 0.08));
  });

  test('FilenameCleaner strips download junk and generic folders', () {
    final parsed = FilenameCleaner.parseArtistAndTitle(
      '01. Ryuichi_Sakamoto - Merry Christmas Mr. Lawrence (Official Audio) [abc123XYZ09]',
    );
    expect(parsed.artist, 'Ryuichi Sakamoto');
    expect(parsed.title, 'Merry Christmas Mr. Lawrence');
    expect(FilenameCleaner.cleanAlbumFromFolder('Downloads'), 'Single / Local');
    expect(FilenameCleaner.cleanAlbumFromFolder('Playing the Piano'),
        'Playing the Piano');
  });

  test('LrcParser parses synced timestamps and resolves active line index', () {
    const sampleLrc = '''
[ar:Accusefive]
[00:12.50] Line one
[00:20.00][00:45.25] Repeated chorus
[00:30.00] Line two
''';
    final parsed = LrcParser.parse(sampleLrc, sourceLabel: 'LOCAL .LRC');
    expect(parsed.isSynced, isTrue);
    expect(parsed.lines.length, 4);
    expect(parsed.activeLineIndexAt(const Duration(seconds: 5)), -1);
    expect(parsed.activeLineIndexAt(const Duration(seconds: 15)), 0);
    expect(parsed.activeLineIndexAt(const Duration(seconds: 25)), 1);
    expect(parsed.activeLineIndexAt(const Duration(seconds: 46)), 3);
  });

  test('SQLite caches lyrics and updateTrackMetadata updates live track',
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

    await repo.saveCachedLyrics(
      trackId: 'track_1',
      rawLrc: '[00:05.00] Hello world',
      sourceLabel: 'LRCLIB SYNCED',
      isSynced: true,
    );
    final cached = await repo.getCachedLyrics('track_1');
    expect(cached?.isSynced, isTrue);
    expect(cached?.sourceLabel, 'LRCLIB SYNCED');

    final controller = container.read(playerControllerProvider.notifier);
    final rawTrack = AudioTrack.fromFilePath(
      r'C:\Users\demo\Downloads\01. Chopin_Etude [Official Video].m4a',
    );
    expect(rawTrack.album, 'Single / Local');

    await controller.loadTracks([rawTrack]);
    final edited = rawTrack.copyWith(
      title: 'Étude Op. 10, No. 3 in E Major',
      artist: 'Frédéric Chopin (Sviatoslav Richter)',
      album: 'Chopin: Études',
      genre: 'Classical',
    );
    await controller.updateTrackMetadata(edited, writeToFile: false);

    final state = container.read(playerControllerProvider);
    expect(state.currentTrack?.title, 'Étude Op. 10, No. 3 in E Major');
    expect(state.currentTrack?.genre, 'Classical');
  });

  testWidgets('Lyrics tab displays synced lyrics panel cleanly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();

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

    expect(find.text('DISCOVER'), findsNothing);
    await tester.tap(find.text('LYRICS'));
    await tester.pumpAndSettle();

    expect(find.text('SYNCED LYRICS'), findsOneWidget);
    expect(find.text('NO TRACK PLAYING'), findsOneWidget);
  });

  test('InstrumentalDetector separates classical/instrumental from vocal tracks',
      () {
    final chopin = AudioTrack.fromFilePath(
      r'C:\Users\demo\Downloads\Chopin F. Etude in E major Op.10 No.3.m4a',
    ).copyWith(artist: 'Sviatoslav Richter');
    final pianoCover = AudioTrack.fromFilePath(
      r'C:\Music\River Flows In You (Piano Ver).flac',
    );
    final vietInst = AudioTrack.fromFilePath(
      r'C:\Music\Nhạc Trịnh Không Lời.mp3',
    );
    final vocalCpop = AudioTrack.fromFilePath(
      r'C:\Music\告五人 Accusefive - 愛人錯過.flac',
    ).copyWith(genre: 'Indie Pop');
    final vocalVpop = AudioTrack.fromFilePath(
      r'C:\Music\Đen - Mang Tiền Về Cho Mẹ.flac',
    ).copyWith(genre: 'Hip-Hop');

    expect(InstrumentalDetector.isLikelyInstrumental(chopin), isTrue);
    expect(InstrumentalDetector.isLikelyInstrumental(pianoCover), isTrue);
    expect(InstrumentalDetector.isLikelyInstrumental(vietInst), isTrue);
    expect(InstrumentalDetector.isLikelyInstrumental(vocalCpop), isFalse);
    expect(InstrumentalDetector.isLikelyInstrumental(vocalVpop), isFalse);
  });

  test('ParsedLyrics supports timing offset and bilingual translation alignment',
      () async {
    const origLrc = '''
[00:10.00] 走過路過沒遇過
[00:20.00] 回頭轉頭還是錯
''';
    const viLrc = '''
[00:10.00] Đi ngang lướt qua chưa từng gặp
[00:20.00] Ngoảnh đầu quay lại vẫn là sai
''';

    final parsed = LrcParser.parse(
      origLrc,
      sourceLabel: 'LRCLIB SYNCED',
      offsetMs: 2000,
      rawTranslatedLrc: viLrc,
    );
    // With +2s offset, playback at 00:08.50 triggers the 00:10.00 line.
    expect(
      parsed.activeLineIndexAt(const Duration(seconds: 8, milliseconds: 500)),
      0,
    );
    expect(parsed.hasTranslation, isTrue);
    expect(parsed.translationForIndex(0), 'Đi ngang lướt qua chưa từng gặp');
    expect(parsed.translationForIndex(1), 'Ngoảnh đầu quay lại vẫn là sai');

    // Verify SQLite persists instrumental flag, offsetMs, and translatedLrc.
    final repo = SqliteLibraryRepository.inMemory();
    addTearDown(repo.dispose);
    await repo.saveCachedLyrics(
      trackId: 't_bilingual',
      rawLrc: origLrc,
      sourceLabel: 'LRCLIB SYNCED',
      isSynced: true,
      isInstrumental: false,
      offsetMs: -500,
      translatedLrc: viLrc,
    );
    final saved = await repo.getCachedLyrics('t_bilingual');
    expect(saved?.offsetMs, -500);
    expect(saved?.translatedLrc, contains('Ngoảnh đầu quay lại'));
  });

  test('NetEaseLyricsProvider parses search songs, synced LRC, and instrumentals',
      () {
    const searchJson = '''
    {
      "result": {
        "songs": [
          {
            "id": 1368754688,
            "name": "愛人錯過",
            "duration": 292000,
            "artists": [{"name": "告五人"}],
            "album": {"name": "我肯定在幾百年前就說過愛你"}
          }
        ]
      }
    }
    ''';
    final songs = NetEaseLyricsProvider.parseSearchResponse(searchJson);
    expect(songs.length, 1);
    expect(songs.first.songId, 1368754688);
    expect(songs.first.artist, '告五人');
    expect(songs.first.durationSeconds, 292);

    const syncedJson = '{"lrc": {"lyric": "[00:15.20] 我肯定在幾百年前就說過愛你"}}';
    final payload = NetEaseLyricsProvider.parseLyricResponse(syncedJson);
    expect(payload.isInstrumental, isFalse);
    expect(payload.syncedLrc, contains('00:15.20'));

    const instJson = '{"nolyric": true, "lrc": {"lyric": ""}}';
    final instPayload = NetEaseLyricsProvider.parseLyricResponse(instJson);
    expect(instPayload.isInstrumental, isTrue);
  });
}
