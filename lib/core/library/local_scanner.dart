import 'dart:io';
import 'dart:isolate';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/metadata/metadata_extractor.dart';
import 'package:path/path.dart' as p;

/// Supported audio formats for EvalAudio (Lossless / Hi-Res + Lossy).
const List<String> kSupportedAudioExtensions = [
  'flac',
  'wav',
  'alac',
  'aiff',
  'aif',
  'opus',
  'm4a',
  'mp3',
  'ogg',
  'aac',
  'dsf',
  'dff',
];

const Set<String> _kSupportedAudioExtensionSet = {
  'flac',
  'wav',
  'alac',
  'aiff',
  'aif',
  'opus',
  'm4a',
  'mp3',
  'ogg',
  'aac',
  'dsf',
  'dff',
};

/// Result of a background library scan including timing metrics for telemetry.
class LibraryScanResult {
  const LibraryScanResult({
    required this.tracks,
    required this.elapsedMs,
  });

  final List<AudioTrack> tracks;
  final int elapsedMs;
}

/// Multi-threaded local filesystem audio scanner powered by [Isolate.run].
class LocalAudioScanner {
  const LocalAudioScanner();

  bool isSupportedAudioFile(String filePath) {
    final ext = p.extension(filePath).replaceFirst('.', '').toLowerCase();
    return _kSupportedAudioExtensionSet.contains(ext);
  }

  /// Scans [directoryPath] recursively inside a background Dart [Isolate]
  /// so tag & cover art extraction never blocks the 60fps Bento UI.
  Future<LibraryScanResult> scanDirectoryInIsolate(
    String directoryPath, {
    String? coverCacheDir,
  }) {
    return Isolate.run(
      () => _scanDirectorySync(directoryPath, coverCacheDir: coverCacheDir),
    );
  }

  /// Extracts metadata & cover art for explicit [filePaths] inside a background
  /// Dart [Isolate].
  Future<LibraryScanResult> scanFilesInIsolate(
    List<String> filePaths, {
    String? coverCacheDir,
  }) {
    final pathsCopy = List<String>.from(filePaths);
    return Isolate.run(
      () => _scanFilesSync(pathsCopy, coverCacheDir: coverCacheDir),
    );
  }

  /// Backwards-compatible helper returning scanned tracks directly.
  Future<List<AudioTrack>> scanDirectory(
    String directoryPath, {
    String? coverCacheDir,
  }) async {
    final result = await scanDirectoryInIsolate(
      directoryPath,
      coverCacheDir: coverCacheDir,
    );
    return result.tracks;
  }
}

LibraryScanResult _scanDirectorySync(
  String directoryPath, {
  String? coverCacheDir,
}) {
  final sw = Stopwatch()..start();
  final dir = Directory(directoryPath);
  if (!dir.existsSync()) {
    sw.stop();
    return LibraryScanResult(tracks: const [], elapsedMs: sw.elapsedMilliseconds);
  }

  final filePaths = <String>[];
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is File) {
      final ext = p.extension(entity.path).replaceFirst('.', '').toLowerCase();
      if (_kSupportedAudioExtensionSet.contains(ext)) {
        filePaths.add(entity.path);
      }
    }
  }

  filePaths.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  final tracks = filePaths
      .map((path) => MetadataExtractor.extractSync(path, coverCacheDir: coverCacheDir))
      .toList(growable: false);

  sw.stop();
  return LibraryScanResult(
    tracks: tracks,
    elapsedMs: sw.elapsedMilliseconds,
  );
}

LibraryScanResult _scanFilesSync(
  List<String> filePaths, {
  String? coverCacheDir,
}) {
  final sw = Stopwatch()..start();
  final tracks = filePaths
      .map((path) => MetadataExtractor.extractSync(path, coverCacheDir: coverCacheDir))
      .toList(growable: false);
  sw.stop();
  return LibraryScanResult(
    tracks: tracks,
    elapsedMs: sw.elapsedMilliseconds,
  );
}
