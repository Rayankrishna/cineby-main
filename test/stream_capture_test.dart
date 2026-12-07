import 'package:app_web_ui/services/stream_extractor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  bool c(String u) => isStreamCandidate(Uri.parse(u));

  test('accepts real stream URLs', () {
    expect(c('https://cdn.example/s/abc/index.m3u8?t=1&s=2'), isTrue);
    expect(c('https://cdn.example/v/movie.mp4'), isTrue);
    expect(c('https://cdn.example/dash/stream.mpd'), isTrue);
    expect(c('https://cdn.example/hls/master.txt'), isTrue);
    expect(c('https://cdn.example/api/manifest/abc123'), isTrue);
    expect(c('https://cdn.example/playlist?id=7'), isTrue);
  });

  test('rejects relative, blob and data URLs', () {
    expect(c('/_protection/v3/abc/def/manifest.vfm'), isFalse);
    expect(c('/hls/index.m3u8'), isFalse);
    expect(c('blob:https://player.example/1234-5678'), isFalse);
    expect(c('data:application/vnd.apple.mpegurl;base64,AAAA'), isFalse);
  });

  test('rejects manifest/playlist endpoints of other file types', () {
    expect(c('https://vidfast.vc/_protection/v3/abc/def/manifest.vfm'),
        isFalse);
    expect(c('https://site.example/api/playlist.json'), isFalse);
    expect(c('https://site.example/site.webmanifest'), isFalse);
    expect(c('https://site.example/page.html'), isFalse);
  });
}
