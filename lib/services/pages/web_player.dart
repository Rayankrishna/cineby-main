import 'dart:async';
import 'dart:convert';

import 'package:app_web_ui/services/pages/embed_frame.dart';
import 'package:app_web_ui/services/pages/player_ui.dart';
import 'package:app_web_ui/services/pages/webview.dart';
import 'package:app_web_ui/services/server_vote_service.dart';
import 'package:app_web_ui/services/stream_servers.dart';
import 'package:app_web_ui/services/web_subtitles.dart';
import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/stores/history_store.dart';
import 'package:flutter/material.dart';

/// Sources offered on the web: only those our custom player can drive
/// without a click ever reaching the provider. 111Movies takes seek commands
/// and responds to the keyboard; the others need clicks on their own,
/// ad-laden controls. The mobile app still offers every source.
const _customServers = {'111Movies'};
final List<StreamServer> _webServers =
    streamServers.where((s) => _customServers.contains(s.name)).toList();

/// Height of the top and bottom control areas. Both are tall, dark
/// gradients on purpose: they cover the provider's own title, buttons and
/// control bar, which sit under them in the iframe.
const double _topHeight = 144;
const double _bottomHeight = 148;

/// The web build's player — [MyWidget] uses this state when running in a
/// browser. Browsers can't run the Android headless extractor (no request
/// interception, and CORS blocks reading the embed pages), so the provider's
/// own player plays in an iframe.
///
/// With the ad shield on, the iframe is fully covered and no click ever
/// reaches the provider, so its ad scripts never get the click they need to
/// open a tab. Instead:
/// * seek and ±10s are sent to the player as postMessage commands;
/// * play/pause and sound can't be commanded, and a page can't fake key
///   presses into another site's frame, so the player keeps keyboard focus
///   and the user's own Space / M keys drive it (keys don't trigger its ads);
///   our play and volume buttons say which key to press;
/// * subtitles come from OpenSubtitles (through the backend) and are drawn
///   by us, timed from the player's progress events.
///
/// The playback clock lives in [_clock], so the seek bar, times and
/// subtitles redraw as it ticks without rebuilding the whole player.
class WebPlayerState extends State<MyWidget> {
  StreamServer? _server;

  StreamSubscription<Object?>? _messages;
  Timer? _elapsedTimer;

  DateTime _lastSavedAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastSavedSeconds = -1;
  DateTime _watchStart = DateTime.now();
  int _elapsedBaseline = 0;
  bool _gotPlayerEvent = false;
  int? _knownDuration;
  // Server we already sent a success vote for, so we vote once per source.
  String? _votedFor;

  // Ad shield: blocks clicks into the embed so its ads can't open tabs. The
  // player is then driven by keys, so it's on wherever there's a keyboard
  // (see [_shieldFor]); there's no toggle.
  bool _shield = true;
  bool _fullscreen = false;
  // The site's own full screen: just the player and a couple of buttons.
  // Mobile web starts in it; on iPhone, which can't fullscreen a page, the
  // fullscreen button uses it too.
  bool _pseudoFullscreen = false;
  bool get _isFullscreen => _fullscreen || _pseudoFullscreen;
  bool get _canFullscreen => appFullscreenSupported || isIPhone;
  StreamSubscription<Object?>? _fullscreenSub;

  final EmbedFrameController _frame = EmbedFrameController();

  // Playback clock, rebuilt from the player's progress events (about one a
  // second) and advanced locally in between.
  bool _playing = false;
  double _baseTime = 0;
  DateTime _baseAt = DateTime.now();
  double? _duration;
  bool _resumeSent = false;
  double _lastReportedTime = -1;
  Object? _lastEvent;
  Timer? _tick;
  // The current position, for the widgets that show it (seek bar, times,
  // subtitles). Updated four times a second while playing.
  final ValueNotifier<double> _clock = ValueNotifier(0);
  // No player event for a while after loading: the provider is erroring or
  // stuck (its own error dialog can't be clicked through the shield).
  bool _stalled = false;
  Timer? _stallTimer;
  int _reloads = 0;
  // Safari watchdog: 111Movies' stream has a stretch near the start that
  // Safari can't decode, and the video just freezes there ("Media failed to
  // decode"; its own player does the same outside our site). When time
  // stops moving while it should be playing, reload and jump past it.
  DateTime _lastProgressAt = DateTime.now();
  double? _recoverTo;
  int _recoverSeeks = 0;
  double? _lastRecoveryAt;
  int _recoveries = 0;
  static const _maxRecoveries = 5;
  bool _eventSinceLoad = false;
  // While dragging the seek bar.
  bool _scrubbing = false;
  // Right-hand time: remaining (−12:34) or the total length. Kept for the
  // session, like the app's player.
  static bool _showRemaining = true;

  bool _controlsVisible = true;
  Timer? _hideTimer;
  DateTime _lastPokeAt = DateTime.fromMillisecondsSinceEpoch(0);
  // "Press Space…" hints shown above the bar.
  String? _keyHint;
  Timer? _keyHintTimer;
  bool _soundHintShown = false;
  // Bumped when play/pause changes, to flash the icon in the middle.
  int _playFlash = 0;

  // Settings panel: null when closed, else the view shown ('main',
  // 'subtitles', 'style', 'source'). [_panelDirection] is +1 drilling in,
  // −1 going back, for the slide.
  String? _panel;
  int _panelDirection = 1;
  // Views drilled in from, so Back returns to the right one.
  final List<String> _panelHistory = [];

  // Subtitles.
  bool _subsLoading = false;
  String? _subsError;
  List<WebSubtitleTrack>? _tracks;
  WebSubtitleTrack? _track;
  List<SubtitleCue> _cues = const [];
  // How much later (positive) or earlier than their timestamps the captions
  // show, in seconds — the same as the app's subtitle sync.
  double _subDelay = 0;
  static const _subDelayStep = 0.25;
  SubtitleSize _subSize = SubtitleSize.medium;
  SubtitleBackground _subBg = SubtitleBackground.box;

  bool get _hasTitle => widget.tmdbId != null && widget.mediaType != null;
  bool get _multipleSources => _hasTitle && _webServers.length > 1;

  @override
  void initState() {
    super.initState();
    _elapsedBaseline = widget.initialProgressSeconds;
    _knownDuration = widget.durationSeconds;
    _duration = widget.durationSeconds?.toDouble();
    _baseTime = widget.initialProgressSeconds.toDouble();
    _clock.value = _baseTime;
    _messages = listenToWindowMessages(_onMessage);
    _fullscreenSub = listenToFullscreenChange(() {
      if (mounted) setState(() => _fullscreen = appIsFullscreen());
    });
    _shield = webHasKeyboardPointer;
    // Mobile web opens the player in the site's own full screen (just the
    // player and a couple of buttons), not the system fullscreen.
    _pseudoFullscreen = !webHasKeyboardPointer;
    // Fallback progress saving for providers that don't post player events.
    _elapsedTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _saveElapsed(),
    );
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      if (_playing) _clock.value = _now;
      _checkFrozen();
    });
    _loadSubStyle();
    _pickInitialServer();
    _poke();
  }

  Future<void> _loadSubStyle() async {
    final (size, bg) = await SubtitleStylePrefs.load();
    if (!mounted) return;
    setState(() {
      if (size != null) _subSize = size;
      if (bg != null) _subBg = bg;
    });
  }

  void _setSubStyle({SubtitleSize? size, SubtitleBackground? bg}) {
    setState(() {
      if (size != null) _subSize = size;
      if (bg != null) _subBg = bg;
    });
    SubtitleStylePrefs.save(size: size, bg: bg);
  }

  /// Start on the globally best-voted source for this title, falling back to
  /// the first configured one.
  Future<void> _pickInitialServer() async {
    var server = widget.url == null ? null : streamServerForUrl(widget.url!);
    if (!_webServers.contains(server)) server = null;
    if (server == null && _hasTitle) {
      // Don't hold the player on a slow backend (cold start): after 1.5s
      // just start on the default source.
      final best = await ServerVoteService.instance
          .bestServerName(tmdbId: widget.tmdbId!, mediaType: widget.mediaType!)
          .timeout(const Duration(milliseconds: 1500), onTimeout: () => null);
      server = _webServers.where((s) => s.name == best).firstOrNull;
    }
    if (!mounted) return;
    setState(() {
      _server = server ?? _webServers.first;
      _shield = _shieldFor(_server!);
    });
    _watchForStall();
  }

  void _watchForStall() {
    _stallTimer?.cancel();
    _stalled = false;
    _eventSinceLoad = false;
    _stallTimer = Timer(const Duration(seconds: 15), () {
      // Only 111Movies autoplays; the others wait for a click.
      if (mounted && !_eventSinceLoad && _supportsCommands) {
        setState(() => _stalled = true);
      }
    });
  }

  /// Reloads the current source from scratch.
  void _checkFrozen() {
    if (!isSafariEngine || !_playing) return;
    if (_recoveries >= _maxRecoveries) return;
    if (DateTime.now().difference(_lastProgressAt).inSeconds < 5) return;
    // Skip 2s past the freeze; further if the same spot froze again.
    final frozeAt = _lastReportedTime < 0 ? 0.0 : _lastReportedTime;
    final again =
        _lastRecoveryAt != null && (frozeAt - _lastRecoveryAt!).abs() < 6;
    final target = frozeAt + (again ? 8 : 2);
    _recoveries++;
    _lastRecoveryAt = target;
    _recoverTo = target;
    _recoverSeeks = 0;
    _lastProgressAt = DateTime.now();
    setState(() {
      _reloads++;
      _playing = false;
      // The recovery seek replaces the usual resume.
      _resumeSent = true;
      _lastReportedTime = -1;
      _lastEvent = null;
    });
    _watchForStall();
  }

  void _reload() {
    setState(() {
      _reloads++;
      _playing = false;
      _resumeSent = false;
      _panel = null;
    });
    _watchForStall();
  }

  void _nextSource() {
    final i = _webServers.indexOf(_server!);
    _switchServer(_webServers[(i + 1) % _webServers.length]);
  }

  String? get _embedUrl {
    final server = _server;
    if (server == null) return null;
    if (!_hasTitle) return widget.url;
    return server.buildUrl(
      widget.tmdbId!,
      widget.mediaType!,
      widget.seasonNumber,
      widget.episodeNumber,
    );
  }

  /// Our ad-free player is driven by keys, so it needs a keyboard.
  bool _shieldFor(StreamServer server) => webHasKeyboardPointer;

  void _switchServer(StreamServer server) {
    if (server == _server) return;
    _saveElapsed();
    setState(() {
      _server = server;
      _shield = _shieldFor(server);
      _panel = null;
      // The new source starts from scratch, so restart the elapsed-time
      // fallback from wherever we last got to.
      _gotPlayerEvent = false;
      _watchStart = DateTime.now();
      if (_lastSavedSeconds > _elapsedBaseline) {
        _elapsedBaseline = _lastSavedSeconds;
      }
      _playing = false;
      _resumeSent = false;
      _lastReportedTime = -1;
      _lastEvent = null;
      _soundHintShown = false;
      _recoverTo = null;
      _lastRecoveryAt = null;
      _recoveries = 0;
      _baseTime = _elapsedBaseline.toDouble();
      _baseAt = DateTime.now();
    });
    _clock.value = _now;
    _watchForStall();
  }

  @override
  void dispose() {
    _messages?.cancel();
    _elapsedTimer?.cancel();
    _fullscreenSub?.cancel();
    _keyHintTimer?.cancel();
    _tick?.cancel();
    _hideTimer?.cancel();
    _stallTimer?.cancel();
    _clock.dispose();
    exitAppFullscreen();
    // Final save when the user closes the player.
    _saveElapsed();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Player events

  // Embeds post progress either flat ({timestamp, duration}) or wrapped as
  // {type: 'PLAYER_EVENT', data: {event, currentTime, duration, ...}},
  // sometimes as a JSON string.
  void _onMessage(Object? raw) {
    var data = raw;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } catch (_) {
        return;
      }
    }
    if (data is! Map) return;
    final inner = data['data'];
    final payload = inner is Map ? inner : data;
    // Ignore events that name a different title (e.g. a stale iframe).
    final eventTmdbId = payload['tmdbId'];
    if (eventTmdbId is num && eventTmdbId.toInt() != widget.tmdbId) return;
    final timestamp =
        (payload['timestamp'] ?? payload['currentTime']) as Object?;
    if (timestamp is! num || !timestamp.isFinite) return;
    // Players report NaN/Infinity before the video's metadata has loaded,
    // and round() throws on those.
    final rawDuration = payload['duration'];
    final duration =
        rawDuration is num && rawDuration.isFinite && rawDuration > 0
            ? rawDuration
            : null;
    _updateClock(
      payload['event'] as Object?,
      timestamp.toDouble(),
      duration?.toDouble(),
    );
    _handleProgress(
      timestamp.round(),
      duration?.round(),
      season: payload['season'],
      episode: payload['episode'],
    );
  }

  void _updateClock(Object? event, double time, double? duration) {
    if (!mounted) return;
    _eventSinceLoad = true;
    if ((event == 'timeupdate' && time > _lastReportedTime) ||
        event == 'seeked' ||
        event == 'play') {
      _lastProgressAt = DateTime.now();
    }
    final wasPlaying = _playing;
    var playing = _playing;
    switch (event) {
      case 'play':
      case 'playing':
        playing = true;
      // Some players (Vidlink) also send timeupdate while paused, e.g.
      // after a seek; only time moving forward across two updates in a
      // row means it's playing.
      case 'timeupdate':
        if (_lastEvent == 'timeupdate' && time > _lastReportedTime) {
          playing = true;
        }
      case 'pause':
      case 'ended':
        playing = false;
    }
    _lastReportedTime = time;
    _lastEvent = event;
    // A 'play' event reports where playback was, not where it is now.
    if (event != 'play') {
      _baseTime = time;
      _baseAt = DateTime.now();
    }
    final newDuration = duration != null && duration > 0 ? duration : _duration;
    final durationChanged =
        newDuration != null &&
        (_duration == null || (newDuration - _duration!).abs() >= 1);
    // Rebuild only when something the controls show changed; the position
    // itself goes through [_clock].
    if (playing != wasPlaying || _stalled || durationChanged) {
      setState(() {
        _playing = playing;
        _stalled = false;
        if (durationChanged) _duration = newDuration;
        if (playing != wasPlaying) _playFlash++;
      });
    }
    _clock.value = _now;
    if (wasPlaying != _playing) _poke();
    if (_playing && !_soundHintShown && _shield) {
      _soundHintShown = true;
      _showKeyHint('Sound starts off. Press M to turn it on.');
    }
    // After a watchdog reload, jump past the spot that froze. The player
    // also restores its own last position on load, which can land after our
    // seek and put it back on the bad spot, so keep re-sending until it's
    // actually past it.
    final recoverTo = _recoverTo;
    if (recoverTo != null && (event == 'play' || event == 'timeupdate')) {
      if (event == 'timeupdate' && time >= recoverTo - 1) {
        _recoverTo = null;
      } else if (_recoverSeeks < 8) {
        _recoverSeeks++;
        _seekTo(recoverTo);
      } else {
        _recoverTo = null;
      }
    }
    _maybeResume(time);
  }

  /// Pick up where the user left off, once the player has started.
  void _maybeResume(double time) {
    if (_resumeSent || !_supportsCommands) return;
    final duration = _duration;
    if (duration == null || duration <= 0) return;
    _resumeSent = true;
    final target = widget.initialProgressSeconds;
    if (target < 30 || target > duration - 60 || (time - target).abs() < 15) {
      return;
    }
    _seekTo(target.toDouble());
  }

  double get _now {
    var t = _baseTime;
    if (_playing) {
      t += DateTime.now().difference(_baseAt).inMilliseconds / 1000;
    }
    final d = _duration;
    if (d != null && t > d) t = d;
    return t < 0 ? 0 : t;
  }

  /// Whether the current provider takes postMessage seek commands and has a
  /// control layout we can line our buttons up with.
  bool get _supportsCommands => _server?.name == '111Movies';

  /// Providers whose players post progress events once they're playing.
  bool get _reportsProgress =>
      _server?.name == '111Movies' || _server?.name == 'Vidlink';

  void _seekTo(double seconds) {
    final d = _duration;
    var t = seconds < 0 ? 0.0 : seconds;
    if (d != null && t > d - 1) t = d - 1;
    _frame.post({'type': 'seek', 'time': t});
    _baseTime = t;
    _baseAt = DateTime.now();
    _clock.value = t;
    _poke();
  }

  // Save progress at most every 10s OR when the playback position jumps >15s.
  void _handleProgress(
    int timestamp,
    int? duration, {
    Object? season,
    Object? episode,
  }) {
    if (!_hasTitle) return;
    _gotPlayerEvent = true;
    if (duration != null && duration > 0) _knownDuration = duration;
    _voteForCurrentServer(timestamp);

    final now = DateTime.now();
    final timeDelta = now.difference(_lastSavedAt).inSeconds;
    final seekDelta = (_lastSavedSeconds - timestamp).abs();
    if (timeDelta < 10 && seekDelta < 15) return;

    _lastSavedAt = now;
    _lastSavedSeconds = timestamp;

    final isTv = widget.mediaType == 'tv';
    historyStore.record(
      tmdbId: widget.tmdbId!,
      mediaType: widget.mediaType!,
      seasonNumber:
          isTv ? (season is num ? season.toInt() : widget.seasonNumber) : null,
      episodeNumber:
          isTv
              ? (episode is num ? episode.toInt() : widget.episodeNumber)
              : null,
      progressSeconds: timestamp,
      durationSeconds: _knownDuration,
      title: widget.title,
      posterPath: widget.posterPath,
      backdropPath: widget.backdropPath,
    );
  }

  /// A source that reports real playback is working — count it so it becomes
  /// the default for the next viewer of this title.
  void _voteForCurrentServer(int timestamp) {
    final server = _server;
    if (server == null || timestamp <= 0 || _votedFor == server.name) return;
    _votedFor = server.name;
    ServerVoteService.instance.recordSuccess(
      tmdbId: widget.tmdbId!,
      mediaType: widget.mediaType!,
      serverName: server.name,
    );
  }

  void _saveElapsed() {
    // Skip if the player already reported real progress.
    if (_gotPlayerEvent || !_hasTitle) return;
    // These players report progress while playing, so silence means it
    // isn't playing; counting wall-clock time would push the resume point
    // forward.
    if (_reportsProgress) return;

    final elapsedSecs = DateTime.now().difference(_watchStart).inSeconds;
    final progress = _elapsedBaseline + elapsedSecs;
    if (progress <= _lastSavedSeconds) return;

    _lastSavedAt = DateTime.now();
    _lastSavedSeconds = progress;

    historyStore.record(
      tmdbId: widget.tmdbId!,
      mediaType: widget.mediaType!,
      seasonNumber: widget.seasonNumber,
      episodeNumber: widget.episodeNumber,
      progressSeconds: progress,
      durationSeconds: _knownDuration,
      title: widget.title,
      posterPath: widget.posterPath,
      backdropPath: widget.backdropPath,
    );
  }

  // ---------------------------------------------------------------------------
  // Controls visibility

  /// Shows the controls and restarts the auto-hide timer.
  void _poke() {
    if (!mounted) return;
    _lastPokeAt = DateTime.now();
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), _maybeHide);
  }

  /// Mouse moves arrive dozens of times a second; restarting the hide timer
  /// a few times a second is plenty.
  void _onHover() {
    if (_controlsVisible &&
        DateTime.now().difference(_lastPokeAt).inMilliseconds < 250) {
      return;
    }
    _poke();
  }

  void _maybeHide() {
    if (!mounted || !_playing || _panel != null || _scrubbing) return;
    setState(() => _controlsVisible = false);
  }

  void _onBackgroundTap() {
    if (_panel != null) {
      setState(() => _panel = null);
      _poke();
    } else if (_controlsVisible && _playing) {
      _hideTimer?.cancel();
      setState(() => _controlsVisible = false);
    } else {
      _poke();
    }
  }

  void _toggleFullscreen() {
    if (_pseudoFullscreen) {
      setState(() => _pseudoFullscreen = false);
    } else if (appFullscreenSupported) {
      _fullscreen ? exitAppFullscreen() : requestAppFullscreen();
    } else if (isIPhone) {
      setState(() => _pseudoFullscreen = !_pseudoFullscreen);
    }
    _poke();
  }

  void _showKeyHint(String hint) {
    _keyHintTimer?.cancel();
    setState(() => _keyHint = hint);
    _poke();
    _keyHintTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _keyHint = null);
    });
  }

  // ---------------------------------------------------------------------------
  // Settings panel

  /// Opens the panel on [view], or closes it if it's already showing that.
  void _togglePanel(String view) {
    setState(() {
      _panelHistory.clear();
      if (_panel == view) {
        _panel = null;
      } else {
        _panelDirection = 1;
        _panel = view;
      }
    });
    _poke();
    if (_panel == 'subtitles') _loadTracks();
  }

  void _goPanel(String view) {
    setState(() {
      final current = _panel;
      if (current != null) _panelHistory.add(current);
      _panelDirection = 1;
      _panel = view;
    });
    if (view == 'subtitles') _loadTracks();
  }

  void _panelBack() {
    setState(() {
      _panelDirection = -1;
      _panel = _panelHistory.isNotEmpty ? _panelHistory.removeLast() : 'main';
    });
    if (_panel == 'subtitles') _loadTracks();
  }

  void _closePanel() {
    setState(() => _panel = null);
    _poke();
  }

  // ---------------------------------------------------------------------------
  // Subtitles

  /// Fetch this title's English subtitle list, once.
  Future<void> _loadTracks() async {
    if (_tracks != null || _subsLoading || !_hasTitle) return;
    setState(() {
      _subsLoading = true;
      _subsError = null;
    });
    try {
      final tracks = await WebSubtitles.instance.search(
        tmdbId: widget.tmdbId!,
        mediaType: widget.mediaType!,
        season: widget.seasonNumber,
        episode: widget.episodeNumber,
      );
      if (!mounted) return;
      setState(() => _tracks = tracks);
    } catch (_) {
      if (!mounted) return;
      setState(() => _subsError = 'Couldn\'t load subtitles.');
    } finally {
      if (mounted) setState(() => _subsLoading = false);
    }
  }

  Future<void> _pickTrack(WebSubtitleTrack? track) async {
    if (track == null) {
      setState(() {
        _track = null;
        _cues = const [];
        _subsError = null;
        _panel = null;
      });
      _poke();
      return;
    }
    setState(() {
      _track = track;
      _subsLoading = true;
      _subsError = null;
      // Another file has its own timing.
      _subDelay = 0;
    });
    try {
      final cues = await WebSubtitles.instance.cuesFor(track);
      if (!mounted || _track != track) return;
      setState(() {
        _cues = cues;
        _panel = null;
      });
      _poke();
    } catch (e) {
      if (!mounted) return;
      final quota = e.toString().contains('429');
      // Each source has its own daily limit; the other may still work.
      final otherSource = _tracks
          ?.where((t) => t.source != track.source)
          .firstOrNull
          ?.sourceName;
      setState(() {
        _track = null;
        _cues = const [];
        _subsError =
            !quota
                ? 'Couldn\'t download that subtitle. Try another.'
                : otherSource != null
                ? '${track.sourceName} has reached its daily limit. '
                    'Try one from $otherSource.'
                : 'Daily subtitle limit reached. Try again tomorrow.';
      });
    } finally {
      if (mounted) setState(() => _subsLoading = false);
    }
  }

  void _nudgeSubDelay(int dir) =>
      setState(() => _subDelay += _subDelayStep * dir);

  /// Caption size for this window: the chosen size, scaled up on big
  /// screens.
  double _captionFontSize(Size screen) =>
      _subSize.fontSize * (screen.shortestSide / 390).clamp(0.9, 1.5);

  // ---------------------------------------------------------------------------
  // Build

  @override
  Widget build(BuildContext context) {
    final url = _embedUrl;
    if (url == null) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: _Spinner()),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body:
          _shield && _customServers.contains(_server?.name)
              ? _buildCustom(url)
              : _buildPlain(context, url),
    );
  }

  /// Provider's own player under a plain top bar (touch screens, where the
  /// player can't be driven by keys). The frame keeps its place in the tree
  /// in and out of full screen, so switching doesn't reload the video.
  Widget _buildPlain(BuildContext context, String url) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Column(
          children: [
            // Fullscreen is the whole app, so drop the bar; Esc brings it
            // back. In the site's own full screen the buttons below stay.
            if (!_isFullscreen) _buildTopBar(context),
            Expanded(
              key: const ValueKey('player'),
              child: EmbedFrame(
                key: ValueKey('$url#$_reloads'),
                url: url,
                shield: _shield,
                controller: _frame,
              ),
            ),
          ],
        ),
        if (_pseudoFullscreen)
          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              bottom: false,
              right: false,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Leave the player in one tap, not two.
                    TapCatcher(
                      child: PlayerRoundButton(
                        icon: Icons.arrow_back_rounded,
                        tooltip: 'Back',
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TapCatcher(
                      child: PlayerRoundButton(
                        icon: Icons.fullscreen_exit_rounded,
                        tooltip: 'Exit full screen',
                        onTap: _toggleFullscreen,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.bg,
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  PlayerRoundButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: _titleBlock(16)),
                  if (_canFullscreen) ...[
                    const SizedBox(width: 8),
                    PlayerRoundButton(
                      icon: Icons.fullscreen_rounded,
                      tooltip: 'Full screen',
                      onTap: _toggleFullscreen,
                    ),
                  ],
                ],
              ),
              if (_multipleSources)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 4),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final s in _webServers) ...[
                          _SourcePill(
                            label: s.name,
                            selected: s == _server,
                            onTap: () => _switchServer(s),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            'Not playing? Try another source.',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.4),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCustom(String url) {
    final visible = _controlsVisible;
    final screen = MediaQuery.sizeOf(context);
    return MouseRegion(
      cursor: visible ? MouseCursor.defer : SystemMouseCursors.none,
      onHover: (_) => _onHover(),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // Clicks on the video (not on a control) toggle the controls.
        onTap: _onBackgroundTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            EmbedFrame(
              key: ValueKey('$url#$_reloads'),
              url: url,
              shield: true,
              controller: _frame,
            ),
            // Scrim hides the provider's own error dialog behind our card.
            if (_stalled)
              ColoredBox(
                color: const Color(0xF2000000),
                child: Center(child: _buildStallCard()),
              ),
            _buildSubtitles(visible, screen),
            // Play/pause, pressed with the keyboard, flashes in the middle.
            Center(
              child: IgnorePointer(
                child: _PlayFlash(count: _playFlash, playing: _playing),
              ),
            ),
            Positioned(
              left: 24,
              // Just above the seek bar.
              bottom: _bottomHeight - 32,
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  transitionBuilder:
                      (child, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(
                          position: Tween(
                            begin: const Offset(0, 0.3),
                            end: Offset.zero,
                          ).animate(a),
                          child: child,
                        ),
                      ),
                  child:
                      _keyHint == null
                          ? const SizedBox.shrink()
                          : _HintPill(_keyHint!, key: ValueKey(_keyHint)),
                ),
              ),
            ),
            _buildControls(visible, screen),
          ],
        ),
      ),
    );
  }

  /// Captions sit just above the controls while they show, and drop to the
  /// bottom when they hide.
  Widget _buildSubtitles(bool visible, Size screen) {
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      left: 0,
      right: 0,
      bottom: visible ? _bottomHeight + 8 : 48,
      child: IgnorePointer(
        child:
            _cues.isEmpty
                ? const SizedBox.shrink()
                : RepaintBoundary(
                  child: ValueListenableBuilder<double>(
                    valueListenable: _clock,
                    builder: (context, now, _) {
                      final cue = cueAt(_cues, now - _subDelay);
                      if (cue == null) return const SizedBox.shrink();
                      return Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: screen.width * 0.8,
                          ),
                          child: SubtitleText(
                            cue.text,
                            fontSize: _captionFontSize(screen),
                            background: _subBg,
                          ),
                        ),
                      );
                    },
                  ),
                ),
      ),
    );
  }

  Widget _buildControls(bool visible, Size screen) {
    const duration = Duration(milliseconds: 260);
    const curve = Curves.easeOutCubic;
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: duration,
          curve: curve,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: AnimatedSlide(
                  offset: visible ? Offset.zero : const Offset(0, -0.15),
                  duration: duration,
                  curve: curve,
                  child: _buildTopOverlay(),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: AnimatedSlide(
                  offset: visible ? Offset.zero : const Offset(0, 0.15),
                  duration: duration,
                  curve: curve,
                  child: _buildBottomOverlay(),
                ),
              ),
              _buildPanel(screen),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopOverlay() {
    return Container(
      height: _topHeight,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      alignment: Alignment.topLeft,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0, 0.62, 1],
          colors: [Color(0xFF000000), Color(0xF2000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          PlayerRoundButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            onTap: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 14),
          Expanded(child: _titleBlock(18)),
          if (_multipleSources) ...[
            for (final s in _webServers) ...[
              _SourcePill(
                label: s.name,
                selected: s == _server,
                onTap: () => _switchServer(s),
              ),
              const SizedBox(width: 6),
            ],
            const SizedBox(width: 6),
          ],
          PlayerRoundButton(
            icon: Icons.settings_rounded,
            tooltip: 'Settings',
            onTap: () => _togglePanel('main'),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomOverlay() {
    return Container(
      height: _bottomHeight,
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      alignment: Alignment.bottomCenter,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          // Dark enough at the bottom to hide the provider's own control
          // bar and loading text under ours.
          stops: [0, 0.32, 0.6, 1],
          colors: [
            Color(0x00000000),
            Color(0xE0000000),
            Color(0xF7000000),
            Color(0xFF000000),
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Follows the clock only while the controls show; hidden, it
          // isn't seen, so it needn't redraw four times a second.
          RepaintBoundary(
            child:
                _controlsVisible
                    ? ValueListenableBuilder<double>(
                      valueListenable: _clock,
                      builder: (context, now, _) => _seekRow(now),
                    )
                    : _seekRow(_clock.value),
          ),
          const SizedBox(height: 8),
          _controlRow(),
        ],
      ),
    );
  }

  Widget _seekRow(double now) {
    final d = _duration;
    const timeStyle = TextStyle(
      color: Colors.white,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    Duration dur(double s) => Duration(milliseconds: (s * 1000).round());
    return Row(
      children: [
        Text(_formatTime(now), style: timeStyle),
        const SizedBox(width: 14),
        Expanded(
          child: IgnorePointer(
            ignoring: d == null,
            child: PlayerSeekBar(
              position: dur(now),
              duration: d == null ? Duration.zero : dur(d),
              formatTime: (p) => _formatTime(p.inMilliseconds / 1000),
              onSeek: (p) => _seekTo(p.inMilliseconds / 1000),
              onScrubStart: () {
                _scrubbing = true;
                _hideTimer?.cancel();
              },
              onScrubEnd: () {
                _scrubbing = false;
                _poke();
              },
            ),
          ),
        ),
        const SizedBox(width: 14),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _showRemaining = !_showRemaining),
            child: Text(
              d == null
                  ? '--:--'
                  : _showRemaining
                  ? '−${_formatTime((d - now).clamp(0.0, d))}'
                  : _formatTime(d),
              style: timeStyle.copyWith(
                color: Colors.white.withValues(alpha: 0.75),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _controlRow() {
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 760;
        return Row(
          children: [
            PlayerRoundButton(
              icon: Icons.replay_10_rounded,
              tooltip: 'Back 10 seconds',
              onTap: () => _seekTo(_now - 10),
            ),
            const SizedBox(width: 10),
            // Play/pause and sound can only be driven by the user's own
            // keys (see the class comment), so these say which.
            _KeyButton(
              icon: _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              keyLabel: 'Space',
              size: 52,
              iconSize: 30,
              onTap: () => _showKeyHint('Press Space to play or pause.'),
            ),
            const SizedBox(width: 10),
            PlayerRoundButton(
              icon: Icons.forward_10_rounded,
              tooltip: 'Forward 10 seconds',
              onTap: () => _seekTo(_now + 10),
            ),
            const SizedBox(width: 10),
            _KeyButton(
              icon: Icons.volume_up_rounded,
              keyLabel: 'M',
              onTap: () => _showKeyHint('Press M to turn sound on or off.'),
            ),
            const Spacer(),
            if (!compact)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text(
                  'Space play/pause  ·  M sound  ·  ← → 10s',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.38),
                    fontSize: 12,
                  ),
                ),
              ),
            PlayerQuickAction(
              icon:
                  _track != null
                      ? Icons.closed_caption_rounded
                      : Icons.closed_caption_off_outlined,
              label: 'Subtitles',
              active: _track != null,
              compact: compact,
              onTap: () => _togglePanel('subtitles'),
            ),
            if (_canFullscreen)
              PlayerQuickAction(
                icon:
                    _isFullscreen
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                label: _isFullscreen ? 'Exit full screen' : 'Full screen',
                compact: compact,
                onTap: _toggleFullscreen,
              ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Settings panel

  Widget _buildPanel(Size screen) {
    final view = _panel;
    // Between the top bar's buttons and the bottom controls.
    final maxHeight = (screen.height - _bottomHeight - 96).clamp(180.0, 560.0);
    return Positioned(
      right: 20,
      bottom: _bottomHeight - 28,
      width: 380,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder:
            (child, a) => FadeTransition(
              opacity: a,
              child: ScaleTransition(
                alignment: Alignment.bottomRight,
                scale: Tween(begin: 0.94, end: 1.0).animate(a),
                child: child,
              ),
            ),
        child:
            view == null
                ? const SizedBox.shrink(key: ValueKey('closed'))
                : _panelCard(view, maxHeight),
      ),
    );
  }

  Widget _panelCard(String view, double maxHeight) {
    final (String title, Widget body) = switch (view) {
      'subtitles' => ('Subtitles', _subtitlesView()),
      'style' => ('Subtitle style', _styleView()),
      'source' => ('Source', _sourceView()),
      _ => ('Settings', _mainView()),
    };
    final isMain = view == 'main';
    return GestureDetector(
      key: const ValueKey('open'),
      // Clicks on the panel's background mustn't reach the video behind,
      // where they'd hide the controls.
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: BoxDecoration(
          color: const Color(0xFF141418),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          boxShadow: const [
            BoxShadow(color: Color(0x99000000), blurRadius: 32),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 12, 4),
              child: Row(
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder:
                        (child, a) => FadeTransition(
                          opacity: a,
                          child: SizeTransition(
                            sizeFactor: a,
                            axis: Axis.horizontal,
                            child: child,
                          ),
                        ),
                    child:
                        isMain
                            ? const SizedBox(width: 12, key: ValueKey(0))
                            : IconButton(
                              key: const ValueKey(1),
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                              tooltip: 'Back',
                              onPressed: _panelBack,
                            ),
                  ),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  PlayerRoundButton(
                    icon: Icons.close_rounded,
                    size: 34,
                    iconSize: 18,
                    tooltip: 'Close',
                    onTap: _closePanel,
                  ),
                ],
              ),
            ),
            Flexible(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 240),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder:
                      (cur, prev) => Stack(
                        alignment: Alignment.topCenter,
                        children: [...prev, if (cur != null) cur],
                      ),
                  transitionBuilder: (child, a) {
                    final incoming = child.key == ValueKey(view);
                    final dx = 0.08 * _panelDirection * (incoming ? 1 : -1);
                    return FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(
                          begin: Offset(dx, 0),
                          end: Offset.zero,
                        ).animate(a),
                        child: child,
                      ),
                    );
                  },
                  child: SingleChildScrollView(
                    key: ValueKey(view),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: body,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mainView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlayerSheetGroup(
          children: [
            PlayerSheetRow(
              icon: Icons.subtitles_rounded,
              label: 'Subtitles',
              value: _track == null ? 'Off' : 'On',
              nav: true,
              onTap: () => _goPanel('subtitles'),
            ),
            PlayerSheetRow(
              icon: Icons.text_fields_rounded,
              label: 'Subtitle style',
              value: '${_subSize.short} · ${_subBg.label}',
              nav: true,
              onTap: () => _goPanel('style'),
            ),
            if (_multipleSources)
              PlayerSheetRow(
                icon: Icons.dns_rounded,
                label: 'Source',
                value: _server?.name,
                nav: true,
                onTap: () => _goPanel('source'),
              ),
          ],
        ),
        PlayerSheetGroup(
          children: [
            PlayerSheetRow(
              icon: Icons.refresh_rounded,
              label: 'Reload video',
              description: 'If it froze or won\'t start',
              onTap: _reload,
            ),
          ],
        ),
        const PlayerSheetLabel('Keyboard'),
        const Padding(
          padding: EdgeInsets.fromLTRB(30, 4, 24, 4),
          child: Wrap(
            spacing: 18,
            runSpacing: 10,
            children: [
              _Shortcut(keys: ['Space'], label: 'Play / pause'),
              _Shortcut(keys: ['M'], label: 'Sound'),
              _Shortcut(keys: ['←', '→'], label: '10 seconds'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _subtitlesView() {
    final tracks = _tracks;
    final muted = TextStyle(
      color: Colors.white.withValues(alpha: 0.5),
      fontSize: 13,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlayerSheetGroup(
          children: [
            if (_track != null)
              _SyncRow(
                delay: _subDelay,
                onNudge: _nudgeSubDelay,
                onReset: () => setState(() => _subDelay = 0),
              ),
            PlayerSheetRow(
              icon: Icons.text_fields_rounded,
              label: 'Style',
              value: '${_subSize.short} · ${_subBg.label}',
              nav: true,
              onTap: () => _goPanel('style'),
            ),
          ],
        ),
        const PlayerSheetLabel('English'),
        if (_subsError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(30, 0, 18, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _subsError!,
                    style: const TextStyle(
                      color: Color(0xFFFF8A80),
                      fontSize: 13,
                    ),
                  ),
                ),
                // The list failed to load (not one file): offer a retry.
                if (_tracks == null && !_subsLoading)
                  TextButton(
                    onPressed: _loadTracks,
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    child: const Text('Try again'),
                  ),
              ],
            ),
          ),
        PlayerSheetGroup(
          children: [
            PlayerSheetRow(
              icon: Icons.subtitles_off_rounded,
              label: 'Off',
              selected: _track == null,
              onTap: () => _pickTrack(null),
            ),
            if (_subsLoading && tracks == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white54,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text('Searching for subtitles…', style: muted),
                  ],
                ),
              ),
            if (tracks != null && tracks.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Text('No subtitles found for this title.', style: muted),
              ),
            for (final t in tracks ?? const <WebSubtitleTrack>[])
              PlayerSheetRow(
                icon: Icons.subtitles_rounded,
                label: t.release,
                description: [
                  t.sourceName,
                  if (t.downloads > 0) '${_formatCount(t.downloads)} downloads',
                  if (t.hearingImpaired) 'SDH',
                ].join(' · '),
                value: _subsLoading && _track?.id == t.id ? 'Loading…' : null,
                selected: _track?.id == t.id,
                onTap: () => _pickTrack(t),
              ),
          ],
        ),
      ],
    );
  }

  Widget _styleView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SubtitleStylePreview(
          size: _subSize,
          background: _subBg,
          backdropPath: widget.backdropPath,
          height: 120,
        ),
        const PlayerSheetLabel('Size'),
        PlayerSegmented<SubtitleSize>(
          values: SubtitleSize.values,
          selected: _subSize,
          label: (s) => s.short,
          onChanged: (s) => _setSubStyle(size: s),
        ),
        const PlayerSheetLabel('Background'),
        PlayerSegmented<SubtitleBackground>(
          values: SubtitleBackground.values,
          selected: _subBg,
          label: (b) => b.label,
          onChanged: (b) => _setSubStyle(bg: b),
        ),
      ],
    );
  }

  Widget _sourceView() {
    return PlayerSheetGroup(
      children: [
        for (final s in _webServers)
          PlayerSheetRow(
            icon: Icons.dns_rounded,
            label: s.name,
            selected: s == _server,
            onTap: () => _switchServer(s),
          ),
      ],
    );
  }

  Widget _buildStallCard() {
    return Container(
      width: 420,
      padding: const EdgeInsets.fromLTRB(28, 26, 28, 24),
      decoration: BoxDecoration(
        color: const Color(0xFF141418),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 32)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.error_outline_rounded,
              color: AppColors.accentBright,
              size: 28,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '${_server?.name ?? 'This source'} isn\'t playing this title',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _webServers.length > 1
                ? 'It may be unavailable right now. Try again or switch source.'
                : 'It may be unavailable right now. Try again in a moment.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // With a single source, "Next source" would reload the same
              // one; Try again is the only action then.
              if (_webServers.length > 1) ...[
                _PillButton(label: 'Try again', onTap: _reload),
                const SizedBox(width: 12),
                _PillButton(
                  label: 'Next source',
                  primary: true,
                  onTap: _nextSource,
                ),
              ] else
                _PillButton(
                  label: 'Try again',
                  icon: Icons.refresh_rounded,
                  primary: true,
                  onTap: _reload,
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Title, with the season and episode under it for shows.
  Widget _titleBlock(double fontSize) {
    final episode =
        widget.mediaType == 'tv' && widget.seasonNumber != null
            ? 'Season ${widget.seasonNumber} · Episode ${widget.episodeNumber}'
            : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.title != null)
          Text(
            widget.title!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
        if (episode != null)
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              episode,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: fontSize - 4,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
      ],
    );
  }
}

String _formatTime(double seconds) {
  final s = seconds.floor();
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

/// 1234 → "1.2k".
String _formatCount(int n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
  return '$n';
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 32,
      height: 32,
      child: CircularProgressIndicator(
        color: AppColors.accent,
        strokeWidth: 2.5,
      ),
    );
  }
}

/// A round control with the keyboard key that does it beside it.
class _KeyButton extends StatelessWidget {
  const _KeyButton({
    required this.icon,
    required this.keyLabel,
    required this.onTap,
    this.size = 44,
    this.iconSize = 22,
  });

  final IconData icon;
  final String keyLabel;
  final VoidCallback onTap;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PlayerRoundButton(
          icon: icon,
          size: size,
          iconSize: iconSize,
          onTap: onTap,
        ),
        const SizedBox(width: 6),
        _KeyCap(keyLabel),
      ],
    );
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// A keyboard shortcut in the settings panel: key caps, then what it does.
class _Shortcut extends StatelessWidget {
  const _Shortcut({required this.keys, required this.label});

  final List<String> keys;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final k in keys) ...[_KeyCap(k), const SizedBox(width: 4)],
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12.5,
          ),
        ),
      ],
    );
  }
}

/// Subtitle timing, in the subtitles panel: earlier / later in 0.25s steps.
class _SyncRow extends StatelessWidget {
  const _SyncRow({
    required this.delay,
    required this.onNudge,
    required this.onReset,
  });

  final double delay;
  final ValueChanged<int> onNudge;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final hint =
        delay == 0
            ? 'Match them to the speech'
            : delay > 0
            ? 'Subtitles later'
            : 'Subtitles earlier';
    final value =
        delay == 0
            ? '0.00s'
            : '${delay > 0 ? '+' : '−'}${delay.abs().toStringAsFixed(2)}s';
    Widget step(IconData icon, int dir, String tooltip) => Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.1),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onNudge(dir),
          child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(icon, color: Colors.white, size: 18),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.av_timer_rounded,
              size: 18,
              color: Colors.white70,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Sync',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  hint,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          step(Icons.remove_rounded, -1, 'Earlier'),
          SizedBox(
            width: 62,
            child: Text(
              value,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          step(Icons.add_rounded, 1, 'Later'),
          IconButton(
            tooltip: 'Reset sync',
            onPressed: delay == 0 ? null : onReset,
            icon: Icon(
              Icons.restart_alt_rounded,
              size: 20,
              color:
                  delay == 0
                      ? Colors.white.withValues(alpha: 0.2)
                      : Colors.white70,
            ),
          ),
        ],
      ),
    );
  }
}

/// A short instruction shown above the control bar.
class _HintPill extends StatelessWidget {
  const _HintPill(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: playerHud(radius: 14, alpha: 0.78),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.keyboard_rounded, color: AppColors.gold, size: 18),
          const SizedBox(width: 10),
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// The play or pause icon, flashed in the middle when playback starts or
/// stops (the user's Space key does that, out of our sight).
class _PlayFlash extends StatelessWidget {
  const _PlayFlash({required this.count, required this.playing});

  final int count;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    return TweenAnimationBuilder<double>(
      key: ValueKey(count),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeOut,
      builder:
          (context, t, child) => Opacity(
            opacity: (1 - t).clamp(0.0, 1.0),
            child: Transform.scale(scale: 0.85 + 0.3 * t, child: child),
          ),
      child: Container(
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.5),
          shape: BoxShape.circle,
        ),
        child: Icon(
          playing ? Icons.play_arrow_rounded : Icons.pause_rounded,
          color: Colors.white,
          size: 46,
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.label,
    required this.onTap,
    this.icon,
    this.primary = false,
  });

  final String label;
  final IconData? icon;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: primary ? AppColors.accentGradient : null,
          color: primary ? null : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(100),
          border:
              primary
                  ? null
                  : Border.all(color: Colors.white.withValues(alpha: 0.18)),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, color: Colors.white, size: 18),
                  const SizedBox(width: 8),
                ],
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SourcePill extends StatelessWidget {
  const _SourcePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(100),
      child: InkWell(
        borderRadius: BorderRadius.circular(100),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.black : Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
