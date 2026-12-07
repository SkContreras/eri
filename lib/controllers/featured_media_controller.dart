import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';

enum FeaturedMediaState { idle, waiting, loading, playing, finished, failed }

class FeaturedMediaController extends ChangeNotifier {
  FeaturedMediaState state = FeaturedMediaState.idle;
  Player? _player;
  VideoController? video;
  Timer? _timer;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  int _generation = 0;
  bool _disposed = false;
  bool muted = true;
  bool playing = false;
  bool _initialSound = false;
  Duration _limit = const Duration(seconds: 30);
  static Future<void> _queue = Future.value();

  void _state(FeaturedMediaState next) {
    state = next;
    if (!_disposed) notifyListeners();
  }

  void select(TrailerAsset? asset, {required bool enabled,
      Duration limit = const Duration(seconds: 30), bool initialSound = false}) {
    if (_disposed) return;
    _limit = limit;
    _initialSound = initialSound;
    final generation = ++_generation;
    _timer?.cancel();
    _release();
    if (!enabled || limit <= Duration.zero || asset == null || asset.source != TrailerSource.directVideo) {
      _state(FeaturedMediaState.idle);
      return;
    }
    _state(FeaturedMediaState.waiting);
    if (!_current(generation)) return;
    _timer = Timer(const Duration(seconds: 3), () {
      _queue = _queue.then((_) => _start(asset, generation));
    });
  }

  bool _current(int generation) => !_disposed && generation == _generation;

  Future<void> _start(TrailerAsset asset, int generation) async {
    if (!_current(generation)) return;
    _state(FeaturedMediaState.loading);
    if (!_current(generation)) return;
    try {
      final player = Player();
      _player = player;
      video = VideoController(player);
      void ready() {
        if (!_current(generation) || (player.state.width ?? 0) <= 0 ||
            !player.state.playing || state != FeaturedMediaState.loading) return;
        _timer?.cancel();
        playing = true;
        _state(FeaturedMediaState.playing);
        if (_current(generation)) {
          _timer = Timer(_limit, () => _finish(generation));
        }
      }
      _subscriptions.add(player.stream.width.listen((_) => ready()));
      _subscriptions.add(player.stream.playing.listen((isPlaying) {
        if (!_current(generation)) return;
        if (state == FeaturedMediaState.loading) { ready(); return; }
        if (state == FeaturedMediaState.playing && playing != isPlaying) {
          playing = isPlaying;
          notifyListeners();
        }
      }));
      _subscriptions.add(player.stream.completed.listen((done) {
        if (done) _finish(generation);
      }));
      _subscriptions.add(player.stream.error.listen((_) => _finish(generation, failed: true)));
      _timer = Timer(const Duration(seconds: 8), () => _finish(generation, failed: true));
      muted = !_initialSound;
      await player.setVolume(muted ? 0 : 100).timeout(const Duration(seconds: 5));
      if (!_current(generation)) return;
      await player.open(Media(asset.reference)).timeout(const Duration(seconds: 8));
      ready();
    } catch (_) {
      _finish(generation, failed: true);
    }
  }

  void _finish(int generation, {bool failed = false}) {
    if (!_current(generation)) return;
    ++_generation;
    _timer?.cancel();
    _release();
    _state(failed ? FeaturedMediaState.failed : FeaturedMediaState.finished);
  }

  void skip() => _finish(_generation);

  Future<void> togglePlayback() async {
    final player = _player;
    final generation = _generation;
    if (player == null || state != FeaturedMediaState.playing) return;
    try {
      await player.playOrPause();
      if (_current(generation)) { playing = player.state.playing; notifyListeners(); }
    } catch (_) { _finish(generation, failed: true); }
  }

  Future<void> toggleMute() async {
    final player = _player;
    final generation = _generation;
    if (player == null) return;
    try {
      await player.setVolume(muted ? 100 : 0);
      if (_current(generation)) { muted = !muted; notifyListeners(); }
    } catch (_) { _finish(generation, failed: true); }
  }

  void _release() {
    final player = _player;
    final subscriptions = List<StreamSubscription<dynamic>>.of(_subscriptions);
    _subscriptions.clear();
    _player = null;
    video = null;
    muted = true;
    playing = false;
    _queue = _queue.then((_) async {
      for (final sub in subscriptions) {
        try { await sub.cancel(); } catch (_) {}
      }
      try { await player?.dispose(); } catch (_) {}
    });
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _timer?.cancel();
    _release();
    super.dispose();
  }
}
