import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// A verified metadata & cover art candidate fetched from public music APIs.
class MetadataSuggestion {
  const MetadataSuggestion({
    required this.title,
    required this.artist,
    required this.album,
    this.genre,
    this.artworkUrl,
    this.releaseYear,
  });

  final String title;
  final String artist;
  final String album;
  final String? genre;
  final String? artworkUrl;
  final int? releaseYear;
}

/// Free, zero-API-key metadata & 600x600 cover art lookup using iTunes Search.
class MetadataLookupService {
  MetadataLookupService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  Future<List<MetadataSuggestion>> searchSuggestions(
    String query, {
    int limit = 6,
  }) async {
    final cleanedQuery = FilenameCleaner.cleanTitleOrName(query);
    if (cleanedQuery.isEmpty) return const [];

    final uri = Uri.https('itunes.apple.com', '/search', {
      'term': cleanedQuery,
      'media': 'music',
      'entity': 'song',
      'limit': limit.toString(),
    });

    final response = await _client
        .get(uri, headers: const {'User-Agent': 'EvalAudio/0.4'})
        .timeout(const Duration(seconds: 8));

    if (response.statusCode != 200) {
      return const [];
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final results = (decoded['results'] as List<dynamic>? ?? const []);

    return results.whereType<Map<String, dynamic>>().map((item) {
      final rawArt = (item['artworkUrl100'] as String?) ?? '';
      final hiResArt = rawArt.isNotEmpty
          ? rawArt.replaceAll('100x100bb', '600x600bb')
          : null;
      final releaseDate = item['releaseDate'] as String?;
      final year = releaseDate != null && releaseDate.length >= 4
          ? int.tryParse(releaseDate.substring(0, 4))
          : null;

      return MetadataSuggestion(
        title: (item['trackName'] as String?)?.trim() ?? cleanedQuery,
        artist: (item['artistName'] as String?)?.trim() ?? 'Unknown Artist',
        album: (item['collectionName'] as String?)?.trim() ?? 'Single',
        genre: (item['primaryGenreName'] as String?)?.trim(),
        artworkUrl: hiResArt,
        releaseYear: year,
      );
    }).toList(growable: false);
  }

  /// Downloads [artworkUrl] into the SHA-1 deduplicated cover cache directory.
  Future<String?> downloadCoverArt(
    String artworkUrl,
    String coverCacheDir,
  ) async {
    if (artworkUrl.isEmpty) return null;
    final response = await _client
        .get(Uri.parse(artworkUrl))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      return null;
    }

    final hash = sha1.convert(response.bodyBytes).toString();
    final targetPath = p.join(coverCacheDir, '$hash.jpg');
    final file = File(targetPath);
    if (!await file.exists()) {
      await Directory(coverCacheDir).create(recursive: true);
      await file.writeAsBytes(response.bodyBytes);
    }
    return targetPath;
  }

  void dispose() {
    _client.close();
  }
}
