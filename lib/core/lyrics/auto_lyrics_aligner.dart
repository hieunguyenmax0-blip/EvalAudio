import 'dart:io';

import 'package:path/path.dart' as p;

/// Lightweight offline FFmpeg leading-silence detector that automatically
/// computes synced-lyrics `offsetMs` for MV / YouTube rips with silent or
/// near-silent intros without breaking tracks that only have outro credits.
class AutoLyricsAligner {
  const AutoLyricsAligner();

  /// Scans the first [scanWindowSeconds] of [audioFilePath] using FFmpeg's
  /// `silencedetect` filter (`-vn`, audio-only, completes in ~0.3–0.6s) and
  /// returns the estimated negative `offsetMs` to shift lyrics forward so they
  /// stay locked to the actual music start. Returns `0` when audio starts
  /// immediately (e.g. outro-only padding) or when FFmpeg is unavailable.
  Future<int> detectIntroOffsetMs({
    required String audioFilePath,
    required int trackDurationSec,
    required int matchedLyricsDurationSec,
    int scanWindowSeconds = 45,
  }) async {
    if (audioFilePath.isEmpty || !File(audioFilePath).existsSync()) return 0;

    final durationDeltaSec = matchedLyricsDurationSec > 0 && trackDurationSec > 0
        ? (trackDurationSec - matchedLyricsDurationSec)
        : 0;

    // Only auto-shift when track is meaningfully longer than studio lyrics,
    // or when explicitly invoked without a known matched duration.
    if (matchedLyricsDurationSec > 0 && durationDeltaSec < 3) {
      return 0;
    }

    final ffmpegBin = await _findFfmpeg();
    if (ffmpegBin == null) return 0;

    try {
      final res = await Process.run(ffmpegBin, [
        '-hide_banner',
        '-t',
        scanWindowSeconds.toString(),
        '-i',
        audioFilePath,
        '-vn',
        '-af',
        'silencedetect=noise=-38dB:d=0.6',
        '-f',
        'null',
        Platform.isWindows ? 'NUL' : '/dev/null',
      ]).timeout(const Duration(seconds: 6));

      final stderrText = (res.stderr as String?) ?? '';
      final leadingSec = parseLeadingSilenceEndSeconds(stderrText);
      return computeSafeIntroOffsetMs(
        leadingSilenceSec: leadingSec,
        durationDeltaSec: durationDeltaSec,
      );
    } catch (_) {
      return 0;
    }
  }

  /// Pure parser extracting the duration (in seconds) of any leading silence
  /// starting right at the beginning of the file (`silence_start <= 0.45s`).
  /// Returns `0.0` if audio begins immediately (meaning extra length is outro).
  static double parseLeadingSilenceEndSeconds(String ffmpegStderr) {
    final startRegex = RegExp(r'silence_start:\s*(-?[0-9.]+)');
    final endRegex = RegExp(r'silence_end:\s*([0-9.]+)');

    double? firstStart;
    for (final line in ffmpegStderr.split(RegExp(r'\r?\n'))) {
      final sMatch = startRegex.firstMatch(line);
      if (sMatch != null && firstStart == null) {
        final sVal = double.tryParse(sMatch.group(1)!);
        if (sVal == null || sVal > 0.45) {
          // Audio started immediately before any silence gap -> no silent intro.
          return 0.0;
        }
        firstStart = sVal;
        continue;
      }

      if (firstStart != null) {
        final eMatch = endRegex.firstMatch(line);
        if (eMatch != null) {
          final eVal = double.tryParse(eMatch.group(1)!);
          if (eVal != null && eVal > 0.8) {
            return eVal;
          }
          return 0.0;
        }
      }
    }
    return 0.0;
  }

  /// Computes a safe negative `offsetMs` (clamped to `-60000..0`) from
  /// [leadingSilenceSec] and optional [durationDeltaSec] (`track - lyrics`).
  static int computeSafeIntroOffsetMs({
    required double leadingSilenceSec,
    int durationDeltaSec = 0,
  }) {
    if (leadingSilenceSec < 1.2) return 0;

    var effectiveSec = leadingSilenceSec;
    if (durationDeltaSec > 0) {
      // Never overshoot the actual extra length of the MV by more than 2s.
      final maxReasonable = durationDeltaSec + 2.0;
      if (effectiveSec > maxReasonable) {
        effectiveSec = durationDeltaSec.toDouble();
      }
    }

    final offsetMs = -(effectiveSec * 1000).round();
    return offsetMs.clamp(-60000, 0);
  }

  Future<String?> _findFfmpeg() async {
    final exe = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
    try {
      final check = await Process.run(
        Platform.isWindows ? 'where' : 'which',
        const ['ffmpeg'],
      );
      if (check.exitCode == 0) {
        final found =
            (check.stdout as String).split(RegExp(r'\r?\n')).first.trim();
        if (found.isNotEmpty) return found;
      }
    } catch (_) {}

    if (Platform.isWindows) {
      final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
      final candidates = <String>[
        p.join(localAppData, 'Microsoft', 'WinGet', 'Links', exe),
        r'C:\ffmpeg\bin\' + exe,
        r'C:\ProgramData\chocolatey\bin\' + exe,
      ];
      for (final c in candidates) {
        if (File(c).existsSync()) return c;
      }
    }
    return null;
  }
}
