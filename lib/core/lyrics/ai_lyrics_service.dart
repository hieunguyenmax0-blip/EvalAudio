import 'dart:convert';
import 'dart:io';

import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/lyrics/lrc_parser.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Result returned by Gemini Audio-to-Lyrics / Bilingual Translation.
class AiLyricsResult {
  const AiLyricsResult({
    this.lyrics,
    this.error,
  });

  final ParsedLyrics? lyrics;
  final String? error;
}

/// Gemini Audio BYOK service that listens directly to local audio files to:
/// 1) Detect purely instrumental tracks automatically (`INSTRUMENTAL`)
/// 2) Transcribe accurate multilingual synced `.lrc` lyrics
/// 3) Translate lyrics into synced Vietnamese bilingual subtitles
class AiLyricsService {
  AiLyricsService({http.Client? client}) : _client = client ?? http.Client();

  static const String _model = 'gemini-2.5-flash';
  static const int _maxInlineBytes = 18 * 1024 * 1024; // 18 MB inline limit.

  final http.Client _client;

  Future<AiLyricsResult> generateSyncedLyricsFromAudio({
    required AudioTrack track,
    required String apiKey,
  }) async {
    final trimmedKey = apiKey.trim();
    if (trimmedKey.isEmpty) {
      return const AiLyricsResult(
        error: 'Please enter your free Gemini API key in AI Settings first.',
      );
    }
    if (track.isRemoteStream) {
      return const AiLyricsResult(
        error: 'AI Audio-to-Lyrics supports local audio files only.',
      );
    }

    final file = File(track.path);
    if (!await file.exists()) {
      return const AiLyricsResult(error: 'Local audio file not found.');
    }

    final size = await file.length();
    if (size > _maxInlineBytes) {
      final mb = (size / (1024 * 1024)).toStringAsFixed(1);
      return AiLyricsResult(
        error:
            'File is ${mb}MB (inline AI limit is 18MB). Use Manual Search or a compressed copy for AI transcription.',
      );
    }

    final mimeType = _mimeTypeForExtension(p.extension(track.path));
    if (mimeType == null) {
      return AiLyricsResult(
        error:
            'Unsupported container (${track.extension}) for inline AI audio. Supported: MP3, M4A, WAV, FLAC, OGG, AAC.',
      );
    }

    try {
      final bytes = await file.readAsBytes();
      final base64Audio = base64Encode(bytes);

      final uri = Uri.https(
        'generativelanguage.googleapis.com',
        '/v1beta/models/$_model:generateContent',
        {'key': trimmedKey},
      );

      final body = jsonEncode({
        'contents': [
          {
            'parts': [
              {
                'text':
                    'You are a precision audio-to-LRC lyrics transcriber for a music player.\n'
                    'Listen carefully to the attached audio track ("${track.title}" by "${track.artist}").\n'
                    'Rules:\n'
                    '1. If the audio is purely instrumental with NO singing vocals, respond with ONLY the exact word: INSTRUMENTAL\n'
                    '2. Otherwise, transcribe the exact sung lyrics in the original language (Vietnamese, Chinese, Japanese, Korean, English, etc.) in standard .lrc format with accurate [mm:ss.xx] timestamps on every sung line.\n'
                    '3. Output ONLY raw .lrc lines (or INSTRUMENTAL). Do NOT wrap in markdown code fences and do NOT add explanations.',
              },
              {
                'inline_data': {
                  'mime_type': mimeType,
                  'data': base64Audio,
                },
              },
            ],
          }
        ],
        'generationConfig': {
          'temperature': 0.1,
        },
      });

      final res = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: body,
          )
          .timeout(const Duration(seconds: 75));

      if (res.statusCode != 200) {
        return AiLyricsResult(error: _extractApiError(res.body, res.statusCode));
      }

      final text = _extractGeminiText(res.body);
      if (text == null || text.isEmpty) {
        return const AiLyricsResult(error: 'AI returned an empty response.');
      }

      final cleaned = _stripCodeFences(text).trim();
      if (cleaned.toUpperCase() == 'INSTRUMENTAL' ||
          cleaned.toUpperCase().startsWith('INSTRUMENTAL\n')) {
        return AiLyricsResult(
          lyrics: ParsedLyrics.instrumental(sourceLabel: 'AI INSTRUMENTAL'),
        );
      }

      final parsed = LrcParser.parse(cleaned, sourceLabel: 'AI GEMINI SYNCED');
      if (parsed.isEmpty) {
        return const AiLyricsResult(
          error: 'AI could not extract readable lyrics from this audio.',
        );
      }
      return AiLyricsResult(lyrics: parsed);
    } catch (e) {
      return AiLyricsResult(error: 'AI lyrics request failed: $e');
    }
  }

  Future<({String? translatedLrc, String? error})> translateLyricsToVietnamese({
    required ParsedLyrics lyrics,
    required String apiKey,
  }) async {
    final trimmedKey = apiKey.trim();
    if (trimmedKey.isEmpty) {
      return (
        translatedLrc: null,
        error: 'Please set your free Gemini API key in AI Settings first.',
      );
    }

    final rawSource = lyrics.rawLrc?.trim();
    if (rawSource == null || rawSource.isEmpty) {
      return (translatedLrc: null, error: 'No source lyrics to translate.');
    }

    try {
      final uri = Uri.https(
        'generativelanguage.googleapis.com',
        '/v1beta/models/$_model:generateContent',
        {'key': trimmedKey},
      );

      final body = jsonEncode({
        'contents': [
          {
            'parts': [
              {
                'text':
                    'Translate the following song lyrics into natural, poetic Vietnamese.\n'
                    'CRITICAL RULES:\n'
                    '- Keep the EXACT same number of lines and preserve EVERY [mm:ss.xx] timestamp verbatim.\n'
                    '- Output ONLY the translated lines (with their original timestamps). No markdown fences, no commentary.\n\n'
                    '$rawSource',
              }
            ],
          }
        ],
        'generationConfig': {
          'temperature': 0.2,
        },
      });

      final res = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: body,
          )
          .timeout(const Duration(seconds: 45));

      if (res.statusCode != 200) {
        return (
          translatedLrc: null,
          error: _extractApiError(res.body, res.statusCode),
        );
      }

      final text = _extractGeminiText(res.body);
      if (text == null || text.trim().isEmpty) {
        return (
          translatedLrc: null,
          error: 'AI returned an empty translation.',
        );
      }

      return (translatedLrc: _stripCodeFences(text).trim(), error: null);
    } catch (e) {
      return (translatedLrc: null, error: 'AI translation failed: $e');
    }
  }

  static String? _mimeTypeForExtension(String ext) {
    return switch (ext.toLowerCase()) {
      '.mp3' => 'audio/mp3',
      '.wav' => 'audio/wav',
      '.flac' => 'audio/flac',
      '.m4a' || '.mp4' => 'audio/mp4',
      '.aac' => 'audio/aac',
      '.ogg' || '.opus' => 'audio/ogg',
      '.aiff' || '.aif' => 'audio/aiff',
      _ => null,
    };
  }

  static String? _extractGeminiText(String responseBody) {
    final decoded = jsonDecode(responseBody) as Map<String, dynamic>;
    final candidates = decoded['candidates'] as List<dynamic>?;
    if (candidates == null || candidates.isEmpty) return null;
    final content =
        (candidates.first as Map<String, dynamic>)['content'] as Map<String, dynamic>?;
    final parts = content?['parts'] as List<dynamic>?;
    if (parts == null || parts.isEmpty) return null;
    return parts
        .whereType<Map<String, dynamic>>()
        .map((p) => (p['text'] as String?) ?? '')
        .join('\n')
        .trim();
  }

  static String _extractApiError(String responseBody, int statusCode) {
    try {
      final decoded = jsonDecode(responseBody) as Map<String, dynamic>;
      final msg =
          (decoded['error'] as Map<String, dynamic>?)?['message'] as String?;
      if (msg != null && msg.isNotEmpty) return 'Gemini API ($statusCode): $msg';
    } catch (_) {
      // Ignore parse errors.
    }
    return 'Gemini API error (HTTP $statusCode).';
  }

  static String _stripCodeFences(String raw) {
    var result = raw.trim();
    if (result.startsWith('```')) {
      final firstNewline = result.indexOf('\n');
      if (firstNewline != -1) {
        result = result.substring(firstNewline + 1);
      }
      if (result.endsWith('```')) {
        result = result.substring(0, result.length - 3);
      }
    }
    return result.trim();
  }

  void dispose() {
    _client.close();
  }
}
