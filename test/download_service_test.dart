import 'dart:io';

import 'package:app_web_ui/services/download_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePaths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _FakePaths(this.docs);
  final String docs;
  @override
  Future<String?> getApplicationDocumentsPath() async => docs;
}

/// A CDN stand-in: 20 segments, refuses Dart's default User-Agent.
class _Cdn {
  late HttpServer server;
  final segRequests = <String>[];
  int Function(String seg, int attempt) status = (_, __) => 200;
  final _attempts = <String, int>{};

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final ua = req.headers.value('user-agent') ?? '';
      final name = req.uri.pathSegments.last;
      var code = ua.startsWith('Dart/') ? 403 : 200;
      if (name.endsWith('.ts')) {
        segRequests.add(name);
        final n = _attempts[name] = (_attempts[name] ?? 0) + 1;
        if (code == 200) code = status(name, n);
      }
      req.response.statusCode = code;
      if (code == 200) {
        req.response.write(switch (name) {
          // A playlist with and without ".m3u8" in its URL.
          'index.m3u8' || 'playlist' => '#EXTM3U\n'
              '${List.generate(20, (i) => '#EXTINF:4,\nseg$i.ts').join('\n')}\n'
              '#EXT-X-ENDLIST\n',
          'dash' => '<?xml version="1.0"?>\n<MPD xmlns="urn:mpeg:dash:schema:mpd:2011"/>',
          'page' => '<!DOCTYPE html><html><body>Just a moment…</body></html>',
          'movie.mp4' => '\x00\x00\x00\x18ftypmp42 fake movie bytes',
          _ => 'data-$name',
        });
      }
      await req.response.close();
    });
  }

  String get url => urlOf('index.m3u8');
  String urlOf(String name) => 'http://127.0.0.1:${server.port}/$name';
}

void main() {
  late Directory docs;
  late _Cdn cdn;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('dl_test');
    PathProviderPlatform.instance = _FakePaths(docs.path);
    cdn = _Cdn();
    await cdn.start();
  });

  tearDown(() async {
    await cdn.server.close(force: true);
    await docs.delete(recursive: true);
  });

  Future<String> download(int id, {String? url}) =>
      DownloadService.instance.download(
        tmdbId: id,
        mediaType: 'movie',
        url: url ?? cdn.url,
        headers: {'Referer': 'https://embed.example/', 'sec-fetch-mode': 'cors'},
      );

  test('sends a browser User-Agent, so a UA-checking CDN serves it', () async {
    final path = await download(1);
    final manifest = await File(path).readAsString();
    expect(manifest, contains('seg_00019.ts'));
    expect(await File('${File(path).parent.path}/seg_00007.ts').readAsString(),
        'data-seg7.ts');
  });

  test('retries a transient 403 on a segment', () async {
    cdn.status = (seg, attempt) => seg == 'seg3.ts' && attempt == 1 ? 403 : 200;
    await download(2);
    expect(cdn.segRequests.where((s) => s == 'seg3.ts').length, 2);
  });

  test('a permanently failing segment stops the other workers', () async {
    cdn.status = (seg, _) => seg == 'seg2.ts' ? 404 : 200;
    await expectLater(download(3), throwsA(isA<HttpException>()));
    expect(cdn.segRequests.length, lessThan(20));
  });

  test('an HLS playlist at a URL without .m3u8 is downloaded as HLS', () async {
    final path = await download(4, url: cdn.urlOf('playlist'));
    expect(path, endsWith('index.m3u8'));
    expect(File('${File(path).parent.path}/video.mp4').existsSync(), isFalse);
    expect(cdn.segRequests.length, 20);
  });

  test('a real MP4 is kept', () async {
    final path = await download(5, url: cdn.urlOf('movie.mp4'));
    expect(path, endsWith('video.mp4'));
    expect(await File(path).length(), greaterThan(8));
  });

  test('DASH and web pages fail clearly instead of saving a fake video',
      () async {
    await expectLater(download(6, url: cdn.urlOf('stream/index.mpd')),
        throwsA(isA<DownloadFormatException>()
            .having((e) => '$e', 'message', contains('DASH'))));
    await expectLater(download(7, url: cdn.urlOf('dash')),
        throwsA(isA<DownloadFormatException>()
            .having((e) => '$e', 'message', contains('DASH'))));
    await expectLater(download(8, url: cdn.urlOf('page')),
        throwsA(isA<DownloadFormatException>()));
    for (final id in [7, 8]) {
      final dir = await DownloadService.instance
          .itemDir(tmdbId: id, mediaType: 'movie');
      expect(File('${dir.path}/video.mp4').existsSync(), isFalse);
    }
  });
}
