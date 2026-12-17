import 'package:jiruhub/edition.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'episode_engines.dart';
import 'web_servers.dart';
export 'web_servers.dart' show WebServer, WebServerRanking;

enum EpisodeWebState { idle, loading, ready, failed, blocked }

enum WebPlayback { waiting, openPlayer, unverified, playing, paused, ended, stalled, mediaError }

class WebVideoSample {
  const WebVideoSample(this.width, this.height, this.positionMs, this.durationMs, this.playing, this.ended,
      {this.frames, this.dropped});
  final int width, height, positionMs, durationMs;
  final bool playing, ended;
  final int? frames, dropped;
  int? get presented => frames == null ? null : frames! - (dropped ?? 0);
  String get resolution => '$width×$height';

  static WebVideoSample? parse(Object? value) {
    if (value is! String || value.length > 128) return null;
    try {
      final fields = jsonDecode(value);
      if (fields is! List || (fields.length != 6 && fields.length != 8) || !fields.every((v) => v is int)) return null;
      final v = fields.cast<int>();
      if (v[0] < 1 || v[0] > 16384 || v[1] < 1 || v[1] > 16384 ||
          v[2] < 0 || v[3] < 0 || v[2] > 86400000 || v[3] > 86400000 ||
          (v[3] > 0 && v[2] > v[3] + 500) ||
          !const [0,1].contains(v[4]) || !const [0,1].contains(v[5])) {
        return null;
      }
      if (v.length == 8 && (v[6] < 0 || v[6] > 100000000 ||
          v[7] < -1 || v[7] > v[6])) {
        return null;
      }
      return WebVideoSample(v[0], v[1], v[2], v[3], v[4] == 1, v[5] == 1,
          frames: v.length == 8 ? v[6] : null,
          dropped: v.length == 8 && v[7] >= 0 ? v[7] : null);
    } on FormatException { return null; }
  }
}

/// At most one native web surface. Admission is owned by the episode lease.
/// IDs also invalidate late load notifications and asynchronous COM creation.
class EpisodeWebSession extends ChangeNotifier {
  EpisodeWebSession({this.onPlayback, this.onFailure, this.allowed, this.browsing = false,
      this.ranking = const WebServerRanking(), this.onMeasured});
  final WebServerRanking ranking;
  final void Function(WebServer, PlaybackQualityResult)? onMeasured;
  final bool browsing;
  final VoidCallback? onPlayback, onFailure;
  final bool Function()? allowed;
  static const channel = MethodChannel('sameeri/episode_web');
  static EpisodeWebSession? _owner;
  static int _serial = 0;
  String _id = '';
  Timer? _timeout, _poll, _switchTimer, _suspendTimer;
  bool _closed = false, _visible = true, _confirmed = false;
  int _attempt = 0, _misses = 0;
  EpisodeWebState state = EpisodeWebState.idle;
  WebVideoSample? sample;
  int httpStatus = 0;
  WebPlayback playback = WebPlayback.waiting;
  int _serverMask = 0, _stationary = 0;
  WebServer? server;
  WebServer? _requested;
  WebServer? get requested => _requested;
  final Map<WebServer, WebPlayback> observations = {};
  List<WebServer> get servers => [
    for (final s in WebServer.values) if ((_serverMask & (1 << s.index)) != 0) s,
  ];
  bool get confirmed => _confirmed;
  bool _automatic = true;
  bool get automatic => !browsing && _automatic;
  bool get failedServer => playback == WebPlayback.mediaError ||
      playback == WebPlayback.stalled || playback == WebPlayback.unverified;

  WebServer? get alternative {
    final remaining = servers.where((s) => s != server && !observations.containsKey(s)).toList();
    // On equal evidence visit a fresh mirror before revisiting the default.
    final skipped = _initial;
    if (skipped != null && remaining.remove(skipped)) remaining.add(skipped);
    return ranking.preferred(_page?.host, remaining);
  }

  bool _decided = false;
  WebServer? _initial, _measuring;
  int _idlePolls = 0;
  final _loading = Stopwatch();
  WebVideoSample? _advancing;
  int? _startMs;
  final _interval = Stopwatch();
  int _played = 0, _buffer = 0, _interruptions = 0, _frames = 0, _dropped = 0;
  bool _buffering = false;

  void _track(WebVideoSample? prev, WebVideoSample? next, bool continuous,
      bool advanced, int delta) {
    final elapsed = _interval.elapsedMilliseconds;
    _interval..reset()..start();
    if (!continuous || next == null || prev == null || delta < 0 ||
        delta >= 16000 || elapsed > 10000) {
      _buffering = false;
      return;
    }
    if (next.dropped != null && prev.dropped != null) {
      final count = next.frames! - prev.frames!;
      final lost = next.dropped! - prev.dropped!;
      if (count > 0 && count <= 3000 && lost >= 0 && lost <= count) {
        _frames += count;
        _dropped += lost;
      }
    }
    if (advanced) {
      _played += elapsed;
      _buffering = false;
    } else if (_confirmed) {
      _buffer += elapsed;
      if (!_buffering) _interruptions++;
      _buffering = true;
    }
  }

  void _finishMeasurement() {
    final selected = _measuring, video = _advancing;
    if (!browsing && selected != null && selected.named && _requested == null &&
        (video != null || failedServer)) {
      onMeasured?.call(selected, PlaybackQualityResult(
        success: video != null, failed: failedServer, startMs: _startMs,
        width: video?.width, height: video?.height,
        playedMs: _played, bufferMs: _buffer, interruptions: _interruptions,
        frames: _frames, dropped: _dropped,
      ));
    }
    _measuring = null;
    _advancing = null;
    _startMs = null;
    _loading..stop()..reset();
    _interval..stop()..reset();
    _played = _buffer = _interruptions = _frames = _dropped = 0;
    _buffering = false;
  }

  // Give the default iframe a second sample. Its first report can be empty
  // while the parent waits for a cross-origin postMessage round trip.
  bool _tryEarlyChoice(int phase) {
    if (_decided || !automatic) return false;
    if (phase == 4 || phase == 3 || (_initial != null && (_initial != server || phase == 1))) {
      _decided = true;
      return false;
    }
    if (phase != 2 || server == null) return false;
    final best = ranking.preferred(_page?.host, servers, startup: true);
    if (best == null || best == server) {
      _decided = true;
      return false;
    }
    if (_initial == null) {
      _initial = server;
      _poll?.cancel();
      _poll = Timer(const Duration(milliseconds: 450), inspect);
      return false;
    }
    // A skipped default remains a fallback. Only an actual failure should
    // count against its history or remove it from this episode's choices.
    observations.remove(server);
    unawaited(selectServer(best));
    return true;
  }

  void setAutomatic(bool value) {
    if (browsing || _automatic == value) return;
    _automatic = value;
    _decided = true;
    _scheduleAlternative();
    notifyListeners();
  }

  void _scheduleAlternative() {
    _switchTimer?.cancel();
    if (!automatic || !failedServer || !_visible || _requested != null ||
        server == null || alternative == null) {
      return;
    }
    // Give a late progress/pause report and manual selection precedence.
    _switchTimer = Timer(const Duration(milliseconds: 750), () {
      final target = alternative;
      if (automatic && failedServer && target != null) unawaited(selectServer(target));
    });
  }

  bool get denied => httpStatus == 401 || httpStatus == 403 || httpStatus == 429;
  String? _profile;
  EpisodeSessionMode? _mode;
  Uri? _page;
  ({int x,int y,int w,int h})? _bounds;

  bool get _active => !_closed && identical(_owner, this) && _id.isNotEmpty;
  bool get mounted => state == EpisodeWebState.loading || state == EpisodeWebState.ready;

  Future<bool> _send(String method, String id, [Map<String, Object> extra = const {}]) async {
    try {
      return await channel.invokeMethod<bool>(method, {'id': id, ...extra})
          .timeout(const Duration(seconds: 3)) == true;
    } catch (_) { return false; }
  }

  Future<void> open(Uri page, String profile, EpisodeSessionMode mode) async {
    if (_closed || mode == EpisodeSessionMode.disabled || allowed?.call() == false) return;
    _page = page;
    _profile = profile;
    _mode = mode;
    _attempt = 0;
    await _start();
  }

  Future<void> _start() async {
    if (_closed || allowed?.call() == false) return;
    final previous = _owner;
    if (previous != null && previous != this) unawaited(previous.stop());
    _owner = this;
    _poll?.cancel();
    final id = _id = (++_serial).toString();
    final page = _page!;
    _resetDocument();
    state = EpisodeWebState.loading;
    notifyListeners();
    channel.setMethodCallHandler((call) async {
      final event = call.arguments;
      if (!_active || call.method != 'event' || event is! Map ||
          event['id'] != _id || id != _id || !mounted) {
        return;
      }
      if (allowed?.call() == false) {
        _fail(blocked: true);
        return;
      }
      switch (event['kind']) {
        case 'navigation':
          _resetDocument();
          state = EpisodeWebState.loading;
          _armTimeout(id);
          notifyListeners();
        case 'ready':
          _timeout?.cancel();
          final status = int.tryParse(event['data']?.toString() ?? '') ?? 0;
          httpStatus = status >= 100 && status < 600 ? status : 0;
          state = EpisodeWebState.ready;
          // The first hide may have preceded the native document creation.
          if (!_visible) {
            unawaited(_send('hide', id));
            _scheduleSuspend();
          }
          notifyListeners();
          if (httpStatus < 400) inspect();
        case 'failed':
          _fail();
        case 'blocked':
          _fail(blocked: true);
        case 'audio':
          // A user may start the player after polling stopped. Audio wakes
          // inspection only. It never counts as evidence of video progress.
          if (_visible && state == EpisodeWebState.ready && httpStatus < 400 &&
              (_poll?.isActive != true || playback == WebPlayback.openPlayer ||
               playback == WebPlayback.paused) && _switchTimer?.isActive != true) {
            refresh();
          }
        case 'sample':
          if (_visible && state == EpisodeWebState.ready && httpStatus < 400) {
            _acceptSample(event['data']);
          }
      }
    });
    _armTimeout(id);
    final ok = await _send('open', id, {
      'url': page.toString(), 'prefix': '${page.origin}/',
      'profile': _profile!, 'mode': _mode!.name,
    });
    if (id != _id || !_active || !mounted) return;
    if (!ok) { _fail(); return; }
    _layout();
    if (!_visible) unawaited(_send('hide', id));
  }

  void _armTimeout(String id) {
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 15), () {
      if (_active && id == _id && state == EpisodeWebState.loading) _fail();
    });
  }

  void _resetDocument() {
    _finishMeasurement();
    _initial = null;
    _idlePolls = 0;
    _decided = false;
    _switchTimer?.cancel();
    _poll?.cancel();
    _misses = _stationary = _serverMask = httpStatus = 0;
    server = _requested = null;
    observations.clear();
    _confirmed = false;
    sample = null;
    playback = WebPlayback.waiting;
  }

  void _acceptSample(Object? raw) {
    if (raw is! String || raw.length > 128) return;
    final Object? data;
    try { data = jsonDecode(raw); } on FormatException { return; }
    if (data is! List || data.any((v) => v is! int)) return;
    final values = data.cast<int>();
    var phase = 0, mask = 0;
    WebServer? selected;
    WebVideoSample? next;
    if (values.length == 1 && values.first == -1) {
      phase = 3;
    } else if (values.length == 4 || values.length == 10 || values.length == 12) {
      if (values[0] != 7 || values[1] < 0 || values[1] > 4 ||
          values[2] < 0 || values[2] > WebServer.values.length ||
          values[3] < 0 || values[3] >= (1 << WebServer.values.length) ||
          (values[1] == 4) != (values.length > 4)) {
        return;
      }
      phase = values[1];
      mask = values[3];
      if (values[2] > 0) {
        selected = WebServer.values[values[2]-1];
        if ((mask & (1 << selected.index)) == 0) return;
      }
      if (phase == 4) {
        next = WebVideoSample.parse(jsonEncode(values.sublist(4)));
        if (next == null) return;
      }
    } else if (values.isNotEmpty) {
      next = WebVideoSample.parse(raw);
      if (next == null) return;
    }
    if (_requested != null && selected != _requested) {
      // Latanime may label a MEGA iframe as OK. Only accept a replacement
      // of that very control, never a different tab's late reply.
      final lat = !isStoreEdition && (_page?.host == 'latanime.org' || _page?.host == 'www.latanime.org');
      final alias = (_requested == WebServer.ok && selected == WebServer.mega) ||
          (_requested == WebServer.mega && selected == WebServer.ok);
      if (!lat || !alias || mask & (1 << _requested!.index) != 0) return;
    }
    // A catalog without a video needs no recurring media queries. Navigation
    // restarts discovery, and the user can inspect a late dynamic player.
    if (browsing && values.isEmpty) _poll?.cancel();
    final wasFailed = failedServer;
    final old = (server, _serverMask, playback, sample?.resolution, _requested);
    if (server != selected) {
      if (_requested == null) {
        if (server != null) _decided = true; // In-page manual selection.
        _finishMeasurement();
      }
      _confirmed = false;
      _stationary = _misses = 0;
      sample = null;
    }
    _requested = null;
    server = selected;
    _serverMask = mask;
    final prev = sample;
    sample = next;
    if (next == null || !next.playing || next.ended) {
      _interval..stop()..reset();
      _buffering = false;
    }
    if (next == null) {
      _stationary = 0;
      playback = phase == 3 ? WebPlayback.mediaError : phase == 1 ?
          WebPlayback.openPlayer : _misses >= 6 ? WebPlayback.unverified : WebPlayback.waiting;
    } else if (!next.playing || next.ended) {
      _stationary = 0;
      playback = next.ended ? WebPlayback.ended :
          !_confirmed && next.positionMs == 0 ? WebPlayback.openPlayer : WebPlayback.paused;
    } else {
      final delta = prev == null ? 0 : next.positionMs - prev.positionMs;
      // A seek, a changed video or a single time update cannot confirm play.
      final continuous = prev != null && prev.playing && !prev.ended &&
          (prev.durationMs == 0 || next.durationMs == 0 ||
              (prev.durationMs - next.durationMs).abs() < 1500);
      final frameEvidence = prev?.presented == null || next.presented == null ||
          next.presented! > prev!.presented!;
      final advanced = continuous && delta > 0 && delta < 16000 && frameEvidence;
      _track(prev, next, continuous, advanced, delta);
      if (advanced) {
        playback = WebPlayback.playing;
        _stationary = _misses = 0;
        if (!_confirmed) {
          _confirmed = true;
          onPlayback?.call();
        }
      } else {
        // Media can arrive on the last discovery poll. Give the new video a
        // chance to advance before applying the missing-player timeout.
        if (prev == null || !prev.playing) _misses = 0;
        if (!continuous || delta < 0 || delta >= 16000) _stationary = 0;
        playback = ++_stationary >= 4 ? WebPlayback.stalled : WebPlayback.waiting;
      }
    }
    if (selected != null && selected.named && !browsing) {
      _measuring = selected;
      if (playback == WebPlayback.playing) {
        _advancing = next;
        _startMs ??= _loading.elapsedMilliseconds;
      }
      if (_advancing == null && playback == WebPlayback.waiting) {
        _loading.start();
      } else {
        // Do not charge time spent waiting for a gesture or a pause to a host.
        _loading.stop();
      }
    }
    if (_tryEarlyChoice(phase)) return;
    if (selected != null) observations[selected] = playback;
    if (failedServer) {
      _poll?.cancel();
    } else if (wasFailed && !browsing && _poll?.isActive != true) {
      // Late recovery cancelled the switch. Keep watching the current player.
      _misses = 0;
      _poll = Timer(const Duration(seconds: 1), inspect);
    }
    if (old != (server, _serverMask, playback, sample?.resolution, _requested)) {
      _scheduleAlternative();
      notifyListeners();
    } else if (failedServer && _switchTimer?.isActive != true) {
      _scheduleAlternative();
    }
  }

  void inspect() {
    _poll?.cancel();
    if (!_active || !_visible || state != EpisodeWebState.ready || httpStatus >= 400) return;
    if (allowed?.call() == false) { _fail(blocked: true); return; }
    // An intro or deliberate pause can last longer than the startup budget.
    // Keep noticing a subsequent (possibly muted) play in the episode view.
    final idle = !browsing && _requested == null &&
        (playback == WebPlayback.openPlayer || playback == WebPlayback.paused);
    if (idle) _misses = 0;
    _idlePolls = idle ? _idlePolls + 1 : 0;
    // Limit initial probing even when a provider never responds.
    if (_misses >= 6) {
      if (_requested != null || playback == WebPlayback.waiting || playback == WebPlayback.playing) {
        _unverified();
      }
      return;
    }
    _misses++;
    unawaited(_send('sample', _id));
    // Audio activity and explicit refresh still wake a paused or muted page.
    final delay = _idlePolls > 4 ? 15 :
        playback == WebPlayback.playing || playback == WebPlayback.paused ? 4 :
        _misses <= 2 ? 1 : 2;
    _poll = Timer(Duration(seconds: delay), inspect);
  }

  void _unverified() {
    final target = _requested ?? server;
    if (target != null) observations[target] = WebPlayback.unverified;
    _requested = null;
    sample = null;
    playback = WebPlayback.unverified;
    _scheduleAlternative();
    notifyListeners();
  }

  void refresh() {
    _idlePolls = 0;
    _switchTimer?.cancel();
    _misses = _stationary = 0;
    inspect();
  }

  Future<void> selectServer(WebServer target) async {
    if (!_active || !_visible || state != EpisodeWebState.ready || httpStatus >= 400 ||
        _requested != null ||
        !servers.contains(target) || target == server || allowed?.call() == false) {
      return;
    }
    final id = _id;
    _decided = true;
    _finishMeasurement();
    _loading.start();
    _poll?.cancel();
    _switchTimer?.cancel();
    _requested = target;
    observations[target] = WebPlayback.waiting;
    _confirmed = false;
    sample = null;
    playback = WebPlayback.waiting;
    notifyListeners();
    final ok = await _send('server', id, {'server': target.id});
    if (!_active || _id != id || _requested != target) return;
    if (!ok) {
      _unverified();
    } else {
      refresh();
    }
  }

  Future<bool> back() async => _active && mounted && allowed?.call() != false &&
      await _send('back', _id);

  Future<bool> reload() async => _active && mounted && allowed?.call() != false &&
      await _send('reload', _id);

  void _fail({bool blocked = false}) {
    if (!_active || !mounted) return;
    _timeout?.cancel();
    _poll?.cancel();
    _switchTimer?.cancel();
    unawaited(_send('close', _id));
    sample = null;
    if (!blocked && _attempt++ == 0 && !_confirmed) {
      final id = _id;
      state = EpisodeWebState.idle;
      _timeout = Timer(const Duration(milliseconds: 450), () {
        if (_active && id == _id) unawaited(_start());
      });
      return;
    }
    state = blocked ? EpisodeWebState.blocked : EpisodeWebState.failed;
    notifyListeners();
    onFailure?.call();
  }

  void layout(int x, int y, int w, int h) {
    final next = (x:x,y:y,w:w,h:h);
    if (w < 1 || h < 1 || next == _bounds) return;
    _bounds = next;
    _layout();
  }

  void _layout() {
    final rect = _bounds;
    if (!_active || !mounted || rect == null) return;
    unawaited(_send('bounds', _id, {'x':rect.x, 'y':rect.y, 'w':rect.w, 'h':rect.h}));
  }

  void visible(bool value) {
    if (_visible == value) return;
    _visible = value;
    _suspendTimer?.cancel();
    if (!_active || !mounted) return;
    unawaited(_send(value ? 'show' : 'hide', _id));
    if (value) {
      _layout();
      refresh();
    } else {
      _loading.stop();
      _interval..stop()..reset();
      _poll?.cancel();
      _switchTimer?.cancel();
      _scheduleSuspend();
    }
  }

  void _scheduleSuspend() {
    _suspendTimer?.cancel();
    // WebKitGTK handles hidden widgets. WebView2 also supports suspension.
    if (defaultTargetPlatform != TargetPlatform.windows || state != EpisodeWebState.ready) return;
    final id = _id;
    _suspendTimer = Timer(const Duration(seconds: 5), () {
      if (_active && _id == id && !_visible && state == EpisodeWebState.ready) {
        unawaited(_send('suspend', id));
      }
    });
  }

  Future<void> stop() async {
    _suspendTimer?.cancel();
    _timeout?.cancel();
    _poll?.cancel();
    final id = _id;
    _id = '';
    if (identical(_owner, this)) {
      _owner = null;
      channel.setMethodCallHandler(null);
    }
    _page = null;
    _profile = null;
    _resetDocument();
    state = EpisodeWebState.idle;
    if (id.isNotEmpty) {
      if (!_closed) notifyListeners();
      await _send('close', id);
    }
  }

  @override
  void dispose() {
    _closed = true;
    unawaited(stop());
    super.dispose();
  }
}
