import 'dart:convert';
import 'dart:io';

import 'package:app_web_ui/services/api_client.dart';
import 'package:app_web_ui/services/config.dart';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _slog(String msg) {
  if (kDebugMode) debugPrint('[SUBS] $msg');
}

/// Decode a subtitle file's raw bytes. SRT files come in UTF-8 (with or
/// without BOM), UTF-16 (common from Windows tools) or Windows-1252/Latin-1
/// (most older releases); a plain lossy UTF-8 decode turns UTF-16 into
/// unreadable text and every accented Latin-1 character into `�`.
String decodeSubtitleBytes(List<int> bytes) {
  if (bytes.length >= 2) {
    final le = bytes[0] == 0xFF && bytes[1] == 0xFE;
    final be = bytes[0] == 0xFE && bytes[1] == 0xFF;
    if (le || be) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add(le
            ? bytes[i] | (bytes[i + 1] << 8)
            : (bytes[i] << 8) | bytes[i + 1]);
      }
      return String.fromCharCodes(units);
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// True if [text] is clearly an HTML page rather than a subtitle file.
bool looksLikeHtml(String text) {
  final t = text.trimLeft().toLowerCase();
  return t.startsWith('<!doctype') || t.startsWith('<html');
}

/// Where a subtitle track comes from.
enum SubtitleSource { yify, openSubtitles, wyzie }

/// One subtitle entry scraped from yifysubtitles.ch for a title.
class YifySubtitle {
  final String language; // e.g. "English"
  final String langCode; // e.g. "en"
  final int rating;
  final String zipUrl; // https://yifysubtitles.ch/subtitle/<slug>.zip

  const YifySubtitle({
    required this.language,
    required this.langCode,
    required this.rating,
    required this.zipUrl,
  });
}

/// A subtitle track the player can list and select, regardless of provider.
/// [key] is a stable, unique selection id; the player keys its active-track
/// state off it. Resolve the actual VTT with [SubtitleService.vttForTrack].
class SubtitleTrack {
  final String key;
  final String language; // "English"
  final String langCode; // "en"
  final SubtitleSource source;
  final int rank; // YIFY rating or download count (desc sort)
  final String? zipUrl; // YIFY
  final int? fileId; // OpenSubtitles file_id (fetched directly)
  final String? serverId; // fetched through our backend instead
  final String? release; // release name (extra context)

  const SubtitleTrack({
    required this.key,
    required this.language,
    required this.langCode,
    required this.source,
    required this.rank,
    this.zipUrl,
    this.fileId,
    this.serverId,
    this.release,
  });

  /// Display label, e.g. "English (OpenSubtitles)".
  String get label {
    final tag = switch (source) {
      SubtitleSource.yify => 'YIFY',
      SubtitleSource.openSubtitles => 'OpenSubtitles',
      SubtitleSource.wyzie => 'Wyzie',
    };
    return '$language ($tag)';
  }
}

/// Fetches subtitles from yifysubtitles.ch by IMDb id (the approach the
/// `yify-subs` npm package uses) and turns the downloaded SRT into WebVTT
/// that `video_player` can render directly — so subtitles no longer depend
/// on whatever the embed iframe happened to expose.
class SubtitleService {
  SubtitleService._();
  static final SubtitleService instance = SubtitleService._();

  static const String _yifyBase = 'https://yifysubtitles.ch';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 12),
      followRedirects: true,
      headers: {
        // yifysubtitles serves a different (sometimes blocking) page to
        // non-browser user agents.
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/120.0 Safari/537.36',
      },
    ),
  );

  // imdb-id → scraped subtitle list, cached for the session.
  final Map<String, List<YifySubtitle>> _listCache = {};
  // track key (zip url / "os:<fileId>") → converted VTT text, session-cached.
  final Map<String, String> _vttCache = {};
  // track key → download in progress, so two requests for the same track
  // (the player's auto-pick and a user tap) share one download — each
  // OpenSubtitles download counts against the daily quota.
  final Map<String, Future<String?>> _vttInflight = {};

  // --- OpenSubtitles REST (api.opensubtitles.com) -------------------------
  // Default base; login may hand back a per-user base_url we should switch to.
  String _osBaseUrl = 'https://api.opensubtitles.com/api/v1';
  String? _osToken; // JWT from login — raises the daily download quota.
  // search-params signature → english tracks, cached for the session.
  final Map<String, List<SubtitleTrack>> _osSearchCache = {};
  // Persisted-session state. OpenSubtitles issues a ~24h token and rate-limits
  // /login, so we must cache the token across launches and reuse it rather
  // than logging in on every cold start (doing so gets throttled, drops us to
  // the anonymous 5/day quota, and silently breaks downloads).
  static const String _kOsToken = 'os_jwt_token';
  static const String _kOsTokenAt = 'os_jwt_token_at_ms';
  static const String _kOsBase = 'os_base_url';
  static const Duration _osTokenTtl = Duration(hours: 23);
  bool _osSessionLoaded = false;
  Future<void>? _osLoginFuture; // dedupes concurrent logins
  DateTime? _osLoginFailedAt; // cooldown so failures don't spam /login

  bool get _osEnabled => openSubtitlesApiKey.isNotEmpty;

  Map<String, String> get _osHeaders => {
        'Api-Key': openSubtitlesApiKey,
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'User-Agent': openSubtitlesUserAgent,
        if (_osToken != null) 'Authorization': 'Bearer $_osToken',
      };

  /// Resolve a title's IMDb id from TMDB external_ids. yify is keyed by IMDb,
  /// not TMDB. Works for movies; TV returns the show-level id (yify rarely
  /// has per-episode subs, so TV mostly falls back to iframe-captured subs).
  Future<String?> imdbIdFor(int tmdbId, String mediaType) async {
    try {
      final path = mediaType == 'tv' ? 'tv' : 'movie';
      final res = await _dio.get(
        'https://api.themoviedb.org/3/$path/$tmdbId/external_ids',
        queryParameters: {'api_key': tmdbApiKey},
      );
      final id = res.data['imdb_id'] as String?;
      _slog('imdbIdFor($tmdbId,$mediaType) -> $id');
      if (id == null || id.isEmpty) return null;
      return id;
    } catch (e) {
      _slog('imdbIdFor($tmdbId,$mediaType) FAILED: $e');
      return null;
    }
  }

  /// Scrape every subtitle row for an IMDb id, sorted best-rated first.
  Future<List<YifySubtitle>> listForImdb(String imdbId) async {
    if (_listCache.containsKey(imdbId)) return _listCache[imdbId]!;
    final out = <YifySubtitle>[];
    try {
      final res = await _dio.get(
        '$_yifyBase/movie-imdb/$imdbId',
        options: Options(
          responseType: ResponseType.plain,
          headers: {'Referer': '$_yifyBase/'},
        ),
      );
      final body = res.data.toString();
      // Diagnose Cloudflare / bot-challenge interstitials: the real listing
      // contains "sub-lang"; a challenge page won't.
      final challenged = !body.contains('sub-lang') &&
          (body.toLowerCase().contains('cloudflare') ||
              body.toLowerCase().contains('captcha') ||
              body.toLowerCase().contains('just a moment') ||
              body.toLowerCase().contains('attention required'));
      _slog('listForImdb($imdbId) status=${res.statusCode} '
          'len=${body.length} hasSubLang=${body.contains('sub-lang')} '
          'challenged=$challenged');
      final doc = html_parser.parse(body);
      for (final row in doc.querySelectorAll('tr')) {
        final link = row.querySelector('a[href*="/subtitles/"]');
        if (link == null) continue;
        final href = link.attributes['href'];
        if (href == null || !href.contains('/subtitles/')) continue;
        final slug = href.split('/subtitles/').last.trim();
        if (slug.isEmpty) continue;

        // Language: prefer the dedicated cell, else infer from the slug.
        final langEl = row.querySelector('.sub-lang');
        final language =
            (langEl?.text.trim().isNotEmpty ?? false)
                ? langEl!.text.trim()
                : _languageFromSlug(slug);
        final ratingEl =
            row.querySelector('.rating-cell') ??
            row.querySelector('span.label');
        final rating =
            int.tryParse(
              (ratingEl?.text ?? '').replaceAll(RegExp(r'\D'), ''),
            ) ??
            0;

        out.add(
          YifySubtitle(
            language: language,
            langCode: _codeForLanguage(language),
            rating: rating,
            zipUrl: '$_yifyBase/subtitle/$slug.zip',
          ),
        );
      }
    } catch (e) {
      _slog('listForImdb($imdbId) FAILED: $e');
    }
    out.sort((a, b) => b.rating.compareTo(a.rating));
    _slog('listForImdb($imdbId) parsed ${out.length} subs '
        '(${out.where((s) => s.langCode == 'en').length} english)');
    _listCache[imdbId] = out;
    return out;
  }

  /// English subtitles for a known IMDb id (best-rated first). Preferred over
  /// [englishForTitle] when the caller already has the id (the TMDB movie
  /// detail response includes `imdb_id`), avoiding a second TMDB request.
  Future<List<YifySubtitle>> englishForImdb(String imdbId) async {
    final all = await listForImdb(imdbId);
    return all.where((s) => s.langCode == 'en').toList();
  }

  /// Convenience: resolve imdb then return only the English subtitles
  /// (best-rated first). Empty if none / lookup failed.
  Future<List<YifySubtitle>> englishForTitle(
    int tmdbId,
    String mediaType,
  ) async {
    final imdb = await imdbIdFor(tmdbId, mediaType);
    if (imdb == null) return const [];
    return englishForImdb(imdb);
  }

  /// Unified English subtitle tracks for a title. Searching is free; the
  /// returned tracks are only downloaded when the player selects one.
  ///
  /// Asks our backend first: it searches Wyzie Subs (several subtitle sites,
  /// 1,000 requests a day) and OpenSubtitles on the server's account, and
  /// keeps the Wyzie key off the device. Only if the backend can't be
  /// reached or finds nothing does it fall back to calling YIFY (movies
  /// only) and OpenSubtitles (movies and TV episodes) from here, whose
  /// shared account allows only ~20 downloads a day.
  Future<List<SubtitleTrack>> englishTracks({
    String? imdbId,
    int? tmdbId,
    String mediaType = 'movie',
    int? seasonNumber,
    int? episodeNumber,
  }) async {
    final isEpisode =
        mediaType == 'tv' && seasonNumber != null && episodeNumber != null;
    if (tmdbId != null && (mediaType != 'tv' || isEpisode)) {
      final server = await serverTracks(
        tmdbId: tmdbId,
        mediaType: mediaType,
        season: seasonNumber,
        episode: episodeNumber,
      );
      if (server.isNotEmpty) return server;
    }
    var imdb = imdbId;
    if ((imdb == null || imdb.isEmpty) && tmdbId != null) {
      imdb = await imdbIdFor(tmdbId, mediaType);
    }

    final results = await Future.wait<List<SubtitleTrack>>([
      // YIFY: movies only — its /movie-imdb endpoint 404s for TV shows.
      (mediaType != 'tv' && imdb != null && imdb.isNotEmpty)
          ? englishForImdb(imdb).then(
              (l) => l.map(_trackFromYify).toList(),
            )
          : Future.value(const <SubtitleTrack>[]),
      // OpenSubtitles: movies and TV episodes.
      _osSearchEnglish(
        imdbId: imdb,
        season: isEpisode ? seasonNumber : null,
        episode: isEpisode ? episodeNumber : null,
      ),
    ]);
    return [...results[0], ...results[1]];
  }

  /// Resolve a track to WebVTT, dispatching to the right provider. Cached,
  /// and concurrent requests for the same track share one download.
  Future<String?> vttForTrack(SubtitleTrack t) {
    return _vttInflight[t.key] ??= _vttForTrackUncached(t).whenComplete(() {
      _vttInflight.remove(t.key);
    });
  }

  Future<String?> _vttForTrackUncached(SubtitleTrack t) {
    if (t.serverId != null) return _serverVtt(t.serverId!);
    switch (t.source) {
      case SubtitleSource.yify:
        return vttForZip(t.zipUrl!);
      case SubtitleSource.openSubtitles:
        return _osVttForFile(t.fileId!);
      case SubtitleSource.wyzie:
        return Future.value(); // Wyzie tracks only come from the backend.
    }
  }

  // --- Through our backend (Wyzie Subs first, then OpenSubtitles) ---------
  // A slow backend shouldn't hold up the direct fallback for long.
  static const Duration _serverTimeout = Duration(seconds: 12);

  /// English tracks from the backend, best first. Empty if signed out, the
  /// backend is unreachable, or it found nothing.
  Future<List<SubtitleTrack>> serverTracks({
    required int tmdbId,
    required String mediaType,
    int? season,
    int? episode,
  }) async {
    if (!ApiClient.instance.isAuthenticated) return const [];
    try {
      final res = await ApiClient.instance.dio
          .get(
            '/subtitles',
            queryParameters: {
              'tmdbId': tmdbId,
              'mediaType': mediaType,
              if (mediaType == 'tv') 'season': season,
              if (mediaType == 'tv') 'episode': episode,
              'v': 2, // Lists Wyzie tracks too.
            },
          )
          .timeout(_serverTimeout);
      final items = (res.data['items'] as List?) ?? const [];
      final out = <SubtitleTrack>[];
      for (final raw in items) {
        final item = raw as Map;
        final id = item['id'];
        if (id is! String || id.isEmpty) continue;
        out.add(
          SubtitleTrack(
            key: 'srv:$id',
            language: 'English',
            langCode: 'en',
            source: item['source'] == 'wyzie'
                ? SubtitleSource.wyzie
                : SubtitleSource.openSubtitles,
            rank: (item['downloads'] as num?)?.toInt() ?? 0,
            serverId: id,
            release: item['release'] as String?,
          ),
        );
      }
      _slog('server search($mediaType $tmdbId s=$season e=$episode) '
          '-> ${out.length} tracks');
      return out;
    } catch (e) {
      _slog('server search($mediaType $tmdbId) FAILED: $e');
      return const [];
    }
  }

  /// Download a backend track's file and convert it to WebVTT. Kept on disk
  /// like OpenSubtitles files, since downloads count against daily limits.
  Future<String?> _serverVtt(String id) async {
    final cacheKey = 'srv:$id';
    final mem = _vttCache[cacheKey];
    if (mem != null) return mem;
    final disk = await _readDiskVtt(cacheKey);
    if (disk != null) return _vttCache[cacheKey] = disk;
    try {
      final res = await ApiClient.instance.dio
          .get<String>(
            '/subtitles/file/${Uri.encodeComponent(id)}',
            options: Options(responseType: ResponseType.plain),
          )
          .timeout(_serverTimeout);
      final body = res.data ?? '';
      if (looksLikeHtml(body) || !body.contains('-->')) {
        _slog('server file: payload not a subtitle');
        return null;
      }
      final vtt = body.trimLeft().startsWith('WEBVTT') ? body : srtToVtt(body);
      _vttCache[cacheKey] = vtt;
      await _writeDiskVtt(cacheKey, vtt);
      return vtt;
    } catch (e) {
      _slog('server file FAILED: $e');
      return null;
    }
  }

  SubtitleTrack _trackFromYify(YifySubtitle s) => SubtitleTrack(
        key: s.zipUrl,
        language: s.language,
        langCode: s.langCode,
        source: SubtitleSource.yify,
        rank: s.rating,
        zipUrl: s.zipUrl,
      );

  /// Strip the "tt" + leading zeros from an IMDb id → the numeric form the
  /// OpenSubtitles API expects (tt0099685 → "99685"). null if not an id.
  String? _imdbNumeric(String? imdb) {
    if (imdb == null) return null;
    final digits = imdb.replaceAll(RegExp(r'\D'), '');
    return int.tryParse(digits)?.toString();
  }

  /// Restore a persisted JWT (if still fresh) from disk into memory, once.
  Future<void> _loadOsSession() async {
    if (_osSessionLoaded) return;
    _osSessionLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final tok = prefs.getString(_kOsToken);
      final atMs = prefs.getInt(_kOsTokenAt);
      final base = prefs.getString(_kOsBase);
      if (tok != null && tok.isNotEmpty && atMs != null) {
        final age = DateTime.now()
            .difference(DateTime.fromMillisecondsSinceEpoch(atMs));
        if (age < _osTokenTtl) {
          _osToken = tok;
          if (base != null && base.isNotEmpty) _osBaseUrl = base;
          _slog('OS session restored from disk (age=${age.inMinutes}m)');
        } else {
          _slog('OS stored token expired (age=${age.inHours}h)');
        }
      }
    } catch (e) {
      _slog('OS session load failed: $e');
    }
  }

  Future<void> _persistOsSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tok = _osToken;
      if (tok != null) {
        await prefs.setString(_kOsToken, tok);
        await prefs.setInt(_kOsTokenAt, DateTime.now().millisecondsSinceEpoch);
        await prefs.setString(_kOsBase, _osBaseUrl);
      } else {
        await prefs.remove(_kOsToken);
        await prefs.remove(_kOsTokenAt);
      }
    } catch (_) {}
  }

  /// Ensure we hold a usable JWT, reusing a disk-persisted one across launches.
  /// Logs in only when there's no valid token (OpenSubtitles rate-limits
  /// /login). Anonymous use still works — it's just capped at 5 downloads/day.
  Future<void> _osEnsureLogin() async {
    if (!_osEnabled) return;
    await _loadOsSession();
    if (_osToken != null) return;
    if (openSubtitlesUsername.isEmpty || openSubtitlesPassword.isEmpty) return;
    // Back off after a failed login so we don't hammer (and get throttled by)
    // the endpoint on every request.
    if (_osLoginFailedAt != null &&
        DateTime.now().difference(_osLoginFailedAt!) <
            const Duration(minutes: 5)) {
      return;
    }
    _osLoginFuture ??= _doOsLogin();
    await _osLoginFuture;
    _osLoginFuture = null;
  }

  /// Token was rejected (401) — drop it and log in fresh once.
  Future<void> _osRelogin() async {
    _osToken = null;
    _osLoginFailedAt = null; // an explicit 401 warrants an immediate retry
    await _persistOsSession(); // clears the stored (dead) token
    _osLoginFuture ??= _doOsLogin();
    await _osLoginFuture;
    _osLoginFuture = null;
  }

  Future<void> _doOsLogin() async {
    try {
      final res = await _dio.post(
        '$_osBaseUrl/login',
        data: {
          'username': openSubtitlesUsername,
          'password': openSubtitlesPassword,
        },
        options: Options(headers: _osHeaders),
      );
      final tok = res.data['token'] as String?;
      if (tok != null && tok.isNotEmpty) {
        _osToken = tok;
        final base = res.data['base_url'] as String?;
        if (base != null && base.isNotEmpty) {
          _osBaseUrl = 'https://$base/api/v1';
        }
        _osLoginFailedAt = null;
        await _persistOsSession();
        _slog('OS login OK (base=$_osBaseUrl)');
      } else {
        _osLoginFailedAt = DateTime.now();
        _slog('OS login: no token in response');
      }
    } catch (e) {
      _osLoginFailedAt = DateTime.now();
      _slog('OS login FAILED: $e');
    }
  }

  /// Search OpenSubtitles for English tracks. For movies pass [imdbId]; for TV
  /// pass the show's [imdbId] as parent plus [season]/[episode]. Search does
  /// NOT count against the download quota.
  Future<List<SubtitleTrack>> _osSearchEnglish({
    String? imdbId,
    int? season,
    int? episode,
  }) async {
    if (!_osEnabled) return const [];
    final numeric = _imdbNumeric(imdbId);
    if (numeric == null) return const [];
    final isEpisode = season != null && episode != null;
    final cacheKey = isEpisode ? '$numeric:s$season:e$episode' : numeric;
    if (_osSearchCache.containsKey(cacheKey)) return _osSearchCache[cacheKey]!;

    final params = <String, dynamic>{
      'languages': 'en',
      'order_by': 'download_count',
      'order_direction': 'desc',
      if (isEpisode) ...{
        'parent_imdb_id': numeric,
        'season_number': season,
        'episode_number': episode,
        'type': 'episode',
      } else ...{
        'imdb_id': numeric,
        'type': 'movie',
      },
    };

    // Two attempts: a 401 means the cached token is dead, so re-login + retry.
    for (var attempt = 0; attempt < 2; attempt++) {
      await _osEnsureLogin();
      try {
        final res = await _dio.get(
          '$_osBaseUrl/subtitles',
          queryParameters: params,
          options: Options(headers: _osHeaders),
        );
        final out = <SubtitleTrack>[];
        final data = res.data['data'] as List? ?? const [];
        for (final item in data) {
          final attrs = (item as Map)['attributes'] as Map?;
          if (attrs == null) continue;
          if ((attrs['language'] as String?)?.toLowerCase() != 'en') continue;
          final files = attrs['files'] as List? ?? const [];
          if (files.isEmpty) continue;
          final rawId = (files.first as Map)['file_id'];
          if (rawId is! num) continue;
          final fileId = rawId.toInt();
          out.add(
            SubtitleTrack(
              key: 'os:$fileId',
              language: 'English',
              langCode: 'en',
              source: SubtitleSource.openSubtitles,
              rank: (attrs['download_count'] as num?)?.toInt() ?? 0,
              fileId: fileId,
              release: attrs['release'] as String?,
            ),
          );
        }
        out.sort((a, b) => b.rank.compareTo(a.rank));
        _slog('OS search($cacheKey) -> ${out.length} english tracks');
        _osSearchCache[cacheKey] = out; // cache only successful responses
        return out;
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        _slog('OS search($cacheKey) FAILED: $code');
        if (code == 401 && attempt == 0) {
          await _osRelogin();
          continue;
        }
        return const [];
      } catch (e) {
        _slog('OS search($cacheKey) FAILED: $e');
        return const [];
      }
    }
    return const [];
  }

  /// Request a temporary download link for an OpenSubtitles file_id, fetch the
  /// SRT, and convert to WebVTT. This is the call that consumes daily quota, so
  /// results are cached to disk — re-watching a title never re-downloads.
  Future<String?> _osVttForFile(int fileId) async {
    if (!_osEnabled) return null;
    final cacheKey = 'os:$fileId';
    final mem = _vttCache[cacheKey];
    if (mem != null) return mem;
    final disk = await _readDiskVtt(cacheKey);
    if (disk != null) {
      _vttCache[cacheKey] = disk;
      _slog('OS download file=$fileId served from disk cache');
      return disk;
    }
    // Two attempts: a 401 means the cached token is dead, so re-login + retry.
    for (var attempt = 0; attempt < 2; attempt++) {
      await _osEnsureLogin();
      try {
        final res = await _dio.post(
          '$_osBaseUrl/download',
          data: {'file_id': fileId, 'sub_format': 'srt'},
          options: Options(headers: _osHeaders),
        );
        final link = res.data['link'] as String?;
        _slog('OS download file=$fileId remaining=${res.data['remaining']} '
            'link=${link != null}');
        if (link == null || link.isEmpty) return null; // e.g. quota exhausted
        final sub = await _dio.get<String>(
          link,
          options: Options(responseType: ResponseType.plain),
        );
        final body = sub.data ?? '';
        if (looksLikeHtml(body) || !body.contains('-->')) {
          _slog('OS download file=$fileId: payload not a subtitle');
          return null;
        }
        final vtt =
            body.trimLeft().startsWith('WEBVTT') ? body : srtToVtt(body);
        _vttCache[cacheKey] = vtt;
        await _writeDiskVtt(cacheKey, vtt);
        return vtt;
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        _slog('OS download file=$fileId FAILED: $code');
        if (code == 401 && attempt == 0) {
          await _osRelogin();
          continue;
        }
        return null;
      } catch (e) {
        _slog('OS download file=$fileId FAILED: $e');
        return null;
      }
    }
    return null;
  }

  // --- on-disk VTT cache (survives app restarts; conserves OS quota) -------
  Future<Directory?> _vttCacheDir() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/subtitle_cache');
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }

  String _diskName(String cacheKey) {
    final name = cacheKey.replaceAll(RegExp(r'[^A-Za-z0-9]'), '_');
    if (name.length <= 100) return '$name.vtt';
    // File names have a length limit, and backend ids for Wyzie tracks are
    // long, so those are shortened with a hash (two 32-bit FNV-1a passes).
    var a = 0x811c9dc5, b = 0x050c5d1f;
    for (final c in cacheKey.codeUnits) {
      a = ((a ^ c) * 0x01000193) & 0xFFFFFFFF;
      b = ((b ^ c) * 0x01000193 + 1) & 0xFFFFFFFF;
    }
    return '${name.substring(0, 40)}_${a.toRadixString(16)}'
        '${b.toRadixString(16)}.vtt';
  }

  Future<String?> _readDiskVtt(String cacheKey) async {
    try {
      final dir = await _vttCacheDir();
      if (dir == null) return null;
      final f = File('${dir.path}/${_diskName(cacheKey)}');
      if (await f.exists()) {
        final s = await f.readAsString();
        if (s.contains('-->')) return s;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _writeDiskVtt(String cacheKey, String vtt) async {
    try {
      final dir = await _vttCacheDir();
      if (dir == null) return;
      await File('${dir.path}/${_diskName(cacheKey)}').writeAsString(vtt);
    } catch (_) {}
  }

  /// Download a yify subtitle zip, extract the first .srt inside, and return
  /// it converted to WebVTT. Cached per zip URL.
  Future<String?> vttForZip(String zipUrl) async {
    if (_vttCache.containsKey(zipUrl)) return _vttCache[zipUrl];
    try {
      // yifysubtitles 403s the zip without a same-site Referer.
      final res = await _dio.get<List<int>>(
        zipUrl,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'Referer': '$_yifyBase/'},
        ),
      );
      final bytes = res.data;
      _slog('vttForZip status=${res.statusCode} bytes=${bytes?.length ?? 0}');
      if (bytes == null || bytes.isEmpty) return null;
      final Archive archive;
      try {
        archive = ZipDecoder().decodeBytes(bytes);
      } catch (e) {
        // Not a real zip — almost always an HTML 403/challenge page.
        _slog('vttForZip NOT A ZIP (likely blocked HTML): $e');
        return null;
      }
      ArchiveFile? srt;
      for (final f in archive.files) {
        if (f.isFile && f.name.toLowerCase().endsWith('.srt')) {
          srt = f;
          break;
        }
      }
      if (srt == null) {
        _slog('vttForZip no .srt in zip (files: '
            '${archive.files.map((f) => f.name).join(', ')})');
        return null;
      }
      final srtText = decodeSubtitleBytes(srt.content as List<int>);
      if (!srtText.contains('-->')) {
        _slog('vttForZip extracted file has no cues (not an SRT)');
        return null;
      }
      final vtt = srtToVtt(srtText);
      _slog('vttForZip OK: srt=${srt.name} vttLen=${vtt.length}');
      _vttCache[zipUrl] = vtt;
      return vtt;
    } catch (e) {
      _slog('vttForZip FAILED: $e');
      return null;
    }
  }

  /// SRT→WebVTT conversion that rebuilds every cue in the strict form
  /// video_player's parser needs (`HH:MM:SS.mmm --> HH:MM:SS.mmm`, one blank
  /// line between cues). Real-world SRT files vary in ways that parser
  /// rejects or mis-groups: one-digit hours, 1–2 digit milliseconds, `-->`
  /// without surrounding spaces, trailing `X1:… Y2:…` coordinates, missing
  /// blank lines between cues, and `{\an8}` positioning tags.
  String srtToVtt(String srt) {
    var text = srt.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
      text = text.substring(1);
    }
    final timing = RegExp(
      r'^\s*(\d+):(\d{1,2}):(\d{1,2})(?:[,.](\d{1,3}))?\s*-->\s*'
      r'(\d+):(\d{1,2}):(\d{1,2})(?:[,.](\d{1,3}))?',
    );
    final index = RegExp(r'^\s*\d+\s*$');
    final assTag = RegExp(r'\{\\[^}]*\}');

    final out = StringBuffer('WEBVTT\n\n');
    String? range;
    var lines = <String>[];
    void flush() {
      // A bare number right before the next timing line is that cue's
      // index, not text (files that skip the blank line between cues).
      if (lines.isNotEmpty && index.hasMatch(lines.last)) lines.removeLast();
      final body = lines
          .map((l) => l.replaceAll(assTag, '').trimRight())
          .where((l) => l.trim().isNotEmpty)
          .join('\n');
      if (range != null && body.isNotEmpty) out.write('$range\n$body\n\n');
      lines = <String>[];
    }

    for (final line in text.split('\n')) {
      final m = timing.firstMatch(line);
      if (m == null) {
        lines.add(line);
        continue;
      }
      flush();
      range = '${_vttTime(m, 1)} --> ${_vttTime(m, 5)}';
    }
    flush();
    return out.toString();
  }

  /// Format the SRT timestamp captured at groups [g]..[g+3] of [m] as a
  /// normalized `HH:MM:SS.mmm` (the fraction is right-padded: `,5` = 500ms).
  String _vttTime(RegExpMatch m, int g) {
    final frac = (m.group(g + 3) ?? '0').padRight(3, '0');
    final d = Duration(
      hours: int.parse(m.group(g)!),
      minutes: int.parse(m.group(g + 1)!),
      seconds: int.parse(m.group(g + 2)!),
      milliseconds: int.parse(frac),
    );
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:'
        '${two(d.inSeconds % 60)}.'
        '${(d.inMilliseconds % 1000).toString().padLeft(3, '0')}';
  }

  String _languageFromSlug(String slug) {
    // slug e.g. "the-dark-knight-2008-english-yify-12345" → "english"
    final m = RegExp(r'-([a-z]+)-yify-', caseSensitive: false).firstMatch(slug);
    if (m != null) {
      final w = m.group(1)!;
      return w.isEmpty ? 'Unknown' : '${w[0].toUpperCase()}${w.substring(1)}';
    }
    return 'Unknown';
  }

  String _codeForLanguage(String language) {
    const map = {
      'english': 'en',
      'spanish': 'es',
      'french': 'fr',
      'german': 'de',
      'italian': 'it',
      'portuguese': 'pt',
      'brazilian portuguese': 'pt',
      'russian': 'ru',
      'chinese': 'zh',
      'chinese bg code': 'zh',
      'japanese': 'ja',
      'korean': 'ko',
      'arabic': 'ar',
      'hindi': 'hi',
      'turkish': 'tr',
      'dutch': 'nl',
      'polish': 'pl',
      'swedish': 'sv',
      'indonesian': 'id',
      'thai': 'th',
      'vietnamese': 'vi',
      'persian': 'fa',
      'farsi/persian': 'fa',
    };
    return map[language.trim().toLowerCase()] ?? language.trim().toLowerCase();
  }
}
