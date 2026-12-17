import 'dart:convert';

import 'package:http/http.dart' as http;

/// A candidate song found on NetEase Cloud Music's public lyrics catalog.
class NetEaseSongMatch {
  const NetEaseSongMatch({
    required this.songId,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationSeconds,
  });

  final int songId;
  final String title;
  final String artist;
  final String album;
  final int durationSeconds;
}

/// Fetched lyrics payload from NetEase Cloud Music (0 API key required).
class NetEaseLyricsPayload {
  const NetEaseLyricsPayload({
    this.syncedLrc,
    this.isInstrumental = false,
  });

  final String? syncedLrc;
  final bool isInstrumental;
}

/// Zero-API-key provider for NetEase Cloud Music's massive synced `.lrc`
/// database (excellent coverage for C-Pop, J-Pop, K-Pop, V-Pop, and Global).
class NetEaseLyricsProvider {
  NetEaseLyricsProvider({http.Client? client})
      : _client = client ?? http.Client();

  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
    'Referer': 'https://music.163.com/',
  };

  final http.Client _client;

  Future<List<NetEaseSongMatch>> searchSongs(
    String query, {
    int limit = 6,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    try {
      final uri = Uri.https('music.163.com', '/api/search/get/web', {
        's': trimmed,
        'type': '1',
        'limit': limit.toString(),
        'offset': '0',
      });
      final res = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return const [];

      return parseSearchResponse(res.body);
    } catch (_) {
      return const [];
    }
  }

  Future<NetEaseLyricsPayload?> fetchLyricsById(int songId) async {
    try {
      final uri = Uri.https('music.163.com', '/api/song/lyric', {
        'id': songId.toString(),
        'lv': '1',
        'kv': '1',
        'tv': '-1',
      });
      final res = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return null;

      return parseLyricResponse(res.body);
    } catch (_) {
      return null;
    }
  }

  /// Pure parser exposed for deterministic unit testing.
  static List<NetEaseSongMatch> parseSearchResponse(String responseBody) {
    final decoded = jsonDecode(responseBody) as Map<String, dynamic>;
    final result = decoded['result'] as Map<String, dynamic>?;
    final songs = result?['songs'] as List<dynamic>? ?? const [];

    return songs
        .whereType<Map<String, dynamic>>()
        .where((s) => s['id'] is int)
        .map((s) {
          final artists = (s['artists'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map((a) => (a['name'] as String?)?.trim() ?? '')
              .where((name) => name.isNotEmpty)
              .join(', ');
          final albumName =
              ((s['album'] as Map<String, dynamic>?)?['name'] as String?) ?? '';
          final durMs = (s['duration'] as num?)?.toInt() ?? 0;

          return NetEaseSongMatch(
            songId: s['id'] as int,
            title: ((s['name'] as String?) ?? '').trim(),
            artist: artists.isEmpty ? 'Unknown Artist' : artists,
            album: albumName.trim(),
            durationSeconds: (durMs / 1000).round(),
          );
        })
        .toList(growable: false);
  }

  /// Pure parser exposed for deterministic unit testing.
  static NetEaseLyricsPayload parseLyricResponse(String responseBody) {
    final decoded = jsonDecode(responseBody) as Map<String, dynamic>;
    final noLyric = (decoded['nolyric'] as bool?) ?? false;
    final lrcText =
        ((decoded['lrc'] as Map<String, dynamic>?)?['lyric'] as String?)
            ?.trim();

    if (noLyric && (lrcText == null || lrcText.isEmpty)) {
      return const NetEaseLyricsPayload(isInstrumental: true);
    }
    if (lrcText != null &&
        lrcText.contains('纯音乐') &&
        lrcText.split('\n').length <= 3) {
      return const NetEaseLyricsPayload(isInstrumental: true);
    }

    return NetEaseLyricsPayload(
      syncedLrc: (lrcText != null && lrcText.isNotEmpty) ? lrcText : null,
      isInstrumental: false,
    );
  }

  void dispose() {
    _client.close();
  }
}
