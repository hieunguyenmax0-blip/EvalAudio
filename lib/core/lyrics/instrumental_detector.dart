import 'package:eval_audio/core/audio/track_model.dart';

/// Lightweight offline heuristic detector that identifies instrumental /
/// classical / pure-music tracks so EvalAudio does not waste network calls or
/// clutter the Lyrics panel with failed searches.
abstract final class InstrumentalDetector {
  static const Set<String> _instrumentalGenres = {
    'classical',
    'instrumental',
    'piano',
    'solo piano',
    'soundtrack',
    'ambient',
    'orchestral',
    'new age',
    'chamber music',
    'baroque',
    'romantic',
    'film score',
    'beats',
    'lo-fi beats',
  };

  static final List<RegExp> _instrumentalTitlePatterns = [
    RegExp(r'\b(etude|étude|nocturne|sonata|concerto|symphony|prelude|prélude|waltz|ballade|mazurka|polonaise|impromptu|fantasie|scherzo|fugue|adagio|allegro|andante)\b',
        caseSensitive: false),
    RegExp(r'\b(op\.?\s*\d+|bwv\s*\d+|kv\.?\s*\d+|rv\.?\s*\d+)\b',
        caseSensitive: false),
    RegExp(r'\b(instrumental|off\s*vocal|karaoke|piano\s*ver(sion)?|piano\s*cover|solo\s*piano|guitar\s*ver(sion)?|bgm|beat)\b',
        caseSensitive: false),
    RegExp(r'(không\s*lời|khong\s*loi|hòa\s*tấu|hoa\s*tau|độc\s*tấu|doc\s*tau)',
        caseSensitive: false),
  ];

  static final List<RegExp> _classicalComposerPatterns = [
    RegExp(
      r'\b(chopin|beethoven|mozart|bach|debussy|liszt|rachmaninoff|schubert|tchaikovsky|vivaldi|satie|brahms|haydn|schumann|mendelssohn|ravel)\b',
      caseSensitive: false,
    ),
  ];

  /// Returns `true` if [track] is very likely purely instrumental based on
  /// metadata genre, classical catalog numbering, or title cues.
  static bool isLikelyInstrumental(AudioTrack track) {
    final genre = (track.genre ?? '').trim().toLowerCase();
    if (genre.isNotEmpty && _instrumentalGenres.contains(genre)) {
      return true;
    }

    // Check only the track's own title (never the compilation/video album name,
    // which often contains words like "OST", "Beat", or "Piano Mix" even when
    // individual split tracks have vocals!).
    for (final pattern in _instrumentalTitlePatterns) {
      if (pattern.hasMatch(track.title)) {
        return true;
      }
    }

    final combinedAll = '${track.artist} ${track.title}';
    for (final pattern in _classicalComposerPatterns) {
      if (pattern.hasMatch(combinedAll)) {
        return true;
      }
    }

    return false;
  }
}
