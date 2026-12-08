import 'dart:convert';
import 'dart:io';

import 'package:app_web_ui/services/api_client.dart';
import 'package:app_web_ui/services/subtitle_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.docs);
  final String docs;
  @override
  Future<String?> getApplicationDocumentsPath() async => docs;
}

// A backend id for a Wyzie track is long: it carries the download link.
final _wyzieId = 'wz.${base64Url.encode(utf8.encode(
  'https://sub.wyzie.io/c/abc123/id/1955024019?format=srt&encoding=UTF-8'
  '&tok=${'x' * 120}&lang=en',
)).replaceAll('=', '')}';

/// The backend's /subtitles routes.
class _Backend {
  late HttpServer server;
  final requests = <Uri>[];
  final auth = <String?>[];
  int searchStatus = 200;
  int fileRequests = 0;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests.add(req.uri);
      auth.add(req.headers.value('authorization'));
      final res = req.response;
      if (req.uri.path == '/subtitles') {
        res.statusCode = searchStatus;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'items': [
            {
              'id': _wyzieId,
              'source': 'wyzie',
              'release': 'Inception.2010.1080p',
              'downloads': 900,
              'hearingImpaired': false,
            },
            {
              'id': '222',
              'source': 'opensubtitles',
              'fileId': 222,
              'release': 'Inception.BluRay',
              'downloads': 50,
              'hearingImpaired': true,
            },
          ],
        }));
      } else if (req.uri.path.startsWith('/subtitles/file/')) {
        fileRequests++;
        res.headers.contentType = ContentType.text;
        res.write('1\r\n00:00:01,500 --> 00:00:03,000\r\nWe need to go deeper.\r\n');
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
  }
}

void main() {
  late _Backend backend;
  late Directory docs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('subs_test');
    PathProviderPlatform.instance = _FakePaths(docs.path);
    backend = _Backend();
    await backend.start();
    ApiClient.instance.dio.options.baseUrl =
        'http://127.0.0.1:${backend.server.port}';
    await ApiClient.instance.setTokens('test-access', 'test-refresh');
  });

  tearDown(() async {
    await backend.server.close(force: true);
    await docs.delete(recursive: true);
  });

  test('tracks come from the backend, Wyzie first, with Wyzie listed', () async {
    final tracks = await SubtitleService.instance.englishTracks(
      tmdbId: 27205,
      mediaType: 'movie',
    );
    expect(tracks.map((t) => t.label), [
      'English (Wyzie)',
      'English (OpenSubtitles)',
    ]);
    expect(tracks.first.release, 'Inception.2010.1080p');
    final search = backend.requests.single;
    expect(search.queryParameters['v'], '2');
    expect(search.queryParameters['tmdbId'], '27205');
    expect(backend.auth.single, 'Bearer test-access');
  });

  test('a TV episode sends its season and episode', () async {
    await SubtitleService.instance.serverTracks(
      tmdbId: 1399,
      mediaType: 'tv',
      season: 2,
      episode: 5,
    );
    final q = backend.requests.single.queryParameters;
    expect([q['mediaType'], q['season'], q['episode']], ['tv', '2', '5']);
  });

  test('a backend track downloads through the backend as WebVTT, once',
      () async {
    final tracks = await SubtitleService.instance.serverTracks(
      tmdbId: 27205,
      mediaType: 'movie',
    );
    final vtt = await SubtitleService.instance.vttForTrack(tracks.first);
    expect(vtt, startsWith('WEBVTT'));
    expect(vtt, contains('00:00:01.500 --> 00:00:03.000\nWe need to go deeper.'));
    expect(backend.requests.last.path, '/subtitles/file/$_wyzieId');
    // Kept on disk under a short file name despite the long id.
    final cached = Directory('${docs.path}/subtitle_cache').listSync();
    expect(cached, hasLength(1));
    expect(cached.single.uri.pathSegments.last.length, lessThan(100));
    // Asking again doesn't download again.
    await SubtitleService.instance.vttForTrack(tracks.first);
    expect(backend.fileRequests, 1);
  });

  test('a backend error gives no backend tracks (so the direct path runs)',
      () async {
    backend.searchStatus = 500;
    final tracks = await SubtitleService.instance.serverTracks(
      tmdbId: 1,
      mediaType: 'movie',
    );
    expect(tracks, isEmpty);
  });

  test('signed out: the backend is not asked', () async {
    await ApiClient.instance.clearTokens();
    final tracks = await SubtitleService.instance.serverTracks(
      tmdbId: 1,
      mediaType: 'movie',
    );
    expect(tracks, isEmpty);
    expect(backend.requests, isEmpty);
  });
}
