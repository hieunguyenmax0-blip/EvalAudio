import 'dart:convert';
import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:eval_audio/core/audio/track_model.dart';
import 'package:eval_audio/core/database/library_repository.dart';
import 'package:eval_audio/core/lyrics/ai_lyrics_service.dart';
import 'package:eval_audio/core/lyrics/auto_lyrics_aligner.dart';
import 'package:eval_audio/core/lyrics/instrumental_detector.dart';
import 'package:eval_audio/core/lyrics/lrc_parser.dart';
import 'package:eval_audio/core/lyrics/netease_lyrics_provider.dart';
import 'package:eval_audio/core/metadata/filename_cleaner.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// Unified candidate match from zero-API-key public lyrics sources
/// (LRCLIB or NetEase Cloud Music) for manual selection.
class LyricsSearchCandidate {
  const LyricsSearchCandidate({
    required this.trackName,
    required this.artistName,
    required this.albumName,
    required this.durationSeconds,
    required this.providerTag,
    required this.isInstrumental,
    this.syncedLyrics,
    this.plainLyrics,
    this.neteaseSongId,
  });

  final String trackName;
  final String artistName;
  final String albumName;
  final int durationSeconds;
  final String providerTag;
  final bool isInstrumental;
  final String? syncedLyrics;
  final String? plainLyrics;
  final int? neteaseSongId;

  bool get hasSynced =>
      (syncedLyrics != null && syncedLyrics!.trim().isNotEmpty) ||
      neteaseSongId != null;
  bool get hasPlain => plainLyrics != null && plainLyrics!.trim().isNotEmpty;

  String get formattedDuration {
    if (durationSeconds <= 0) return '--:--';
    final m = (durationSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (durationSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

/// Zero-API-Key Multi-Provider Synced Lyrics Engine:
/// 0. SQLite cache
/// 1. Local sidecar `.lrc` file & embedded tag lyrics
/// 2. Instrumental Guard (skips network for pure classical/instrumental tracks)
/// 3. LRCLIB (synced `.lrc`, duration-ranked)
/// 4. NetEase Cloud Music (massive C-Pop / J-Pop / K-Pop / V-Pop / Global `.lrc`)
/// 5. Lyrics.ovh (free plain lyrics fallback)
/// Optional: Gemini AI Audio-to-Lyrics & Translation in advanced menu.
class LyricsService {
  LyricsService({
    required LibraryRepository repository,
    http.Client? client,
    NetEaseLyricsProvider? neteaseProvider,
    AiLyricsService? aiService,
    AutoLyricsAligner? autoAligner,
  })  : _repository = repository,
        _client = client ?? http.Client(),
        _netease = neteaseProvider ?? NetEaseLyricsProvider(),
        _aiService = aiService ?? AiLyricsService(),
        _autoAligner = autoAligner ?? const AutoLyricsAligner();

  static const String kGeminiApiKeySetting = 'gemini_api_key';

  static final RegExp _featPattern = RegExp(
    r'\s*[\(\[]?\s*(ft\.?|feat\.?|featuring|prod\.?\s*by)\s+[^\)\]]+[\)\]]?',
    caseSensitive: false,
  );

  static final RegExp _placeholderTitlePattern = RegExp(
    r'^(track|chapter|segment|part|audio|clip|video)\s*#?\s*\d+$',
    caseSensitive: false,
  );

  /// Returns `true` for generic auto-split names (`Track 01`, `Chapter 2`)
  /// so we don't fetch & cache wrong random songs from online lyrics APIs.
  static bool isPlaceholderTitle(String title) {
    final cleaned = FilenameCleaner.cleanTitleOrName(title).trim();
    return cleaned.isEmpty || _placeholderTitlePattern.hasMatch(cleaned);
  }

  /// Resolves clean `(title, artist)` search terms from a track, even if a
  /// split track still has `"01 - Artist - Title"` inside `track.title`.
  static ({String title, String artist, bool hasKnownArtist})
      extractCleanQueryPair(AudioTrack track) {
    var title = track.title.trim();
    var artist = track.artist.trim();
    final unknownArtist =
        artist.isEmpty || artist.toLowerCase() == 'unknown artist';

    if (unknownArtist) {
      final parsed = FilenameCleaner.parseArtistAndTitle(title);
      title = parsed.title;
      artist = parsed.artist;
    }

    title = _normalizeSearchTextStatic(title);
    artist = _normalizeSearchTextStatic(artist);
    final hasKnownArtist =
        artist.isNotEmpty && artist.toLowerCase() != 'unknown artist';
    return (title: title, artist: artist, hasKnownArtist: hasKnownArtist);
  }

  static String _normalizeSearchTextStatic(String raw) {
    var cleaned = FilenameCleaner.cleanTitleOrName(raw);
    cleaned = cleaned.replaceAll(_featPattern, ' ');
    return cleaned.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  final LibraryRepository _repository;
  final http.Client _client;
  final NetEaseLyricsProvider _netease;
  final AiLyricsService _aiService;
  final AutoLyricsAligner _autoAligner;

  Future<String?> getSavedGeminiApiKey() =>
      _repository.getSetting(kGeminiApiKeySetting);

  Future<void> saveGeminiApiKey(String key) =>
      _repository.setSetting(kGeminiApiKeySetting, key.trim());

  Future<ParsedLyrics?> getLyricsForTrack(
    AudioTrack track, {
    bool forceRefresh = false,
    bool bypassInstrumentalHeuristic = false,
  }) async {
    if (!forceRefresh) {
      final cached = await _repository.getCachedLyrics(track.id);
      if (cached != null) {
        if (cached.isInstrumental) {
          return ParsedLyrics.instrumental(sourceLabel: cached.sourceLabel);
        }
        return LrcParser.parse(
          cached.rawLrc,
          sourceLabel: cached.sourceLabel,
          offsetMs: cached.offsetMs,
          rawTranslatedLrc: cached.translatedLrc,
        );
      }
    }

    // 1) Local sidecar .lrc & embedded tag lyrics always win.
    if (!track.isRemoteStream) {
      final sidecar = await _readSidecarLrc(track.path);
      if (sidecar != null && sidecar.trim().isNotEmpty) {
        final parsed = LrcParser.parse(sidecar, sourceLabel: 'LOCAL .LRC');
        if (!parsed.isEmpty) {
          await _repository.saveCachedLyrics(
            trackId: track.id,
            rawLrc: sidecar,
            sourceLabel: 'LOCAL .LRC',
            isSynced: parsed.isSynced,
          );
          return parsed;
        }
      }

      final embedded = _readEmbeddedLyrics(track.path);
      if (embedded != null && embedded.trim().isNotEmpty) {
        final parsed = LrcParser.parse(embedded, sourceLabel: 'EMBEDDED TAG');
        if (!parsed.isEmpty) {
          await _repository.saveCachedLyrics(
            trackId: track.id,
            rawLrc: embedded,
            sourceLabel: 'EMBEDDED TAG',
            isSynced: parsed.isSynced,
          );
          return parsed;
        }
      }
    }

    // 2) Skip network auto-lookup for generic split placeholders ("Track 01")
    // so we never pollute SQLite cache with wrong random lyrics.
    if (isPlaceholderTitle(track.title)) {
      return null;
    }

    // 3) Instrumental Guard: hide lyrics automatically for pure instrumentals.
    if (!bypassInstrumentalHeuristic &&
        InstrumentalDetector.isLikelyInstrumental(track)) {
      return ParsedLyrics.instrumental(sourceLabel: 'AUTO INSTRUMENTAL');
    }

    // 4) Cross-provider duration-aware lookup (LRCLIB + NetEase in parallel)
    // so if an MV (e.g. 4:07) has a closer duration match on NetEase vs studio
    // 3:52 on LRCLIB (or vice versa), EvalAudio picks the closer version!
    final fetched = await Future.wait([
      _fetchFromLrclibSmart(track),
      _fetchFromNetEaseSmart(track),
    ]);
    final lrclibMatch = fetched[0];
    final neteaseMatch = fetched[1];

    final trackDurSec = track.duration?.inSeconds ?? 0;
    final bestMatch = pickBestCrossProviderMatch(
      lrclib: lrclibMatch,
      netease: neteaseMatch,
      targetDurationSec: trackDurSec,
    );

    if (bestMatch != null) {
      var resolved = bestMatch.lyrics;
      // Tier-2 Auto-Align: if local MV is noticeably longer (>= 5s) than the
      // matched synced lyrics, probe leading silence with FFmpeg to auto-shift
      // silent MV intros cleanly while keeping outro-padded MVs at 0.0s.
      if (!track.isRemoteStream &&
          resolved.isSynced &&
          !resolved.isInstrumental &&
          trackDurSec > 0 &&
          bestMatch.durationSec > 0 &&
          (trackDurSec - bestMatch.durationSec) >= 5) {
        final autoOffsetMs = await _autoAligner.detectIntroOffsetMs(
          audioFilePath: track.path,
          trackDurationSec: trackDurSec,
          matchedLyricsDurationSec: bestMatch.durationSec,
        );
        if (autoOffsetMs != 0) {
          resolved = resolved.copyWith(offsetMs: autoOffsetMs);
        }
      }

      await _cacheParsedResult(track.id, resolved);
      return resolved;
    }

    // 5) Tier-C: Lyrics.ovh free plain-lyrics fallback.
    final ovhResult = await _fetchFromLyricsOvh(track);
    if (ovhResult != null && !ovhResult.isEmpty) {
      await _cacheParsedResult(track.id, ovhResult);
      return ovhResult;
    }

    return null;
  }

  /// Searches LRCLIB + NetEase in parallel (0 API key) for manual picker.
  Future<List<LyricsSearchCandidate>> searchCandidates(String query) async {
    final cleaned = _normalizeSearchText(query);
    if (cleaned.isEmpty) return const [];

    final results = await Future.wait([
      _searchLrclibCandidates(cleaned),
      _searchNetEaseCandidates(cleaned),
    ]);

    final merged = <LyricsSearchCandidate>[
      ...results[0],
      ...results[1],
    ];
    return merged;
  }

  /// Applies a user-selected candidate (lazily fetching NetEase `.lrc` by ID)
  /// and caches it in SQLite.
  Future<ParsedLyrics?> applyCandidate(
    String trackId,
    LyricsSearchCandidate candidate,
  ) async {
    if (candidate.neteaseSongId != null) {
      final payload = await _netease.fetchLyricsById(candidate.neteaseSongId!);
      if (payload == null) return null;
      if (payload.isInstrumental) {
        final inst =
            ParsedLyrics.instrumental(sourceLabel: 'NETEASE INSTRUMENTAL');
        await _cacheParsedResult(trackId, inst);
        return inst;
      }
      if (payload.syncedLrc == null) return null;
      final parsed = LrcParser.parse(
        payload.syncedLrc!,
        sourceLabel: 'NETEASE SYNCED',
      );
      await _cacheParsedResult(trackId, parsed);
      return parsed;
    }

    if (candidate.isInstrumental && !candidate.hasSynced && !candidate.hasPlain) {
      final inst = ParsedLyrics.instrumental(sourceLabel: 'LRCLIB INSTRUMENTAL');
      await _cacheParsedResult(trackId, inst);
      return inst;
    }

    final raw = candidate.hasSynced
        ? candidate.syncedLyrics!.trim()
        : (candidate.plainLyrics ?? '').trim();
    final label = candidate.hasSynced ? 'LRCLIB SYNCED' : 'LRCLIB PLAIN';
    final parsed = LrcParser.parse(raw, sourceLabel: label);
    await _cacheParsedResult(trackId, parsed);
    return parsed;
  }

  /// Manually marks/unmarks a track as Instrumental in SQLite.
  Future<ParsedLyrics?> setManualInstrumental(
    AudioTrack track, {
    required bool isInstrumental,
  }) async {
    if (isInstrumental) {
      final inst = ParsedLyrics.instrumental(sourceLabel: 'INSTRUMENTAL');
      await _cacheParsedResult(track.id, inst);
      return inst;
    }

    return getLyricsForTrack(
      track,
      forceRefresh: true,
      bypassInstrumentalHeuristic: true,
    );
  }

  /// Adjusts and persists timing offset in milliseconds (up to ±60s so
  /// YouTube MVs with long cinematic intros/outros sync effortlessly).
  Future<ParsedLyrics> updateOffsetMs(
    String trackId,
    ParsedLyrics current,
    int newOffsetMs,
  ) async {
    final clamped = newOffsetMs.clamp(-60000, 60000);
    final updated = current.copyWith(offsetMs: clamped);
    if (current.rawLrc != null) {
      await _repository.saveCachedLyrics(
        trackId: trackId,
        rawLrc: current.rawLrc!,
        sourceLabel: current.sourceLabel,
        isSynced: current.isSynced,
        isInstrumental: current.isInstrumental,
        offsetMs: clamped,
        translatedLrc: current.rawTranslatedLrc,
      );
    }
    return updated;
  }

  /// One-tap MV sync: aligns [line] to the current playback [position]
  /// (`offsetMs = line.timestamp - position`) and persists to SQLite.
  Future<ParsedLyrics> alignLineToPosition({
    required String trackId,
    required ParsedLyrics current,
    required LyricLine line,
    required Duration position,
  }) {
    final nextOffsetMs = line.timestamp.inMilliseconds - position.inMilliseconds;
    return updateOffsetMs(trackId, current, nextOffsetMs);
  }

  /// Runs FFmpeg leading-silence detection on demand to auto-align MV intros
  /// and saves the computed offset to SQLite.
  Future<({ParsedLyrics lyrics, int detectedOffsetMs})>
      autoAlignWithFfmpeg({
    required AudioTrack track,
    required ParsedLyrics current,
  }) async {
    if (track.isRemoteStream || !current.isSynced) {
      return (lyrics: current, detectedOffsetMs: 0);
    }
    final detected = await _autoAligner.detectIntroOffsetMs(
      audioFilePath: track.path,
      trackDurationSec: track.duration?.inSeconds ?? 0,
      matchedLyricsDurationSec: 0,
    );
    if (detected == 0) {
      return (lyrics: current, detectedOffsetMs: 0);
    }
    final updated = await updateOffsetMs(track.id, current, detected);
    return (lyrics: updated, detectedOffsetMs: detected);
  }

  /// Pure cross-provider selector comparing LRCLIB & NetEase candidates by
  /// synced status + duration proximity to [targetDurationSec].
  static ({ParsedLyrics lyrics, int durationSec})? pickBestCrossProviderMatch({
    required ({ParsedLyrics lyrics, int durationSec})? lrclib,
    required ({ParsedLyrics lyrics, int durationSec})? netease,
    required int targetDurationSec,
  }) {
    final candidates = [
      ?lrclib,
      ?netease,
    ];
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.first;

    int score(({ParsedLyrics lyrics, int durationSec}) item) {
      var s = 0;
      if (item.lyrics.isSynced) {
        s += 60;
      } else if (!item.lyrics.isEmpty) {
        s += 20;
      } else if (item.lyrics.isInstrumental) {
        s += 10;
      }
      if (targetDurationSec > 0 && item.durationSec > 0) {
        final diff = (item.durationSec - targetDurationSec).abs();
        if (diff <= 3) {
          s += 50;
        } else if (diff <= 6) {
          s += 30;
        } else if (diff <= 12) {
          s += 10;
        } else if (diff > 25) {
          s -= 25;
        }
      }
      return s;
    }

    candidates.sort((a, b) => score(b).compareTo(score(a)));
    return candidates.first;
  }

  /// Optional Gemini AI Audio-to-Lyrics (only when user explicitly triggers it).
  Future<AiLyricsResult> generateWithAi(AudioTrack track) async {
    final apiKey = await getSavedGeminiApiKey() ?? '';
    final result = await _aiService.generateSyncedLyricsFromAudio(
      track: track,
      apiKey: apiKey,
    );

    final lyrics = result.lyrics;
    if (lyrics != null) {
      await _cacheParsedResult(track.id, lyrics);
    }
    return result;
  }

  /// Optional Gemini AI Vietnamese bilingual translation.
  Future<({ParsedLyrics? lyrics, String? error})> translateWithAi(
    String trackId,
    ParsedLyrics current,
  ) async {
    final apiKey = await getSavedGeminiApiKey() ?? '';
    final res = await _aiService.translateLyricsToVietnamese(
      lyrics: current,
      apiKey: apiKey,
    );
    if (res.error != null || res.translatedLrc == null) {
      return (lyrics: null, error: res.error);
    }

    final updated = LrcParser.parse(
      current.rawLrc ?? '',
      sourceLabel: current.sourceLabel,
      offsetMs: current.offsetMs,
      rawTranslatedLrc: res.translatedLrc,
    );

    await _repository.saveCachedLyrics(
      trackId: trackId,
      rawLrc: current.rawLrc ?? '',
      sourceLabel: current.sourceLabel,
      isSynced: current.isSynced,
      isInstrumental: false,
      offsetMs: current.offsetMs,
      translatedLrc: res.translatedLrc,
    );

    return (lyrics: updated, error: null);
  }

  Future<void> _cacheParsedResult(String trackId, ParsedLyrics parsed) {
    return _repository.saveCachedLyrics(
      trackId: trackId,
      rawLrc: parsed.rawLrc ?? '',
      sourceLabel: parsed.sourceLabel,
      isSynced: parsed.isSynced,
      isInstrumental: parsed.isInstrumental,
      offsetMs: parsed.offsetMs,
      translatedLrc: parsed.rawTranslatedLrc,
    );
  }

  Future<String?> _readSidecarLrc(String audioFilePath) async {
    try {
      final base = p.withoutExtension(audioFilePath);
      final lrcFile = File('$base.lrc');
      if (await lrcFile.exists()) {
        return await lrcFile.readAsString();
      }
    } catch (_) {
      // Ignore filesystem errors.
    }
    return null;
  }

  String? _readEmbeddedLyrics(String audioFilePath) {
    try {
      final file = File(audioFilePath);
      if (!file.existsSync()) return null;
      final meta = readMetadata(file, getImage: false);
      final raw = meta.lyrics?.trim();
      return (raw != null && raw.isNotEmpty) ? raw : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<LyricsSearchCandidate>> _searchLrclibCandidates(
    String query,
  ) async {
    try {
      final uri = Uri.https('lrclib.net', '/api/search', {'q': query});
      final res = await _client
          .get(uri, headers: const {'User-Agent': 'EvalAudio/0.4'})
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return const [];

      final list = jsonDecode(res.body) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .take(5)
          .map(_candidateFromLrclibJson)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<List<LyricsSearchCandidate>> _searchNetEaseCandidates(
    String query,
  ) async {
    final songs = await _netease.searchSongs(query, limit: 5);
    return songs
        .map(
          (s) => LyricsSearchCandidate(
            trackName: s.title,
            artistName: s.artist,
            albumName: s.album,
            durationSeconds: s.durationSeconds,
            providerTag: 'NETEASE',
            isInstrumental: false,
            neteaseSongId: s.songId,
          ),
        )
        .toList(growable: false);
  }

  Future<({ParsedLyrics lyrics, int durationSec})?> _fetchFromLrclibSmart(
    AudioTrack track,
  ) async {
    final pair = extractCleanQueryPair(track);
    final cleanTitle = pair.title;
    final cleanArtist = pair.artist;
    final hasKnownArtist = pair.hasKnownArtist;
    if (cleanTitle.isEmpty) return null;
    final trackDurationSec = track.duration?.inSeconds ?? 0;

    try {
      if (hasKnownArtist) {
        final getParams = <String, String>{
          'track_name': cleanTitle,
          'artist_name': cleanArtist,
          if (trackDurationSec > 0) 'duration': trackDurationSec.toString(),
        };
        final getUri = Uri.https('lrclib.net', '/api/get', getParams);
        final res = await _client
            .get(getUri, headers: const {'User-Agent': 'EvalAudio/0.4'})
            .timeout(const Duration(seconds: 6));
        if (res.statusCode == 200) {
          final candidate = _candidateFromLrclibJson(
            jsonDecode(res.body) as Map<String, dynamic>,
          );
          final parsed = _parsedFromLrclibCandidate(candidate);
          if (parsed != null) {
            return (lyrics: parsed, durationSec: candidate.durationSeconds);
          }
        }
      }

      final queries = <String>[
        if (hasKnownArtist) '$cleanArtist $cleanTitle',
        cleanTitle,
      ];

      for (final q in queries) {
        final candidates = await _searchLrclibCandidates(q);
        if (candidates.isEmpty) continue;
        final best = _pickBestLrclibCandidate(candidates, trackDurationSec);
        if (best != null) {
          final parsed = _parsedFromLrclibCandidate(best);
          if (parsed != null) {
            return (lyrics: parsed, durationSec: best.durationSeconds);
          }
        }
      }
    } catch (_) {
      // Offline or timeout.
    }
    return null;
  }

  Future<({ParsedLyrics lyrics, int durationSec})?> _fetchFromNetEaseSmart(
    AudioTrack track,
  ) async {
    final pair = extractCleanQueryPair(track);
    final cleanTitle = pair.title;
    final cleanArtist = pair.artist;
    final hasKnownArtist = pair.hasKnownArtist;
    if (cleanTitle.isEmpty) return null;
    final trackDurationSec = track.duration?.inSeconds ?? 0;

    final queries = <String>[
      if (hasKnownArtist) '$cleanArtist $cleanTitle',
      cleanTitle,
    ];

    for (final q in queries) {
      final matches = await _netease.searchSongs(q, limit: 6);
      if (matches.isEmpty) continue;

      // Sort by duration proximity when duration is known.
      final sorted = List<NetEaseSongMatch>.from(matches);
      if (trackDurationSec > 0) {
        sorted.sort((a, b) {
          final diffA = (a.durationSeconds - trackDurationSec).abs();
          final diffB = (b.durationSeconds - trackDurationSec).abs();
          return diffA.compareTo(diffB);
        });
      }

      for (final candidate in sorted.take(2)) {
        final payload = await _netease.fetchLyricsById(candidate.songId);
        if (payload == null) continue;
        if (payload.isInstrumental) {
          return (
            lyrics: ParsedLyrics.instrumental(
              sourceLabel: 'NETEASE INSTRUMENTAL',
            ),
            durationSec: candidate.durationSeconds,
          );
        }
        if (payload.syncedLrc != null && payload.syncedLrc!.isNotEmpty) {
          final parsed = LrcParser.parse(
            payload.syncedLrc!,
            sourceLabel: 'NETEASE SYNCED',
          );
          if (!parsed.isEmpty) {
            return (lyrics: parsed, durationSec: candidate.durationSeconds);
          }
        }
      }
    }
    return null;
  }

  Future<ParsedLyrics?> _fetchFromLyricsOvh(AudioTrack track) async {
    final pair = extractCleanQueryPair(track);
    final cleanTitle = pair.title;
    final cleanArtist = pair.artist;
    if (cleanTitle.isEmpty || !pair.hasKnownArtist) {
      return null;
    }

    try {
      final uri = Uri.https(
        'api.lyrics.ovh',
        '/v1/${Uri.encodeComponent(cleanArtist)}/${Uri.encodeComponent(cleanTitle)}',
      );
      final res = await _client
          .get(uri, headers: const {'User-Agent': 'EvalAudio/0.4'})
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;

      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final raw = (decoded['lyrics'] as String?)?.trim();
      if (raw == null || raw.isEmpty) return null;
      return LrcParser.parse(raw, sourceLabel: 'LYRICS.OVH');
    } catch (_) {
      return null;
    }
  }

  LyricsSearchCandidate? _pickBestLrclibCandidate(
    List<LyricsSearchCandidate> candidates,
    int targetDurationSec,
  ) {
    LyricsSearchCandidate? best;
    var bestScore = -10000;

    for (final c in candidates) {
      var score = 0;
      if (c.hasSynced) {
        score += 50;
      } else if (c.hasPlain) {
        score += 20;
      } else if (c.isInstrumental) {
        score += 10;
      } else {
        continue;
      }

      if (targetDurationSec > 0 && c.durationSeconds > 0) {
        final diff = (c.durationSeconds - targetDurationSec).abs();
        if (diff <= 3) {
          score += 40;
        } else if (diff <= 7) {
          score += 20;
        } else if (diff > 25) {
          score -= 40;
        }
      }

      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    return best;
  }

  ParsedLyrics? _parsedFromLrclibCandidate(LyricsSearchCandidate c) {
    if (c.isInstrumental && !c.hasSynced && !c.hasPlain) {
      return ParsedLyrics.instrumental(sourceLabel: 'LRCLIB INSTRUMENTAL');
    }
    if (c.hasSynced) {
      return LrcParser.parse(c.syncedLyrics!, sourceLabel: 'LRCLIB SYNCED');
    }
    if (c.hasPlain) {
      return LrcParser.parse(c.plainLyrics!, sourceLabel: 'LRCLIB PLAIN');
    }
    return null;
  }

  LyricsSearchCandidate _candidateFromLrclibJson(Map<String, dynamic> item) {
    final durationNum = item['duration'] as num?;
    return LyricsSearchCandidate(
      trackName: ((item['trackName'] as String?) ?? '').trim(),
      artistName: ((item['artistName'] as String?) ?? '').trim(),
      albumName: ((item['albumName'] as String?) ?? '').trim(),
      durationSeconds: durationNum?.round() ?? 0,
      providerTag: 'LRCLIB',
      isInstrumental: (item['instrumental'] as bool?) ?? false,
      syncedLyrics: item['syncedLyrics'] as String?,
      plainLyrics: item['plainLyrics'] as String?,
    );
  }

  String _normalizeSearchText(String raw) {
    var cleaned = FilenameCleaner.cleanTitleOrName(raw);
    cleaned = cleaned.replaceAll(_featPattern, ' ');
    return cleaned.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  void dispose() {
    _client.close();
    _netease.dispose();
    _aiService.dispose();
  }
}
