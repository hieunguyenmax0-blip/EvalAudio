import 'dart:math';

import 'package:eval_audio/core/audio/track_model.dart';

/// Mood-aware, anti-clumping shuffle algorithm inspired by Spotify's Balanced
/// Shuffle and max-remaining-count interleaving ("Reorganize String").
///
/// Prevents back-to-back tracks from the same artist/album (even at the tail of
/// a queue where one artist dominates), while gently favoring genre continuity
/// so emotional pacing stays smooth.
abstract final class SmartShuffleEngine {
  /// Builds a smart-shuffled queue keeping [anchorTrack] fixed at index `0`
  /// so the currently playing track continues uninterrupted.
  static List<AudioTrack> generate({
    required List<AudioTrack> tracks,
    required AudioTrack anchorTrack,
    Random? random,
  }) {
    final rng = random ?? Random();
    final pool = tracks.where((t) => t.id != anchorTrack.id).toList();
    if (pool.isEmpty) return List.unmodifiable([anchorTrack]);

    final remainingByArtist = <String, int>{};
    for (final t in pool) {
      final key = _norm(t.artist);
      remainingByArtist[key] = (remainingByArtist[key] ?? 0) + 1;
    }

    final ordered = <AudioTrack>[anchorTrack];
    while (pool.isNotEmpty) {
      final pickedIndex = _selectBestNextIndex(
        pool: pool,
        history: ordered,
        remainingByArtist: remainingByArtist,
        rng: rng,
      );
      final picked = pool.removeAt(pickedIndex);
      final artistKey = _norm(picked.artist);
      remainingByArtist[artistKey] = (remainingByArtist[artistKey] ?? 1) - 1;
      ordered.add(picked);
    }
    return List.unmodifiable(ordered);
  }

  /// Builds a fresh cycle for Repeat All + Shuffle, avoiding starting with
  /// [avoidFirstId] (the track that just finished).
  static List<AudioTrack> generateFreshCycle({
    required List<AudioTrack> tracks,
    String? avoidFirstId,
    Random? random,
  }) {
    if (tracks.length <= 1) return List.unmodifiable(tracks);
    final rng = random ?? Random();

    final candidates = avoidFirstId != null
        ? tracks.where((t) => t.id != avoidFirstId).toList()
        : List<AudioTrack>.from(tracks);

    final firstTrack = candidates.isNotEmpty
        ? candidates[rng.nextInt(candidates.length)]
        : tracks[rng.nextInt(tracks.length)];

    return generate(tracks: tracks, anchorTrack: firstTrack, random: rng);
  }

  static int _selectBestNextIndex({
    required List<AudioTrack> pool,
    required List<AudioTrack> history,
    required Map<String, int> remainingByArtist,
    required Random rng,
  }) {
    final prev = history.last;
    final prevArtist = _norm(prev.artist);
    final prevAlbum = _norm(prev.album);
    final prevGenre = _norm(prev.genre);

    // Check if any candidate has a different artist than `prev`.
    final hasAlternativeArtist = pool.any((t) {
      final a = _norm(t.artist);
      return a != prevArtist || a.isEmpty || a == 'unknown artist';
    });

    var bestIndex = 0;
    var bestScore = double.negativeInfinity;

    for (var i = 0; i < pool.length; i++) {
      final candidate = pool[i];
      var score = rng.nextDouble() * 3.0; // Controlled organic randomness.

      final candArtist = _norm(candidate.artist);
      final candAlbum = _norm(candidate.album);
      final candGenre = _norm(candidate.genre);

      final isSameArtist = candArtist.isNotEmpty &&
          candArtist != 'unknown artist' &&
          candArtist == prevArtist;

      if (isSameArtist && hasAlternativeArtist) {
        // Hard anti-clumping penalty whenever another artist is available.
        score -= 100.0;
      } else {
        // Balance remaining artist counts (Spotify-style interleaving) so a
        // high-count artist never clumps at the tail of the shuffled queue.
        final remainingCount = remainingByArtist[candArtist] ?? 1;
        score += remainingCount * 4.0;
      }

      // Moderate anti-clumping penalty for back-to-back same album.
      if (candAlbum.isNotEmpty &&
          candAlbum != 'local library' &&
          candAlbum == prevAlbum) {
        score -= 3.5;
      }

      // Gentle mood/genre continuity bonus to prevent abrupt emotional jumps.
      if (prevGenre.isNotEmpty && candGenre == prevGenre) {
        score += 2.5;
      }

      if (score > bestScore) {
        bestScore = score;
        bestIndex = i;
      }
    }

    return bestIndex;
  }

  static String _norm(String? value) => (value ?? '').trim().toLowerCase();
}
