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
        req.response.write(name == 'index.m3u8'
            ? '#EXTM3U\n${List.generate(20, (i) => '#EXTINF:4,\nseg$i.ts').join('\n')}\n#EXT-X-ENDLIST\n'
            : 'data-$name');
      }
      await req.response.close();
    });
  }

  String get url => 'http://127.0.0.1:${server.port}/index.m3u8';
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

  Future<String> download(int id) => DownloadService.instance.download(
        tmdbId: id,
        mediaType: 'movie',
        url: cdn.url,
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
}
