import 'dart:convert';
import 'dart:io';

import 'package:app_web_ui/services/local_hls_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late Directory dir;
  late Uri url;
  final client = HttpClient();

  Future<(int, String?, List<int>, String?)> get(Uri u,
      {String? range}) async {
    final req = await client.getUrl(u);
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final res = await req.close();
    final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
    return (
      res.statusCode,
      res.headers.contentType?.mimeType,
      body,
      res.headers.value(HttpHeaders.contentRangeHeader),
    );
  }

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('hls_test');
    dir = await Directory('${root.path}/123_s1e2').create();
    await File('${dir.path}/index.m3u8').writeAsString(
        '#EXTM3U\n#EXTINF:4,\nseg_00000.ts\n#EXT-X-ENDLIST\n');
    await File('${dir.path}/seg_00000.ts')
        .writeAsBytes(List.generate(1000, (i) => i % 256));
    await File('${root.path}/secret.txt').writeAsString('nope');
    url = await LocalHlsServer.instance.urlFor('${dir.path}/index.m3u8');
  });

  tearDownAll(() => root.delete(recursive: true));

  test('serves the playlist and resolves segments next to it', () async {
    expect(url.host, '127.0.0.1');
    final (code, mime, body, _) = await get(url);
    expect(code, 200);
    expect(mime, 'application/vnd.apple.mpegurl');
    expect(utf8.decode(body), contains('seg_00000.ts'));

    final seg = await get(url.resolve('seg_00000.ts'));
    expect(seg.$1, 200);
    expect(seg.$2, 'video/mp2t');
    expect(seg.$3.length, 1000);
  });

  test('byte ranges', () async {
    final seg = url.resolve('seg_00000.ts');
    final a = await get(seg, range: 'bytes=10-19');
    expect(a.$1, 206);
    expect(a.$3, List.generate(10, (i) => 10 + i));
    expect(a.$4, 'bytes 10-19/1000');
    final b = await get(seg, range: 'bytes=-5');
    expect(b.$3, List.generate(5, (i) => (995 + i) % 256));
    final c = await get(seg, range: 'bytes=5000-');
    expect(c.$1, 416);
  });

  test('serves nothing outside the registered folder', () async {
    final token = url.pathSegments.first;
    final base = '${url.scheme}://${url.host}:${url.port}';
    for (final path in [
      '/$token/..%2Fsecret.txt',
      '/$token/../secret.txt',
      '/$token/missing.ts',
      '/0000/index.m3u8',
      '/index.m3u8',
    ]) {
      expect((await get(Uri.parse('$base$path'))).$1, 404, reason: path);
    }
  });
}
