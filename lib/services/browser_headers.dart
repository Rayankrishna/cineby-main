import 'dart:io';

/// Browser User-Agent for stream requests made outside the WebView (native
/// playback and downloads). Without one they go out as `Dart/x.y (dart:io)`,
/// which video CDNs commonly reject with 403. iOS gets Safari's: an Android
/// UA from WebView interception often 403s with AVPlayer.
String get browserUserAgent => Platform.isIOS
    ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
        'Mobile/15E148 Safari/604.1'
    : 'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';
