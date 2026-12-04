import 'dart:io';
import 'dart:math';

/// Serves downloaded HLS videos to the iOS player over `http://127.0.0.1`.
///
/// AVPlayer refuses HLS from a `file://` URL ("unsupported URL", OSStatus
/// -1002), but plays the same playlist and segments over HTTP. Android's
/// ExoPlayer reads them from disk directly and doesn't need this.
///
/// Listens on loopback only, and serves only files directly inside a
/// directory registered through [urlFor], under a random per-directory token.
class LocalHlsServer {
  LocalHlsServer._();
  static final LocalHlsServer instance = LocalHlsServer._();

  HttpServer? _server;
  Future<HttpServer>? _starting;
  final Map<String, String> _dirs = {}; // token → directory path
  final Map<String, String> _tokens = {}; // directory path → token
  final Random _random = Random.secure();

  /// An http URL that serves the playlist at [m3u8Path]. Its segments are
  /// served from the same directory (the playlist names them relatively).
  Future<Uri> urlFor(String m3u8Path) async {
    final file = File(m3u8Path);
    final dir = file.parent.path;
    final token = _tokens[dir] ??= _newToken();
    _dirs[token] = dir;
    final server = await _ensureStarted();
    return Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      pathSegments: [token, file.uri.pathSegments.last],
    );
  }

  String _newToken() =>
      List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join();

  // Started on first use and kept for the session. iOS can close the socket
  // while the app is suspended; the server is then restarted on next use.
  Future<HttpServer> _ensureStarted() {
    final running = _server;
    if (running != null) return Future.value(running);
    return _starting ??= () async {
      try {
        final server =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        _server = server;
        server.listen(
          _handle,
          onError: (_) => _forget(server),
          onDone: () => _forget(server),
          cancelOnError: true,
        );
        return server;
      } finally {
        _starting = null;
      }
    }();
  }

  void _forget(HttpServer server) {
    if (identical(_server, server)) _server = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final segs = req.uri.pathSegments;
      final dir = segs.length == 2 ? _dirs[segs[0]] : null;
      final name = segs.length == 2 ? segs[1] : '';
      // Files directly inside the registered directory only.
      if (dir == null ||
          name.isEmpty ||
          name == '.' ||
          name == '..' ||
          name.contains('/') ||
          name.contains(r'\') ||
          (req.method != 'GET' && req.method != 'HEAD')) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final file = File('$dir/$name');
      if (!await file.exists()) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final length = await file.length();
      res.headers
        ..contentType = ContentType.parse(_mimeFor(name))
        ..set(HttpHeaders.acceptRangesHeader, 'bytes');

      // Single byte ranges (`bytes=a-b`, `bytes=a-`, `bytes=-n`).
      var start = 0;
      var end = length - 1;
      final range = req.headers.value(HttpHeaders.rangeHeader);
      final m = range == null
          ? null
          : RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range.trim());
      if (m != null && (m.group(1)!.isNotEmpty || m.group(2)!.isNotEmpty)) {
        if (m.group(1)!.isEmpty) {
          start = max(0, length - int.parse(m.group(2)!));
        } else {
          start = int.parse(m.group(1)!);
          if (m.group(2)!.isNotEmpty) end = min(end, int.parse(m.group(2)!));
        }
        if (start > end || start >= length) {
          res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
          await res.close();
          return;
        }
        res.statusCode = HttpStatus.partialContent;
        res.headers
            .set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$length');
      }
      res.contentLength = end - start + 1;
      if (req.method == 'HEAD') {
        await res.close();
        return;
      }
      await res.addStream(file.openRead(start, end + 1));
      await res.close();
    } catch (_) {
      // The player hung up mid-transfer (seek, close) — nothing to do.
      try {
        await res.close();
      } catch (_) {}
    }
  }

  static String _mimeFor(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.m3u8')) return 'application/vnd.apple.mpegurl';
    if (lower.endsWith('.ts')) return 'video/mp2t';
    if (lower.endsWith('.m4s') || lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.aac')) return 'audio/aac';
    if (lower.endsWith('.vtt')) return 'text/vtt';
    return 'application/octet-stream';
  }
}
