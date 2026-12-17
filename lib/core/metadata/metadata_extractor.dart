import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:path/path.dart' as p;

/// Extracts real tags & deduplicated album cover art from local audio files.
/// Safe to execute inside a background Dart [Isolate].
abstract final class MetadataExtractor {
  static AudioTrack extractSync(
    String filePath, {
    String? coverCacheDir,
  }) {
    final fallback = AudioTrack.fromFilePath(filePath);
    final file = File(fallback.path);
    if (!file.existsSync()) return fallback;

    int? modifiedMs;
    try {
      modifiedMs = file.lastModifiedSync().millisecondsSinceEpoch;
    } catch (_) {
      // Ignore stat failures on restricted filesystems.
    }

    try {
      final meta = readMetadata(file, getImage: coverCacheDir != null);
      final title = _nonEmpty(meta.title) ?? fallback.title;
      final artist = _nonEmpty(meta.artist) ??
          _nonEmpty(meta.albumArtist) ??
          fallback.artist;
      final album = _nonEmpty(meta.album) ?? fallback.album;
      final genre = meta.genres.isNotEmpty ? _nonEmpty(meta.genres.first) : null;

      String? coverArtPath;
      if (coverCacheDir != null && meta.pictures.isNotEmpty) {
        coverArtPath = _cacheBestCover(meta.pictures, coverCacheDir);
      }

      return fallback.copyWith(
        title: title,
        artist: artist,
        album: album,
        genre: genre,
        duration: meta.duration,
        coverArtPath: coverArtPath,
        sampleRateHz: meta.sampleRate,
        bitrateBps: meta.bitrate,
        trackNumber: meta.trackNumber,
        fileModifiedMs: modifiedMs,
      );
    } catch (_) {
      // Gracefully fall back to filename heuristics when tags are missing/corrupt.
      return fallback.copyWith(fileModifiedMs: modifiedMs);
    }
  }

  static String? _nonEmpty(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _cacheBestCover(List<Picture> pictures, String cacheDirPath) {
    final front = pictures
        .where((pic) => pic.pictureType == PictureType.coverFront)
        .firstOrNull;
    final chosen = front ?? pictures.first;
    if (chosen.bytes.isEmpty) return null;

    final hash = sha1.convert(chosen.bytes).toString();
    final ext = _extensionForMime(chosen.mimetype);
    final targetPath = p.join(cacheDirPath, '$hash.$ext');
    final targetFile = File(targetPath);

    if (!targetFile.existsSync()) {
      final dir = Directory(cacheDirPath);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      targetFile.writeAsBytesSync(chosen.bytes, flush: false);
    }

    return targetPath;
  }

  static String _extensionForMime(String mime) {
    final lower = mime.toLowerCase();
    if (lower.contains('png')) return 'png';
    if (lower.contains('webp')) return 'webp';
    if (lower.contains('bmp')) return 'bmp';
    return 'jpg';
  }
}
