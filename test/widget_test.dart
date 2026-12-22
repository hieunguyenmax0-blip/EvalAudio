import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/media_kit_audio_engine.dart';
import 'package:eval_audio/core/audio/smart_shuffle.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/library/local_scanner.dart';
import 'package:eval_audio/core/lyrics/auto_lyrics_aligner.dart';
import 'package:eval_audio/core/lyrics/instrumental_detector.dart';
import 'package:eval_audio/core/lyrics/lrc_parser.dart';
import 'package:eval_audio/core/lyrics/lyrics_service.dart';
import 'package:eval_audio/core/lyrics/netease_lyrics_provider.dart';
import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:eval_audio/core/metadata/metadata_lookup_service.dart';
import 'package:eval_audio/core/platform/android_media_bridge.dart';
import 'package:eval_audio/core/platform/platform_capabilities.dart';
import 'package:eval_audio/core/settings/settings_store.dart';
import 'package:eval_audio/core/splitter/ffmpeg_splitter_service.dart';
import 'package:eval_audio/core/splitter/timestamp_parser.dart';
import 'package:eval_audio/core/sync/lan_sync_client.dart';
import 'package:eval_audio/core/sync/lan_sync_server.dart';
import 'package:eval_audio/core/sync/sync_models.dart';
import 'package:eval_audio/features/lyrics/fullscreen_lyrics_screen.dart';
import 'package:eval_audio/features/player/player_controller.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:eval_audio/features/player/widgets/tag_editor_dialog.dart';
import 'package:eval_audio/features/settings/settings_models.dart';
import 'package:eval_audio/main.dart';
import 'package:eval_audio/ui/theme/cover_color_extractor.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_display.dart';
import 'package:eval_audio/ui/widgets/dot_matrix_waveform.dart';
import 'package:eval_audio/ui/widgets/nothing_hardware_slider.dart';
import 'package:eval_audio/ui/widgets/vinyl_sleeve_disc.dart';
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
  final _devicesController =
      StreamController<List<EvalAudioDevice>>.broadcast();

  List<AudioTrack> queue = const [];
  List<EvalAudioDevice> devices = const [
    EvalAudioDevice.auto,
    EvalAudioDevice(name: 'wasapi/dac', description: 'FiiO K7 USB DAC'),
  ];
  EvalAudioDevice selectedDevice = EvalAudioDevice.auto;
  int currentIndex = 0;
  bool isPlaying = false;
  double volume = 0.85;
  double playbackRate = 1.0;
  EvalLoopMode loopMode = EvalLoopMode.off;
  EvalReplayGainMode replayGainMode = EvalReplayGainMode.off;
  bool exclusiveAudio = false;
  bool gaplessPlayback = true;
  bool monoAudio = false;
  bool eqEnabled = false;
  List<double> eqBandsDb = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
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
  Stream<List<EvalAudioDevice>> get audioDevicesStream =>
      _devicesController.stream;

  @override
  List<EvalAudioDevice> get currentAudioDevices => devices;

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
  Future<void> setPlaybackRate(double rate) async {
    playbackRate = rate;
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
  Future<void> setAudioDevice(EvalAudioDevice device) async {
    selectedDevice = device;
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
  Future<void> setGaplessPlayback(bool enabled) async {
    gaplessPlayback = enabled;
  }

  @override
  Future<void> setMonoAudio(bool enabled) async {
    monoAudio = enabled;
  }

  @override
  Future<void> setEqualizer({
    required bool enabled,
    required List<double> bandsDb,
  }) async {
    eqEnabled = enabled;
    eqBandsDb = List<double>.unmodifiable(bandsDb);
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
    await _devicesController.close();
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
    expect(find.text('Lossless Demo'), findsOneWidget);
    expect(find.text('1.0X'), findsOneWidget);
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

  testWidgets('Desktop 3-Column Tech Glyph Dashboard & 2-Column Lyrics tab render cleanly',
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
    // 3-Column Windows Dashboard: Left Deck + Signal Path DAC, Center Waveform + Transport, Right Always-Visible Lyrics!
    expect(find.text('DECK'), findsOneWidget);
    expect(find.text('SIGNAL PATH • DAC'), findsOneWidget);
    expect(find.text('WAVEFORM & TRANSPORT'), findsOneWidget);
    expect(find.text('SYNCED LYRICS'), findsOneWidget);
    expect(find.text('NO TRACK PLAYING'), findsOneWidget);

    // Toggle to 2-Column Compact Desktop via Sidebar -> LYRICS tab works cleanly.
    await tester.tap(find.text('DECK: 3-COL'));
    await tester.pumpAndSettle();
    expect(find.text('DECK: 2-COL'), findsOneWidget);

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

  test('Split Studio Tier 1 (ffprobe), Tier 2 (Timestamps/.cue), Tier 3 (Silence)',
      () {
    // Tier 1: ffprobe JSON chapters + codec mapping.
    const ffprobeJson = '''
    {
      "format": {
        "duration": "620.0",
        "tags": {"title": "Live Piano Session", "artist": "Ryuichi Sakamoto"}
      },
      "streams": [
        {"codec_type": "video", "codec_name": "h264"},
        {"codec_type": "audio", "codec_name": "opus"}
      ],
      "chapters": [
        {"start_time": "0.0", "end_time": "210.5", "tags": {"title": "01. Energy Flow (Live)"}},
        {"start_time": "210.5", "end_time": "620.0", "tags": {"title": "02. Aqua"}}
      ]
    }
    ''';
    final probe =
        FfmpegSplitterService.parseFfprobeJson(r'C:\Videos\live.mkv', ffprobeJson);
    expect(probe.hasVideo, isTrue);
    expect(probe.audioCodec, 'opus');
    expect(probe.chapters.length, 2);
    expect(probe.chapters.first.title, 'Energy Flow');
    expect(
      FfmpegSplitterService.resolveLosslessContainerExtension('opus').extension,
      'opus',
    );
    expect(
      FfmpegSplitterService.resolveLosslessContainerExtension('aac').extension,
      'm4a',
    );

    // Tier 2A: Free-form description timestamps.
    const desc = '''
    00:00 Accusefive - 愛人錯過
    04:52 Accusefive - 披星戴月的想你
    1:01:10 Outro
    ''';
    final parsedDesc = TimestampParser.parseAuto(
      desc,
      totalDuration: const Duration(hours: 1, minutes: 5),
    );
    expect(parsedDesc.length, 3);
    expect(parsedDesc[0].artist, 'Accusefive');
    expect(parsedDesc[0].title, '愛人錯過');
    expect(parsedDesc[0].end, const Duration(minutes: 4, seconds: 52));
    expect(parsedDesc[2].start, const Duration(hours: 1, minutes: 1, seconds: 10));

    // Tier 2B: Standard .cue sheet.
    const cue = '''
    PERFORMER "Chopin"
    TITLE "Etudes"
      TRACK 01 AUDIO
        TITLE "Op. 10 No. 3"
        INDEX 01 00:00:00
      TRACK 02 AUDIO
        TITLE "Op. 10 No. 12"
        INDEX 01 04:15:37
    ''';
    final parsedCue = TimestampParser.parseAuto(
      cue,
      totalDuration: const Duration(minutes: 7),
    );
    expect(parsedCue.length, 2);
    expect(parsedCue.first.artist, 'Chopin');
    expect(parsedCue.last.start.inSeconds, 255);

    // Duplicate chapter filename collision protection.
    final used = <String>{};
    final f1 = TimestampParser.buildUniqueFileName(
      trackNumber: 1,
      title: 'Interlude: Live?',
      extension: 'm4a',
      usedLowerNames: used,
    );
    final f2 = TimestampParser.buildUniqueFileName(
      trackNumber: 1,
      title: 'Interlude: Live?',
      extension: 'm4a',
      usedLowerNames: used,
    );
    expect(f1, '01 - Interlude Live.m4a');
    expect(f2, '01 - Interlude Live (2).m4a');

    // Tier 3: FFmpeg silencedetect stderr parsing.
    const silenceStderr = '''
    [silencedetect @ 0x1] silence_start: 180.0
    [silencedetect @ 0x1] silence_end: 182.4 | silence_duration: 2.4
    [silencedetect @ 0x1] silence_start: 365.0
    [silencedetect @ 0x1] silence_end: 367.0 | silence_duration: 2.0
    ''';
    final silenceTracks = FfmpegSplitterService.parseSilenceDetectStderr(
      silenceStderr,
      totalDuration: const Duration(seconds: 540),
    );
    expect(silenceTracks.length, 3);
    expect(silenceTracks[0].end.inSeconds, 181);
    expect(silenceTracks[1].start.inSeconds, 181);
    expect(silenceTracks[2].end.inSeconds, 540);
  });

  testWidgets('Split Studio tab renders cleanly on Desktop Bento',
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
          ffmpegSplitterProvider.overrideWithValue(_FakeFfmpegSplitter()),
        ],
        child: const EvalAudioApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('SPLIT'));
    await tester.pumpAndSettle();

    expect(find.text('SPLIT STUDIO • 3-TIER LOSSLESS'), findsOneWidget);
    expect(find.text('FFMPEG READY'), findsOneWidget);
    expect(find.text('3-TIER LOSSLESS ALBUM SPLITTER'), findsOneWidget);
  });

  test('Playback speed clamps 0.5x-3.0x, persists, and Stop->Play resumes',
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
    final track = AudioTrack.fromFilePath(r'C:\Music\Test - Speed Demo.flac');
    await controller.loadTracks([track]);

    await controller.setPlaybackRate(1.75);
    expect(container.read(playerControllerProvider).playbackRate, 1.75);
    expect(fakeEngine.playbackRate, 1.75);
    final persistedShared =
        await container.read(settingsStoreProvider).loadShared();
    expect(persistedShared.playback.playbackRate, 1.75);

    // Out-of-bounds speeds clamp cleanly to [0.5, 3.0].
    await controller.setPlaybackRate(5.0);
    expect(container.read(playerControllerProvider).playbackRate, 3.0);
    await controller.setPlaybackRate(0.1);
    expect(container.read(playerControllerProvider).playbackRate, 0.5);

    // Stop then Play resumes cleanly.
    await controller.stop();
    expect(container.read(playerControllerProvider).isPlaying, isFalse);
    await controller.playOrPause();
    await Future<void>.delayed(Duration.zero);
    expect(container.read(playerControllerProvider).isPlaying, isTrue);
  });

  testWidgets(
      'Nothing OS Volume & Speed pod expands smoothly, applies presets, and mutes',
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

    // Initially in Volume Mode: 1 unified NothingDotSlider, speed numbers hidden.
    expect(find.byType(NothingDotSlider), findsOneWidget);
    expect(find.text('1.5X'), findsNothing);
    expect(find.text('1.0X'), findsOneWidget);

    // Tap the integrated Speed pill (1.0X) on the bar -> morphs smoothly into Speed Mode.
    await tester.tap(find.text('1.0X'));
    await tester.pumpAndSettle();

    // Still 1 unified NothingDotSlider (now Speed), plus speed number chips visible!
    expect(find.byType(NothingDotSlider), findsOneWidget);
    expect(find.text('0.5X'), findsOneWidget);
    expect(find.text('1.5X'), findsOneWidget);
    expect(find.text('3.0X'), findsOneWidget);

    // Tap 1.5X speed number chip and verify engine speed updates.
    await tester.tap(find.text('1.5X'));
    await tester.pumpAndSettle();
    expect(fakeEngine.playbackRate, 1.5);

    // Tap the integrated Volume pill (85%) to morph back to Volume Mode.
    await tester.tap(find.text('85%'));
    await tester.pumpAndSettle();
    expect(find.text('3.0X'), findsNothing);
    expect(find.text('1.5X'), findsOneWidget);

    // Tap speaker icon to mute, then tap again to restore volume.
    await tester.tap(find.byIcon(Icons.volume_up_rounded));
    await tester.pumpAndSettle();
    expect(fakeEngine.volume, 0.0);
    expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pumpAndSettle();
    expect(fakeEngine.volume, closeTo(0.85, 0.01));
  });

  testWidgets(
      'Android Mobile Skin hides Windows-only controls & renders cleanly at 390px',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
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
          platformCapabilitiesProvider.overrideWithValue(
            const PlatformCapabilities.androidMobile(),
          ),
        ],
        child: const EvalAudioApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Android Mobile shows LIBRARY & LYRICS, hides desktop-only SPLIT & WASAPI,
    // and displays the inline Signal Path strip + Interactive Red Waveform.
    expect(find.text('LIBRARY'), findsOneWidget);
    expect(find.text('LYRICS'), findsOneWidget);
    expect(find.text('SPLIT'), findsNothing);
    expect(find.textContaining('WASAPI'), findsNothing);
    expect(find.text('BG AUDIO: ON'), findsOneWidget);
    expect(find.textContaining('AUDIOTRACK'), findsOneWidget);
    expect(find.byType(DotMatrixWaveform), findsOneWidget);
  });

  test('Android MediaSession bridge syncs playback & handles lockscreen/ducking',
      () async {
    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();
    final bridge = NoopPlatformMediaBridge();
    final container = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(fakeEngine),
        libraryRepositoryProvider.overrideWithValue(repo),
        platformMediaBridgeProvider.overrideWithValue(bridge),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(playerControllerProvider.notifier);
    final tracks = [
      AudioTrack.fromFilePath(r'C:\Music\Artist A - Track One.flac'),
      AudioTrack.fromFilePath(r'C:\Music\Artist B - Track Two.flac'),
    ];
    await controller.loadTracks(tracks);
    await Future<void>.delayed(Duration.zero);

    expect(bridge.updates, isNotEmpty);
    expect(bridge.updates.last['title'], 'Track One');

    // Simulate Bluetooth / Lock Screen Pause, Seek, Ducking & Stop.
    bridge.emitAction(const NativeMediaAction(NativeMediaActionType.pause));
    await Future<void>.delayed(Duration.zero);
    expect(container.read(playerControllerProvider).isPlaying, isFalse);

    bridge.emitAction(
      const NativeMediaAction(
        NativeMediaActionType.seek,
        seekPosition: Duration(seconds: 42),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(container.read(playerControllerProvider).position, const Duration(seconds: 42));

    // Audio Focus duck lowers engine volume temporarily and restores cleanly.
    final originalVol = fakeEngine.volume;
    bridge.emitAction(
      const NativeMediaAction(NativeMediaActionType.duck, ducking: true),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fakeEngine.volume, lessThan(originalVol));

    bridge.emitAction(
      const NativeMediaAction(NativeMediaActionType.duck, ducking: false),
    );
    await Future<void>.delayed(Duration.zero);
    expect(fakeEngine.volume, closeTo(originalVol, 0.01));

    bridge.emitAction(const NativeMediaAction(NativeMediaActionType.stop));
    await Future<void>.delayed(Duration.zero);
    expect(bridge.stopCalls, greaterThanOrEqualTo(1));
  });

  testWidgets(
      'QuickTagEditorDialog COVER action updates cover art without changing title',
      (WidgetTester tester) async {
    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();
    final fakeLookup = _FakeMetadataLookup();
    final originalTrack = AudioTrack.fromFilePath(
      r'C:\Music\My Custom Artist - My Custom Title.flac',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioEngineProvider.overrideWithValue(fakeEngine),
          libraryRepositoryProvider.overrideWithValue(repo),
          metadataLookupProvider.overrideWithValue(fakeLookup),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: QuickTagEditorDialog(track: originalTrack),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Run catalog search.
    await tester.tap(find.text('SEARCH'));
    await tester.pumpAndSettle();

    expect(find.text('COVER'), findsOneWidget);
    expect(find.text('ALL'), findsOneWidget);

    // Tap COVER -> must NOT overwrite the song's title or artist!
    await tester.tap(find.text('COVER'));
    await tester.pumpAndSettle();

    expect(find.text('My Custom Title'), findsOneWidget);
    expect(find.text('My Custom Artist'), findsOneWidget);
    expect(find.textContaining('kept original title'), findsOneWidget);
  });

  test(
      'LAN Sync end-to-end: PIN auth, raw video block, lossless pull, lyrics & UTC LWW',
      () async {
    // Allow real loopback 127.0.0.1 HTTP traffic inside Flutter test runner.
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);

    final tempRoot = await Directory.systemTemp.createTemp('eval_lan_sync_');
    addTearDown(() async {
      if (tempRoot.existsSync()) {
        await tempRoot.delete(recursive: true);
      }
    });

    final hostAudioFile = File(p.join(tempRoot.path, '01 - Aqua.flac'));
    final audioBytes = List<int>.generate(2048, (i) => i % 251);
    await hostAudioFile.writeAsBytes(audioBytes, flush: true);

    final hostCoverFile = File(p.join(tempRoot.path, 'cover.jpg'));
    await hostCoverFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3], flush: true);

    final hostVideoFile = File(p.join(tempRoot.path, 'raw_concert.mp4'));
    await hostVideoFile.writeAsBytes([0, 0, 0, 24, 102, 116, 121, 112], flush: true);

    final hostRepo = SqliteLibraryRepository.inMemory();
    final clientSyncDir = Directory(p.join(tempRoot.path, 'client_synced'));
    final clientCoverDir = Directory(p.join(tempRoot.path, 'client_covers'));
    final clientRepo = SqliteLibraryRepository.inMemory(
      syncedAudioDir: clientSyncDir.path,
      coverCacheDir: clientCoverDir.path,
    );
    addTearDown(() async {
      await hostRepo.dispose();
      await clientRepo.dispose();
    });

    const t1 = 1700000001000;
    final hostTrack = AudioTrack(
      id: p.normalize(hostAudioFile.path),
      path: p.normalize(hostAudioFile.path),
      title: 'Aqua',
      artist: 'Ryuichi Sakamoto',
      album: 'Playing the Piano',
      extension: 'FLAC',
      duration: const Duration(minutes: 4, seconds: 20),
      coverArtPath: hostCoverFile.path,
      genre: 'Classical',
      isFavorite: false,
      updatedAtMs: t1,
    );
    final blockedVideoTrack = AudioTrack(
      id: p.normalize(hostVideoFile.path),
      path: p.normalize(hostVideoFile.path),
      title: 'Raw Concert Video',
      artist: 'Live',
      album: 'Downloads',
      extension: 'MP4',
      updatedAtMs: t1,
    );
    await hostRepo.upsertTracks([hostTrack, blockedVideoTrack]);
    await hostRepo.saveCachedLyrics(
      trackId: hostTrack.id,
      rawLrc: '[00:05.00] Gentle piano notes',
      sourceLabel: 'LRCLIB SYNCED',
      isSynced: true,
      offsetMs: 500,
      translatedLrc: '[00:05.00] Giai điệu dương cầm dịu nhẹ',
      updatedAtMs: t1,
    );
    await hostRepo.setSetting(kResumeTrackKeySetting, '01 - aqua.flac');
    await hostRepo.setSetting(kResumePositionMsSetting, '45000');
    await hostRepo.setSetting(kResumeUpdatedAtMsSetting, t1.toString());

    final server = LanSyncServer(repository: hostRepo);
    final client = LanSyncClient();
    addTearDown(() async {
      await server.stop();
      client.dispose();
    });

    final hostInfo = await server.start(
      port: 0,
      customPin: '654321',
      bindAddress: InternetAddress.loopbackIPv4,
    );
    final parsedTarget = LanSyncPairingTarget.tryParse(hostInfo.pairingUri);
    expect(parsedTarget, isNotNull);
    expect(parsedTarget!.pin, '654321');

    // Wrong PIN must be rejected with 401 -> FormatException.
    await expectLater(
      client.pingHost(
        LanSyncPairingTarget(
          host: '127.0.0.1',
          port: hostInfo.port,
          pin: '000000',
        ),
      ),
      throwsA(isA<FormatException>()),
    );

    // Valid Ping reports only transferable audio track (not the blocked .mp4).
    final ping = await client.pingHost(parsedTarget);
    expect(ping.trackCount, 1);
    expect(ping.lyricsCount, 1);

    // Run 1: Pull lossless FLAC + cover + synced lyrics + resume state.
    final summary1 = await client.syncWithHost(
      target: parsedTarget,
      repository: clientRepo,
      downloadAudioFiles: true,
    );
    expect(summary1.audioFilesDownloaded, 1);
    expect(summary1.coversDownloaded, 1);
    expect(summary1.lyricsSynced, 1);
    expect(summary1.blockedVideoCount, 1);
    expect(summary1.resumeApplied, isTrue);

    final clientTracks = await clientRepo.getAllTracks();
    expect(clientTracks.length, 1);
    expect(clientTracks.first.title, 'Aqua');
    expect(File(clientTracks.first.path).readAsBytesSync(), audioBytes);

    final clientLyric = await clientRepo.getCachedLyrics(clientTracks.first.id);
    expect(clientLyric?.offsetMs, 500);
    expect(clientLyric?.translatedLrc, contains('dương cầm'));

    // Run 2 (2-Way UTC LWW): Client edits title & favorites track with newer UTC timestamp.
    const t2 = 1700000099000;
    await clientRepo.upsertTracks([
      clientTracks.first.copyWith(
        title: 'Aqua (Remastered)',
        isFavorite: true,
        updatedAtMs: t2,
      ),
    ]);

    final summary2 = await client.syncWithHost(
      target: parsedTarget,
      repository: clientRepo,
      downloadAudioFiles: true,
    );
    expect(summary2.audioFilesDownloaded, 0); // deduplicated!
    expect(summary2.metadataPushedToHost, 1);

    final updatedHostTracks = await hostRepo.getAllTracks();
    final hostAqua =
        updatedHostTracks.firstWhere((t) => t.id == hostTrack.id);
    expect(hostAqua.title, 'Aqua (Remastered)');
    expect(hostAqua.isFavorite, isTrue);
  });

  testWidgets(
      'SYNC tab renders cleanly on Android Mobile (390px) without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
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
          platformCapabilitiesProvider.overrideWithValue(
            const PlatformCapabilities.androidMobile(),
          ),
        ],
        child: const EvalAudioApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SYNC'), findsOneWidget);
    await tester.ensureVisible(find.text('SYNC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SYNC'));
    await tester.pumpAndSettle();

    expect(find.text('LAN SYNC • WI-FI P2P'), findsOneWidget);
    expect(find.text('SYNC NOW (2-WAY)'), findsOneWidget);
  });

  testWidgets(
      'VinylSleeveDisc renders cover on sleeve + disc and slides half-open on play',
      (WidgetTester tester) async {
    final tempDir = Directory.systemTemp.createTempSync('eval_vinyl_');
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });
    // Minimal 1x1 valid PNG bytes so Image.file renders cleanly in widget tests.
    final pngFile = File(p.join(tempDir.path, 'cover.png'));
    pngFile.writeAsBytesSync(const [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
      0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: VinylSleeveDisc(
              isPlaying: false,
              coverPath: pngFile.path,
              badge: 'FLAC',
              isLossless: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Both the Album Sleeve AND the Vinyl Disc center label display the cover!
    expect(find.byType(Image), findsNWidgets(2));
    final pausedRect = tester.getRect(find.byType(Transform).first);

    // Switch to playing -> disc smoothly slides half-open to the right!
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: VinylSleeveDisc(
              isPlaying: true,
              coverPath: pngFile.path,
              badge: 'FLAC',
              isLossless: true,
              playbackRate: 1.5,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));

    final playingRect = tester.getRect(find.byType(Transform).first);
    expect(playingRect.left, greaterThan(pausedRect.left + 25));
  });

  test('Albums, Artists, Sort, Play Next, Queue Reorder, and Playlists work',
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
      const AudioTrack(
        id: 't1',
        path: r'C:\Music\Chopin\01.flac',
        title: 'Zeta Waltz',
        artist: 'Chopin',
        album: 'Nocturnes',
        extension: 'FLAC',
        trackNumber: 2,
      ),
      const AudioTrack(
        id: 't2',
        path: r'C:\Music\Chopin\02.flac',
        title: 'Alpha Prelude',
        artist: 'Chopin',
        album: 'Nocturnes',
        extension: 'FLAC',
        trackNumber: 1,
      ),
      const AudioTrack(
        id: 't3',
        path: r'C:\Music\Sakamoto\01.mp3',
        title: 'Merry Christmas',
        artist: 'Ryuichi Sakamoto',
        album: 'BTTB',
        extension: 'MP3',
        trackNumber: 1,
      ),
    ];
    await controller.loadTracks(tracks);

    final state = container.read(playerControllerProvider);
    expect(state.albums.length, 2);
    expect(state.artists.length, 2);
    final nocturnes = state.albums.firstWhere((a) => a.name == 'Nocturnes');
    expect(nocturnes.tracks.first.title, 'Alpha Prelude'); // track 1 before 2

    // Sort by Title A-Z
    controller.setSortMode(LibrarySortMode.titleAsc);
    expect(
      container.read(playerControllerProvider).filteredLibraryTracks.first.title,
      'Alpha Prelude',
    );

    // Play Next inserts track right after current (index 0 -> index 1)
    await controller.playNext(tracks[2]);
    expect(container.read(playerControllerProvider).queue[1].id, 't3');

    // Reorder queue cleanly
    await controller.reorderQueue(1, 3);
    expect(container.read(playerControllerProvider).queue.last.id, 't3');

    // Custom Playlist create + add track + remove track
    final pl = await controller.createPlaylist('Late Night');
    await controller.addTrackToPlaylist(pl.id, 't1');
    final sWithPl = container.read(playerControllerProvider);
    expect(sWithPl.playlists.length, 1);
    expect(sWithPl.resolvePlaylistTracks(sWithPl.playlists.first).length, 1);

    await controller.removeTrackFromLibrary('t3');
    expect(container.read(playerControllerProvider).libraryTracks.length, 2);
  });

  testWidgets(
      'Adaptive Sidebar opens Albums Grid, Artists, Playlists & shows Mini-Player',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();
    await repo.upsertTracks(const [
      AudioTrack(
        id: 'a1',
        path: r'C:\Music\AlbumA\01.flac',
        title: 'Energy Flow',
        artist: 'Ryuichi Sakamoto',
        album: 'BTTB',
        extension: 'FLAC',
      ),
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

    // Navigate to ALBUMS via Desktop Left Sidebar
    await tester.tap(find.text('ALBUMS'));
    await tester.pumpAndSettle();
    expect(find.text('ALBUMS (1)'), findsOneWidget);
    expect(find.text('BTTB'), findsOneWidget);

    // Navigate to ARTISTS
    await tester.tap(find.text('ARTISTS'));
    await tester.pumpAndSettle();
    expect(find.text('ARTISTS (1)'), findsOneWidget);
    expect(find.text('Ryuichi Sakamoto'), findsOneWidget);

    // Navigate to PLAYLISTS
    await tester.tap(find.text('PLAYLISTS'));
    await tester.pumpAndSettle();
    expect(find.text('NEW PLAYLIST'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
  });

  test(
      'Album editing: assign songs to Album, rename Album & remove without altering titles',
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
    await controller.loadTracks(const [
      AudioTrack(
        id: 's1',
        path: r'C:\Music\01.flac',
        title: 'Song Alpha',
        artist: 'Artist One',
        album: 'Single / Local',
        extension: 'FLAC',
      ),
      AudioTrack(
        id: 's2',
        path: r'C:\Music\02.flac',
        title: 'Song Beta',
        artist: 'Artist One',
        album: 'Downloads',
        extension: 'FLAC',
      ),
    ]);

    // Group both songs into a new Album "Midnight Sessions".
    await controller.assignTracksToAlbum(
      trackIds: const ['s1', 's2'],
      albumName: 'Midnight Sessions',
    );
    var state = container.read(playerControllerProvider);
    expect(state.albums.length, 1);
    expect(state.albums.first.name, 'Midnight Sessions');
    expect(state.albums.first.tracks.length, 2);
    // Song titles must remain 100% untouched.
    expect(state.libraryTracks.map((t) => t.title), containsAll(['Song Alpha', 'Song Beta']));

    // Rename Album & apply cover across all tracks.
    await controller.updateAlbumDetails(
      album: state.albums.first,
      newAlbumName: 'Midnight Deluxe',
      newCoverArtPath: r'C:\Covers\deluxe.jpg',
      coverChanged: true,
    );
    state = container.read(playerControllerProvider);
    expect(state.albums.first.name, 'Midnight Deluxe');
    expect(state.albums.first.coverArtPath, r'C:\Covers\deluxe.jpg');
    expect(state.libraryTracks.every((t) => t.album == 'Midnight Deluxe'), isTrue);

    // Remove Song Beta from Album -> moves back to Single / Local (not deleted!).
    final songBeta = state.libraryTracks.firstWhere((t) => t.id == 's2');
    await controller.removeTrackFromAlbum(songBeta);
    state = container.read(playerControllerProvider);
    expect(state.libraryTracks.length, 2);
    expect(
      state.libraryTracks.firstWhere((t) => t.id == 's2').album,
      'Single / Local',
    );
  });

  test(
      'Path normalization strips Win32 \\\\?\\ prefix and search supports Vietnamese + multi-word',
      () {
    final cleaned = AudioTrack.normalizeLocalPath(
      r'\\?\C:\Users\hieu nguyen\Downloads\Golden Hour.flac',
    );
    expect(cleaned, r'C:\Users\hieu nguyen\Downloads\Golden Hour.flac');
    expect(cleaned.startsWith(r'\\?\'), isFalse);

    final trackFromWin32 = AudioTrack.fromFilePath(
      r'\\?\C:\Users\hieu nguyen\Downloads\Golden Hour.flac',
    );
    expect(trackFromWin32.path, r'C:\Users\hieu nguyen\Downloads\Golden Hour.flac');
    expect(trackFromWin32.matchesQuery('golden hour'), isTrue);
    expect(trackFromWin32.matchesQuery('golden flac'), isTrue);

    final vietTrack = const AudioTrack(
      id: 'vn1',
      path: r'C:\Music\Trịnh Công Sơn - Người Ấy.flac',
      title: 'Người Ấy Đã Xa',
      artist: 'Trịnh Công Sơn',
      album: 'Tuyển Tập Nhạc Trịnh',
      extension: 'FLAC',
    );
    expect(vietTrack.matchesQuery('nguoi ay'), isTrue);
    expect(vietTrack.matchesQuery('trinh xa'), isTrue);
    expect(vietTrack.matchesQuery('chopin'), isFalse);
  });

  testWidgets('Clear Library button asks confirmation instead of wiping instantly',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();
    await repo.upsertTracks(const [
      AudioTrack(
        id: 'keep1',
        path: r'C:\Music\Golden Hour.flac',
        title: 'Golden Hour',
        artist: 'JVKE',
        album: 'Singles',
        extension: 'FLAC',
      ),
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

    expect(find.text('Golden Hour'), findsOneWidget);

    // Tap the trash icon -> must open CLEAR LIBRARY? confirmation, NOT delete!
    await tester.tap(find.byTooltip('Clear saved library'));
    await tester.pumpAndSettle();
    expect(find.text('CLEAR LIBRARY?'), findsOneWidget);

    // Cancel keeps the track safely intact!
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Golden Hour'), findsOneWidget);
  });

  test(
      'CoverColorExtractor extracts vibrant primary/secondary hues and Ambient Glow toggle persists',
      () async {
    // 16 pixels: 10 vibrant electric blue + 6 warm amber -> primary blue, secondary warm
    final bytes = Uint8List(16 * 4);
    for (var i = 0; i < 10; i++) {
      bytes[i * 4] = 28;
      bytes[i * 4 + 1] = 140;
      bytes[i * 4 + 2] = 245;
      bytes[i * 4 + 3] = 255;
    }
    for (var i = 10; i < 16; i++) {
      bytes[i * 4] = 245;
      bytes[i * 4 + 1] = 155;
      bytes[i * 4 + 2] = 28;
      bytes[i * 4 + 3] = 255;
    }

    final palette = CoverColorExtractor.extractFromRgbaBytes(
      bytes,
      isLossless: false,
    );
    expect(palette, isNot(AmbientPalette.fallbackRed));
    final primaryHue = HSLColor.fromColor(palette.primary).hue;
    final secondaryHue = HSLColor.fromColor(palette.secondary).hue;
    expect(primaryHue, inInclusiveRange(180, 240));
    expect(secondaryHue, inInclusiveRange(15, 65));

    // Pure black pixels fall back cleanly to Nothing OS / Hi-Res signature palette.
    final blackBytes = Uint8List(16 * 4);
    for (var i = 0; i < 16; i++) {
      blackBytes[i * 4 + 3] = 255;
    }
    final fallback = CoverColorExtractor.extractFromRgbaBytes(
      blackBytes,
      isLossless: true,
    );
    expect(fallback, AmbientPalette.fallbackGold);

    // Ambient Glow toggle persists to SQLite settings.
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
    expect(container.read(playerControllerProvider).ambientGlowEnabled, isTrue);
    await controller.toggleAmbientGlow();
    expect(
      container.read(playerControllerProvider).ambientGlowEnabled,
      isFalse,
    );
    expect(await repo.getSetting('ambient_glow_enabled'), 'false');
  });

  testWidgets(
      'Fullscreen Immersive Lyrics opens cleanly on Desktop (1280px) & Mobile (390px) with Ambient Glow toggle',
      (WidgetTester tester) async {
    const track = AudioTrack(
      id: 'fs_1',
      path: r'C:\Music\Golden Hour.flac',
      title: 'Golden Hour',
      artist: 'JVKE',
      album: 'This Is What ____ Feels Like',
      extension: 'FLAC',
    );
    final repo = InMemoryLibraryRepository();
    await repo.upsertTracks(const [track]);
    await repo.saveCachedLyrics(
      trackId: 'fs_1',
      sourceLabel: 'LRCLIB',
      isSynced: true,
      isInstrumental: false,
      rawLrc:
          '[00:00.00]It was just two lovers\n[00:04.50]Sittin\' in the car, listening to Blonde',
      updatedAtMs: 1700000000000,
    );

    // Desktop pass (1280x800)
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeEngine = FakeAudioEngine();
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

    // Verify Ambient Glow sidebar toggle works on Desktop
    expect(find.text('AMBIENT: ON'), findsOneWidget);
    await tester.tap(find.text('AMBIENT: ON'));
    await tester.pumpAndSettle();
    expect(find.text('AMBIENT: OFF'), findsOneWidget);
    await tester.tap(find.text('AMBIENT: OFF'));
    await tester.pumpAndSettle();

    // Start playing "Golden Hour" so currentTrack is active
    await tester.tap(find.text('Golden Hour').first);
    await tester.pump(const Duration(milliseconds: 400));

    // Open Fullscreen Immersive Lyrics from Now Playing card
    await tester.tap(find.byTooltip('Fullscreen Immersive Lyrics').first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(FullscreenLyricsScreen), findsOneWidget);
    expect(find.text('IMMERSIVE LYRICS'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(FullscreenLyricsScreen),
        matching: find.text('It was just two lovers'),
      ),
      findsOneWidget,
    );
    expect(find.text('GLOW'), findsOneWidget);

    // Toggle GLOW -> FLAT inside Fullscreen Lyrics
    await tester.tap(find.text('GLOW'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('FLAT'), findsOneWidget);

    // Close Fullscreen Lyrics
    await tester.tap(find.text('EXIT (ESC)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(FullscreenLyricsScreen), findsNothing);

    // Mobile pass (390x844) — verify zero layout overflow
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Fullscreen Immersive Lyrics').first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(FullscreenLyricsScreen), findsOneWidget);
    expect(find.text('IMMERSIVE LYRICS'), findsOneWidget);
    expect(find.text('It was just two lovers'), findsOneWidget);
  });

  test(
      'Settings DSP (10-band EQ af graph, Mono, Gapless, Device, Sleep) & JSON Backup round-trip work',
      () async {
    // 1. Verify deterministic libmpv EQ filter graph output.
    expect(
      MediaKitAudioEngine.buildEqualizerAfGraph(
        enabled: false,
        bandsDb: const [5, 4, 0, 0, 0, 0, 0, 0, 0, 0],
      ),
      isEmpty,
    );
    final afGraph = MediaKitAudioEngine.buildEqualizerAfGraph(
      enabled: true,
      bandsDb: const [5.5, 0, 0, 0, 0, 3.0, 0, 0, 0, -2.0],
    );
    expect(afGraph, startsWith('lavfi=['));
    expect(afGraph, contains('equalizer=f=31:t=q:w=1.41:g=5.5'));
    expect(afGraph, contains('equalizer=f=1000:t=q:w=1.41:g=3.0'));
    expect(afGraph, contains('equalizer=f=16000:t=q:w=1.41:g=-2.0'));

    // 2. Verify PlayerController settings, Sleep Timer & JSON backup round-trip.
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
    await controller.applyEqPreset('bass_boost');
    await controller.setMonoAudio(true);
    await controller.setGaplessPlayback(false);
    await controller.setCrossfadeSeconds(9);
    await controller.setThemeSurfaceMode(EvalThemeSurfaceMode.oledBlack);
    await controller.setAlbumArtStyle(EvalAlbumArtStyle.staticCover);
    await controller.setLyricsFontScale(1.25);
    await controller.selectAudioDevice(
      const EvalAudioDevice(name: 'wasapi/dac', description: 'FiiO K7 USB DAC'),
    );
    controller.setSleepTimerEndOfTrack();
    final pl = await controller.createPlaylist('Audiophile Chill');

    var s = container.read(playerControllerProvider);
    expect(fakeEngine.eqEnabled, isTrue);
    expect(fakeEngine.monoAudio, isTrue);
    expect(fakeEngine.gaplessPlayback, isFalse);
    expect(fakeEngine.crossfadeSeconds, 9);
    expect(fakeEngine.selectedDevice.name, 'wasapi/dac');
    expect(s.isSleepTimerActive, isTrue);
    expect(s.themeSurfaceMode, EvalThemeSurfaceMode.oledBlack);
    expect(s.ambientGlowEnabled, isFalse);

    final backupJson = controller.exportBackupJson();
    expect(backupJson, contains('evalaudio_backup_v2'));
    expect(backupJson, contains('"schema_version": 2'));
    expect(backupJson, contains(pl.name));

    // Reset all settings to factory defaults, then import backup back.
    await controller.resetAllSettings();
    s = container.read(playerControllerProvider);
    expect(s.eqEnabled, isFalse);
    expect(s.monoAudio, isFalse);
    expect(s.gaplessPlayback, isTrue);
    expect(s.crossfadeSeconds, 0);
    expect(s.themeSurfaceMode, EvalThemeSurfaceMode.ambientBlur);

    await controller.importBackupJson(backupJson);
    s = container.read(playerControllerProvider);
    expect(s.eqEnabled, isTrue);
    expect(s.eqPresetId, 'bass_boost');
    expect(s.monoAudio, isTrue);
    expect(s.crossfadeSeconds, 9);
    expect(s.themeSurfaceMode, EvalThemeSurfaceMode.oledBlack);
    expect(s.albumArtStyle, EvalAlbumArtStyle.staticCover);
    expect(s.lyricsFontScale, 1.25);
  });

  testWidgets(
      'Adaptive Settings renders 2-pane Master-Detail on Desktop (1280px) & Stack Nav on Android Mobile (390px)',
      (WidgetTester tester) async {
    final fakeEngine = FakeAudioEngine();
    final repo = InMemoryLibraryRepository();

    // 1. Desktop 2-pane Master-Detail (1280x800)
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          audioEngineProvider.overrideWithValue(fakeEngine),
          libraryRepositoryProvider.overrideWithValue(repo),
          platformCapabilitiesProvider.overrideWithValue(
            const PlatformCapabilities(
              isAndroid: false,
              isWindows: true,
              supportsWasapiExclusive: true,
              supportsLocalFfmpegSplit: true,
              supportsDragAndDrop: true,
              supportsHaptics: false,
              platformBadge: 'WINDOWS // BENTO GRID',
            ),
          ),
        ],
        child: const EvalAudioApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('SETTINGS'));
    await tester.pumpAndSettle();

    // Both left root categories AND right Audio detail pane visible at once!
    expect(find.text('Audio & Playback'), findsOneWidget);
    expect(find.text('Appearance & UI'), findsOneWidget);
    expect(find.text('WASAPI Exclusive Mode (Bit-Perfect)'), findsOneWidget);
    expect(find.text('10-Band Graphic Equalizer'), findsOneWidget);

    // Switch right pane to Appearance & UI -> OLED BLACK
    await tester.tap(find.text('Appearance & UI'));
    await tester.pumpAndSettle();
    expect(find.text('OLED BLACK'), findsOneWidget);
    await tester.tap(find.text('OLED BLACK'));
    await tester.pumpAndSettle();

    // Switch right pane to About & Diagnostics
    await tester.tap(find.text('About & Diagnostics'));
    await tester.pumpAndSettle();
    expect(find.text('LIVE AUDIO ENGINE DIAGNOSTICS'), findsOneWidget);

    // 2. Android Mobile Stack Navigation (390x844)
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('mobile_settings_scope'),
        overrides: [
          audioEngineProvider.overrideWithValue(fakeEngine),
          libraryRepositoryProvider.overrideWithValue(repo),
          platformCapabilitiesProvider.overrideWithValue(
            const PlatformCapabilities.androidMobile(),
          ),
          platformMediaBridgeProvider.overrideWithValue(
            NoopPlatformMediaBridge(),
          ),
        ],
        child: const EvalAudioApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    // Root stack screen shows 6 categories (detail not pushed yet)
    expect(find.text('Audio & Playback'), findsOneWidget);
    expect(find.text('Sync & Devices'), findsOneWidget);
    expect(find.text('WASAPI Exclusive Mode (Bit-Perfect)'), findsNothing);

    // Tap Audio & Playback -> pushes detail sub-page with BACK button & hides WASAPI
    await tester.tap(find.text('Audio & Playback'));
    await tester.pumpAndSettle();
    expect(find.text('BACK'), findsOneWidget);
    expect(find.text('WASAPI Exclusive Mode (Bit-Perfect)'), findsNothing);
    expect(find.text('Android Audio Pipeline & Bluetooth'), findsOneWidget);

    // Tap BACK -> returns to root 6-item list, then push Sync & Devices
    await tester.tap(find.text('BACK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync & Devices'));
    await tester.pumpAndSettle();
    expect(find.text('Wi-Fi Only Sync & Cover Downloads'), findsOneWidget);
    expect(find.text('Background Playback Protection'), findsOneWidget);
  });

  test(
      'Split Studio -> Lyrics fixes: zero-based PTS args, placeholder guard, album-safe instrumental check & cache clear on tag edit',
      () async {
    // 1. FFmpeg cut args always reset timestamps to 00:00 + faststart for M4A.
    final args = FfmpegSplitterService.buildCutArgs(
      sourcePath: r'C:\Videos\Mix.mp4',
      outputPath: r'C:\Videos\Mix\02 - Golden Hour.m4a',
      start: const Duration(minutes: 4, seconds: 15),
      duration: const Duration(minutes: 3, seconds: 29),
      extension: 'm4a',
      canStreamCopy: true,
      title: 'Golden Hour',
      artist: 'JVKE',
      album: 'Late Night Piano Beat Mix',
      trackNumber: 2,
      totalTracks: 5,
    );
    expect(args, containsAllInOrder(['-avoid_negative_ts', 'make_zero']));
    expect(args, contains('-start_at_zero'));
    expect(args, containsAllInOrder(['-movflags', '+faststart']));

    // 2. Placeholder titles ("Track 01") never auto-fetch garbage lyrics.
    expect(LyricsService.isPlaceholderTitle('Track 01'), isTrue);
    expect(LyricsService.isPlaceholderTitle('Chapter 3'), isTrue);
    expect(LyricsService.isPlaceholderTitle('Golden Hour'), isFalse);

    // 3. Compilation video album names containing "Piano / Beat" do NOT falsely
    // flag vocal split tracks as Instrumental!
    const splitVocalTrack = AudioTrack(
      id: 'split_1',
      path: r'C:\Videos\Mix\01 - JVKE - Golden Hour.m4a',
      title: '01 - JVKE - Golden Hour (Official MV)',
      artist: 'Unknown Artist',
      album: 'Chill Piano Beat Vocal Mix',
      extension: 'M4A',
    );
    expect(InstrumentalDetector.isLikelyInstrumental(splitVocalTrack), isFalse);

    final pair = LyricsService.extractCleanQueryPair(splitVocalTrack);
    expect(pair.artist, 'JVKE');
    expect(pair.title, 'Golden Hour');
    expect(pair.hasKnownArtist, isTrue);

    // 4. Editing Track Title/Artist clears stale cached lyrics in SQLite!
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
    const placeholderTrack = AudioTrack(
      id: 'split_placeholder',
      path: r'C:\Videos\Mix\01 - Track 01.m4a',
      title: 'Track 01',
      artist: 'Unknown Artist',
      album: 'Mix',
      extension: 'M4A',
    );
    await controller.loadTracks(const [placeholderTrack]);
    await repo.saveCachedLyrics(
      trackId: 'split_placeholder',
      rawLrc: '[00:00.00]Wrong stale lyrics',
      sourceLabel: 'LRCLIB',
      isSynced: true,
    );
    expect(await repo.getCachedLyrics('split_placeholder'), isNotNull);

    await controller.updateTrackMetadata(
      placeholderTrack.copyWith(title: 'Golden Hour', artist: 'JVKE'),
    );
    expect(await repo.getCachedLyrics('split_placeholder'), isNull);

    // 5. MV intro offset (4:07 MV vs 3:52 studio = 15s intro) aligns in 1 tap!
    final lyricsSvc = LyricsService(repository: repo);
    addTearDown(lyricsSvc.dispose);
    final studioLyrics = LrcParser.parse(
      '[00:05.00]First line\n[00:12.00]Second line',
      sourceLabel: 'LRCLIB SYNCED',
    );
    final aligned = await lyricsSvc.alignLineToPosition(
      trackId: 'mv_track',
      current: studioLyrics,
      line: studioLyrics.lines.first,
      position: const Duration(seconds: 20), // 15s MV intro!
    );
    expect(aligned.offsetMs, -15000);
    expect(aligned.activeLineIndexAt(const Duration(seconds: 10)), -1);
    expect(aligned.activeLineIndexAt(const Duration(seconds: 20)), 0);
    expect(aligned.activeLineIndexAt(const Duration(seconds: 27)), 1);

    // 6. Cross-provider duration match prefers closer MV version (4:07 vs 3:52).
    final studioMatch = (
      lyrics: LrcParser.parse('[00:05.00]Studio', sourceLabel: 'LRCLIB SYNCED'),
      durationSec: 232, // 3:52
    );
    final mvMatch = (
      lyrics: LrcParser.parse('[00:20.00]MV', sourceLabel: 'NETEASE SYNCED'),
      durationSec: 247, // 4:07
    );
    final chosen = LyricsService.pickBestCrossProviderMatch(
      lrclib: studioMatch,
      netease: mvMatch,
      targetDurationSec: 247,
    );
    expect(chosen?.lyrics.sourceLabel, 'NETEASE SYNCED');

    // 7. FFmpeg leading-silence auto-aligner detects silent MV intro but ignores outro.
    const introStderr = '''
[silencedetect @ 000] silence_start: 0
[silencedetect @ 000] silence_end: 14.5 | silence_duration: 14.5
''';
    final introSec = AutoLyricsAligner.parseLeadingSilenceEndSeconds(introStderr);
    expect(introSec, closeTo(14.5, 0.01));
    expect(
      AutoLyricsAligner.computeSafeIntroOffsetMs(
        leadingSilenceSec: introSec,
        durationDeltaSec: 15,
      ),
      -14500,
    );

    const outroOnlyStderr = '''
[silencedetect @ 000] silence_start: 232.0
[silencedetect @ 000] silence_end: 247.0 | silence_duration: 15.0
''';
    expect(
      AutoLyricsAligner.parseLeadingSilenceEndSeconds(outroOnlyStderr),
      0.0,
    );
  });

  test(
      '3 Settings Rules: dual physical JSON files, per-branch UTC LAN Sync merge & schema_version v1->v2 migration',
      () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);

    final tmpRoot = Directory.systemTemp.createTempSync('eval_settings_rules_');
    addTearDown(() {
      if (tmpRoot.existsSync()) tmpRoot.deleteSync(recursive: true);
    });

    final hostDir = p.join(tmpRoot.path, 'windows_host');
    final clientDir = p.join(tmpRoot.path, 'android_client');
    final hostStore = JsonFileSettingsStore(directoryPath: hostDir);
    final clientStore = JsonFileSettingsStore(directoryPath: clientDir);

    // Rule 3: Write a legacy v1 flat JSON file on disk -> loadShared auto-migrates to v2!
    Directory(hostDir).createSync(recursive: true);
    File(p.join(hostDir, JsonFileSettingsStore.kSharedFileName))
        .writeAsStringSync('''
{
  "schema_version": 1,
  "updated_at": "2026-12-22T07:00:00.000Z",
  "eqEnabled": true,
  "eqPresetId": "bass_boost",
  "eqBandsDb": [5.5, 4.5, 3.0, 1.0, 0.0, 0.0, 0.5, 1.0, 1.5, 1.0],
  "themeSurfaceMode": "ambientBlur"
}
''');
    final migratedHostShared = await hostStore.loadShared();
    expect(migratedHostShared.schemaVersion, kCurrentSettingsSchemaVersion);
    expect(migratedHostShared.dsp.eqEnabled, isTrue);
    expect(migratedHostShared.dsp.eqPresetId, 'bass_boost');
    expect(migratedHostShared.lyrics.lyricsAlignment, EvalLyricsAlignment.auto);

    // Rule 1: Host has Windows-local WASAPI Exclusive ON; Client has Android-local Haptics OFF + OLED Black at T2.
    final t1 = DateTime.utc(2026, 12, 22, 7, 10, 0);
    final t2 = DateTime.utc(2026, 12, 22, 7, 20, 0);

    await hostStore.saveShared(
      migratedHostShared.copyWith(
        dsp: migratedHostShared.dsp.copyWith(
          updatedAtUtc: t2, // Windows edited EQ later!
          eqEnabled: true,
          eqPresetId: 'studio',
        ),
        appearance: migratedHostShared.appearance.copyWith(
          updatedAtUtc: t1,
          themeSurfaceMode: EvalThemeSurfaceMode.ambientBlur,
        ),
      ),
    );
    await hostStore.saveLocal(
      LocalSettingsDoc(
        updatedAtUtc: t2,
        exclusiveAudio: true,
        selectedAudioDeviceName: 'wasapi/fiio_k7',
      ),
    );

    await clientStore.saveShared(
      SharedSettingsDoc.defaults().copyWith(
        dsp: SharedDspSettings(updatedAtUtc: t1, eqEnabled: false),
        appearance: SharedAppearanceSettings(
          updatedAtUtc: t2, // Android edited Appearance later!
          themeSurfaceMode: EvalThemeSurfaceMode.oledBlack,
          albumArtStyle: EvalAlbumArtStyle.staticCover,
        ),
      ),
    );
    await clientStore.saveLocal(
      LocalSettingsDoc(
        updatedAtUtc: t2,
        exclusiveAudio: false,
        hapticsEnabled: false,
      ),
    );

    // Verify 2 distinct physical files exist on disk!
    expect(File(p.join(hostDir, 'shared_settings.json')).existsSync(), isTrue);
    expect(File(p.join(hostDir, 'local_settings.json')).existsSync(), isTrue);

    // Rule 2: 2-Way LAN Sync merges per-branch UTC -> BOTH devices get Windows EQ + Android OLED Black,
    // while keeping local hardware settings (WASAPI / Haptics) 100% isolated!
    final hostRepo = InMemoryLibraryRepository();
    final clientRepo = InMemoryLibraryRepository();
    final server = LanSyncServer(
      repository: hostRepo,
      settingsStore: hostStore,
    );
    final client = LanSyncClient();
    addTearDown(() async {
      await server.stop();
      client.dispose();
    });

    final info = await server.start(
      port: 0,
      customPin: '112233',
      bindAddress: InternetAddress.loopbackIPv4,
    );
    final target = LanSyncPairingTarget.tryParse(info.pairingUri)!;

    final summary = await client.syncWithHost(
      target: target,
      repository: clientRepo,
      settingsStore: clientStore,
      downloadAudioFiles: false,
    );
    expect(summary.settingsBranchesMerged, greaterThanOrEqualTo(2));

    final hostSharedAfter = await hostStore.loadShared();
    final clientSharedAfter = await clientStore.loadShared();
    final hostLocalAfter = await hostStore.loadLocal();
    final clientLocalAfter = await clientStore.loadLocal();

    // Both devices now have Windows EQ ('studio') AND Android Appearance ('oledBlack' + 'staticCover')!
    expect(hostSharedAfter.dsp.eqPresetId, 'studio');
    expect(hostSharedAfter.appearance.themeSurfaceMode,
        EvalThemeSurfaceMode.oledBlack);
    expect(clientSharedAfter.dsp.eqPresetId, 'studio');
    expect(clientSharedAfter.appearance.themeSurfaceMode,
        EvalThemeSurfaceMode.oledBlack);

    // Local hardware settings remain 100% untouched on each device!
    expect(hostLocalAfter.exclusiveAudio, isTrue);
    expect(hostLocalAfter.selectedAudioDeviceName, 'wasapi/fiio_k7');
    expect(clientLocalAfter.exclusiveAudio, isFalse);
    expect(clientLocalAfter.hapticsEnabled, isFalse);
  });
}

class _FakeMetadataLookup extends MetadataLookupService {
  @override
  Future<List<MetadataSuggestion>> searchSuggestions(
    String query, {
    int limit = 8,
  }) async {
    return const [
      MetadataSuggestion(
        title: 'Different Catalog Title',
        artist: 'Different Catalog Artist',
        album: 'Different Album',
        genre: 'Pop',
        artworkUrl: 'https://example.com/cover.jpg',
      ),
    ];
  }

  @override
  Future<String?> downloadCoverArt(String imageUrl, String cacheDirPath) async {
    return null;
  }
}

class _FakeFfmpegSplitter extends FfmpegSplitterService {
  @override
  Future<FfmpegStatus> checkAvailability() async {
    return const FfmpegStatus(
      available: true,
      ffmpegPath: 'ffmpeg',
      ffprobePath: 'ffprobe',
      versionLine: 'ffmpeg version 7.1',
    );
  }
}
