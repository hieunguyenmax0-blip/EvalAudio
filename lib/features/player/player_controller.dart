import 'dart:async';

import 'package:eval_audio/core/audio/audio_engine.dart';
import 'package:eval_audio/core/audio/media_kit_audio_engine.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/library/local_scanner.dart';
import 'package:eval_audio/features/player/player_state.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Provides the active [AudioEngineService]. Override in tests with a fake.
final audioEngineProvider = Provider<AudioEngineService>((ref) {
  final engine = MediaKitAudioEngine();
  ref.onDispose(() {
    unawaited(engine.dispose());
  });
  return engine;
});

final localScannerProvider = Provider<LocalAudioScanner>((ref) {
  return const LocalAudioScanner();
});

final playerControllerProvider =
    NotifierProvider<PlayerController, EvalPlayerState>(PlayerController.new);

/// Mediates between the [AudioEngineService] core and EvalAudio's Bento UI.
class PlayerController extends Notifier<EvalPlayerState> {
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  AudioEngineService get _engine => ref.read(audioEngineProvider);
  LocalAudioScanner get _scanner => ref.read(localScannerProvider);

  @override
  EvalPlayerState build() {
    _cancelSubscriptions();
    _bindEngineStreams();
    ref.onDispose(_cancelSubscriptions);
    return const EvalPlayerState();
  }

  void _bindEngineStreams() {
    _subscriptions.add(
      _engine.playingStream.listen((playing) {
        state = state.copyWith(isPlaying: playing);
      }),
    );

    _subscriptions.add(
      _engine.positionStream.listen((pos) {
        state = state.copyWith(position: pos);
      }),
    );

    _subscriptions.add(
      _engine.durationStream.listen((dur) {
        state = state.copyWith(duration: dur);
      }),
    );

    _subscriptions.add(
      _engine.volumeStream.listen((vol) {
        state = state.copyWith(volume: vol);
      }),
    );

    _subscriptions.add(
      _engine.currentIndexStream.listen((idx) {
        if (idx >= 0 && idx < state.queue.length) {
          state = state.copyWith(currentIndex: idx);
        }
      }),
    );

    _subscriptions.add(
      _engine.techSpecsStream.listen((specs) {
        state = state.copyWith(techSpecs: specs);
      }),
    );

    _subscriptions.add(
      _engine.errorStream.listen((error) {
        if (error.trim().isNotEmpty) {
          state = state.copyWith(lastError: error);
        }
      }),
    );
  }

  void _cancelSubscriptions() {
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
  }

  Future<void> loadTracks(
    List<AudioTrack> tracks, {
    int initialIndex = 0,
  }) async {
    if (tracks.isEmpty) return;

    final safeIndex = initialIndex.clamp(0, tracks.length - 1);
    state = state.copyWith(
      queue: List.unmodifiable(tracks),
      currentIndex: safeIndex,
      position: Duration.zero,
      techSpecs: AudioTechSpecs(codec: tracks[safeIndex].extension),
      clearError: true,
    );

    await _engine.setQueue(tracks, initialIndex: safeIndex);
  }

  Future<void> pickLocalFiles() async {
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Select Lossless / Audio Files',
        type: FileType.custom,
        allowedExtensions: kSupportedAudioExtensions,
      );
      if (files.isEmpty) return;

      final tracks = files
          .where((f) => f.path != null && f.path!.isNotEmpty)
          .map((f) => AudioTrack.fromFilePath(f.path!))
          .toList(growable: false);

      await loadTracks(tracks, initialIndex: 0);
    } catch (e) {
      state = state.copyWith(lastError: 'Unable to open audio files: $e');
    }
  }

  Future<void> pickMusicFolder() async {
    try {
      final uri = await FilePicker.pickDirectory(
        dialogTitle: 'Select Music Folder',
      );
      if (uri == null) return;

      state = state.copyWith(isScanning: true, clearError: true);
      final folderPath = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
      final scanned = await _scanner.scanDirectory(folderPath);
      state = state.copyWith(isScanning: false);

      if (scanned.isEmpty) {
        state = state.copyWith(
          lastError: 'No supported audio files found in selected folder.',
        );
        return;
      }

      await loadTracks(scanned, initialIndex: 0);
    } catch (e) {
      state = state.copyWith(
        isScanning: false,
        lastError: 'Folder scan failed: $e',
      );
    }
  }

  Future<void> playOrPause() async {
    if (!state.hasTrack) return;
    await _engine.playOrPause();
  }

  Future<void> stop() async {
    await _engine.stop();
    state = state.copyWith(
      isPlaying: false,
      position: Duration.zero,
    );
  }

  Future<void> seek(Duration position) async {
    if (!state.hasTrack) return;
    state = state.copyWith(position: position);
    await _engine.seek(position);
  }

  Future<void> next() async {
    if (state.queue.isEmpty) return;
    await _engine.next();
  }

  Future<void> previous() async {
    if (state.queue.isEmpty) return;
    await _engine.previous();
  }

  Future<void> playIndex(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    state = state.copyWith(
      currentIndex: index,
      techSpecs: AudioTechSpecs(codec: state.queue[index].extension),
      clearError: true,
    );
    await _engine.jumpToIndex(index);
    await _engine.play();
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    state = state.copyWith(volume: clamped);
    await _engine.setVolume(clamped);
  }

  Future<void> toggleShuffle() async {
    final nextValue = !state.isShuffle;
    state = state.copyWith(isShuffle: nextValue);
    await _engine.setShuffle(nextValue);
  }

  Future<void> cycleLoopMode() async {
    final nextMode = switch (state.loopMode) {
      EvalLoopMode.off => EvalLoopMode.all,
      EvalLoopMode.all => EvalLoopMode.one,
      EvalLoopMode.one => EvalLoopMode.off,
    };
    state = state.copyWith(loopMode: nextMode);
    await _engine.setLoopMode(nextMode);
  }

  void dismissError() {
    state = state.copyWith(clearError: true);
  }
}
