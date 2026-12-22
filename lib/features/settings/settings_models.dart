import 'package:eval_audio/core/audio/audio_engine.dart';

/// Root Settings categories for the 2-pane Desktop Master-Detail and
/// Mobile Stack Navigation screens.
enum SettingsCategory {
  audio,
  appearance,
  library,
  sync,
  privacy,
  about,
}

/// Surface backdrop style combining Symfonium-style Cover Blur, Nothing OS Dark,
/// and Pure OLED Black.
enum EvalThemeSurfaceMode {
  ambientBlur,
  nothingDark,
  oledBlack,
}

extension EvalThemeSurfaceModeLabel on EvalThemeSurfaceMode {
  String get title => switch (this) {
        EvalThemeSurfaceMode.ambientBlur => 'Ambient Cover Blur',
        EvalThemeSurfaceMode.nothingDark => 'Matte Charcoal (#181A1B)',
        EvalThemeSurfaceMode.oledBlack => 'Pure OLED Black (#000000)',
      };

  String get shortLabel => switch (this) {
        EvalThemeSurfaceMode.ambientBlur => 'AMBIENT BLUR',
        EvalThemeSurfaceMode.nothingDark => 'CHARCOAL',
        EvalThemeSurfaceMode.oledBlack => 'OLED BLACK',
      };
}

/// Artwork presentation style on the Now Playing stage.
enum EvalAlbumArtStyle {
  vinylDisc,
  staticCover,
  minimal,
}

extension EvalAlbumArtStyleLabel on EvalAlbumArtStyle {
  String get title => switch (this) {
        EvalAlbumArtStyle.vinylDisc => 'Vinyl Sleeve & Spinning Disc',
        EvalAlbumArtStyle.staticCover => 'Full Square Album Cover',
        EvalAlbumArtStyle.minimal => 'Minimal Hardware Deck',
      };

  String get shortLabel => switch (this) {
        EvalAlbumArtStyle.vinylDisc => 'VINYL DISC',
        EvalAlbumArtStyle.staticCover => 'STATIC ART',
        EvalAlbumArtStyle.minimal => 'MINIMAL',
      };
}

/// Lyrics text alignment mode (`auto` adapts cleanly between wide & narrow views).
enum EvalLyricsAlignment {
  auto,
  left,
  center,
}

extension EvalLyricsAlignmentLabel on EvalLyricsAlignment {
  String get shortLabel => switch (this) {
        EvalLyricsAlignment.auto => 'AUTO',
        EvalLyricsAlignment.left => 'LEFT',
        EvalLyricsAlignment.center => 'CENTER',
      };
}

/// 10-band Graphic Equalizer preset (31Hz -> 16kHz in dB, clamped -12..+12).
class EqPreset {
  const EqPreset({
    required this.id,
    required this.name,
    required this.bandsDb,
  });

  final String id;
  final String name;
  final List<double> bandsDb;

  static const List<EqPreset> presets = [
    EqPreset(
      id: 'flat',
      name: 'FLAT',
      bandsDb: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    ),
    EqPreset(
      id: 'bass_boost',
      name: 'BASS+',
      bandsDb: [5.5, 4.5, 3.0, 1.0, 0.0, 0.0, 0.5, 1.0, 1.5, 1.0],
    ),
    EqPreset(
      id: 'vocal',
      name: 'VOCAL',
      bandsDb: [-1.5, -1.0, 0.0, 1.5, 3.0, 3.5, 2.5, 1.0, 0.0, -0.5],
    ),
    EqPreset(
      id: 'classical',
      name: 'CLASSICAL',
      bandsDb: [2.0, 1.5, 0.5, 0.0, -0.5, 0.0, 1.0, 2.0, 2.5, 3.0],
    ),
    EqPreset(
      id: 'studio',
      name: 'STUDIO',
      bandsDb: [1.5, 1.0, 0.0, -0.5, 0.0, 0.5, 1.5, 2.0, 2.5, 2.0],
    ),
    EqPreset(
      id: 'late_night',
      name: 'LATE NIGHT',
      bandsDb: [3.0, 2.0, 1.0, 0.0, -1.0, -1.0, -0.5, 0.5, 1.5, 1.0],
    ),
  ];

  static EqPreset? byId(String id) {
    for (final p in presets) {
      if (p.id == id) return p;
    }
    return null;
  }

  static List<double> normalizedBands(List<double> raw) {
    final result = List<double>.filled(kEqBandFrequenciesHz.length, 0.0);
    for (var i = 0; i < result.length && i < raw.length; i++) {
      result[i] = raw[i].clamp(-12.0, 12.0);
    }
    return result;
  }
}

/// Disk footprint snapshot for Settings -> Library & Storage.
class EvalCacheStats {
  const EvalCacheStats({
    this.coverCacheBytes = 0,
    this.syncedAudioBytes = 0,
    this.cachedLyricsCount = 0,
    this.coverFileCount = 0,
  });

  final int coverCacheBytes;
  final int syncedAudioBytes;
  final int cachedLyricsCount;
  final int coverFileCount;

  int get totalBytes => coverCacheBytes + syncedAudioBytes;

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
    final gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }
}
