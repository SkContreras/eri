import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'episode_engines.dart';

enum EpisodeWebState { idle, loading, ready, failed, blocked }

class WebVideoSample {
  const WebVideoSample(this.width, this.height, this.positionMs, this.durationMs, this.playing, this.ended);
  final int width, height, positionMs, durationMs;
  final bool playing, ended;
  String get resolution => '$width×$height';

  static WebVideoSample? parse(Object? value) {
    if (value is! String || value.length > 128) return null;
    try {
      final fields = jsonDecode(value);
      if (fields is! List || fields.length != 6 || !fields.every((v) => v is int)) return null;
      final v = fields.cast<int>();
      if (v[0] < 1 || v[0] > 16384 || v[1] < 1 || v[1] > 16384 ||
          v[2] < 0 || v[3] < 0 || v[2] > 86400000 || v[3] > 86400000 ||
          (v[3] > 0 && v[2] > v[3] + 500) ||
          !const [0,1].contains(v[4]) || !const [0,1].contains(v[5])) {
        return null;
      }
      return WebVideoSample(v[0], v[1], v[2], v[3], v[4] == 1, v[5] == 1);
    } on FormatException { return null; }
  }
}

/// At most one native web surface. Admission is owned by the episode lease.
/// IDs also invalidate late load notifications and asynchronous COM creation.
class EpisodeWebSession extends ChangeNotifier {
  EpisodeWebSession({this.onPlayback, this.onFailure, this.allowed});
  final VoidCallback? onPlayback, onFailure;
  final bool Function()? allowed;
  static const channel = MethodChannel('sameeri/episode_web');
  static EpisodeWebSession? _owner;
  static int _serial = 0;
  String _id = '';
  Timer? _timeout, _poll;
  bool _closed = false, _visible = true, _confirmed = false;
  int _attempt = 0, _misses = 0;
  EpisodeWebState state = EpisodeWebState.idle;
  WebVideoSample? sample;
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
    _misses = 0;
    _confirmed = false;
    sample = null;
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
        case 'ready':
          _timeout?.cancel();
          state = EpisodeWebState.ready;
          // The first hide may have preceded the native document creation.
          if (!_visible) unawaited(_send('hide', id));
          notifyListeners();
          inspect();
        case 'failed':
          _fail();
        case 'blocked':
          _fail(blocked: true);
        case 'sample':
          final next = WebVideoSample.parse(event['data']);
          final prev = sample;
          if (next != null && prev != null && !_confirmed && next.playing &&
              next.positionMs > prev.positionMs && next.positionMs - prev.positionMs < 16000) {
            _confirmed = true;
            onPlayback?.call();
          }
          sample = next;
          if (next?.playing == true) _misses = 0;
          if (next?.resolution != prev?.resolution || next?.playing != prev?.playing) notifyListeners();
      }
    });
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 15), () {
      if (_active && id == _id && state == EpisodeWebState.loading) _fail();
    });
    final ok = await _send('open', id, {
      'url': page.toString(), 'prefix': '${page.origin}/',
      'profile': _profile!, 'mode': _mode!.name,
    });
    if (id != _id || !_active || !mounted) return;
    if (!ok) { _fail(); return; }
    _layout();
    if (!_visible) unawaited(_send('hide', id));
  }

  void inspect() {
    _poll?.cancel();
    if (!_active || !_visible || state != EpisodeWebState.ready) return;
    if (allowed?.call() == false) { _fail(blocked: true); return; }
    unawaited(_send('sample', _id));
    // Stop polling opaque players and paused media after a short startup
    // window. The info button can start another observation window.
    if (sample == null || !sample!.playing) {
      if (++_misses >= 6) return;
    }
    _poll = Timer(Duration(seconds: _confirmed ? 10 : 2), inspect);
  }

  void refresh() { _misses = 0; inspect(); }

  void _fail({bool blocked = false}) {
    if (!_active || !mounted) return;
    _timeout?.cancel();
    _poll?.cancel();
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
    if (!_active || !mounted) return;
    unawaited(_send(value ? 'show' : 'hide', _id));
    if (value) { _layout(); refresh(); } else { _poll?.cancel(); }
  }

  Future<void> stop() async {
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
    sample = null;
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
