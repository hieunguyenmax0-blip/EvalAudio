import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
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

/// Local filesystem audio scanner (Week 1 foundation).
class LocalAudioScanner {
  const LocalAudioScanner();

  bool isSupportedAudioFile(String filePath) {
    final ext = p.extension(filePath).replaceFirst('.', '').toLowerCase();
    return _kSupportedAudioExtensionSet.contains(ext);
  }

  /// Scans [directoryPath] recursively and returns sorted [AudioTrack] items.
  Future<List<AudioTrack>> scanDirectory(String directoryPath) async {
    final dir = Directory(directoryPath);
    if (!await dir.exists()) return const [];

    final tracks = <AudioTrack>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File && isSupportedAudioFile(entity.path)) {
        tracks.add(AudioTrack.fromFilePath(entity.path));
      }
    }

    tracks.sort(
      (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
    );
    return tracks;
  }
}
