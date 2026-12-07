import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';

import 'package:jiruhub/models/featured_media_state.dart';
import 'package:jiruhub/services/media/mediakit_preview_player.dart';
import 'package:jiruhub/services/media/preview_player.dart';
export 'package:jiruhub/models/featured_media_state.dart';

class FeaturedMediaController extends ChangeNotifier {
  FeaturedMediaState state = FeaturedMediaState.idle;
  PreviewPlayer? _player;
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
      final player = MediaKitPreviewPlayer();
      _player = player;
      video = player.video;
      void ready() {
        if (!_current(generation) || !player.hasFrame ||
            !player.playing || state != FeaturedMediaState.loading) return;
        _timer?.cancel();
        playing = true;
        _state(FeaturedMediaState.playing);
        if (_current(generation)) {
          _timer = Timer(_limit, () => _finish(generation));
        }
      }
      _subscriptions.add(player.widthChanges.listen((_) => ready()));
      _subscriptions.add(player.playingChanges.listen((isPlaying) {
        if (!_current(generation)) return;
        if (state == FeaturedMediaState.loading) { ready(); return; }
        if (state == FeaturedMediaState.playing && playing != isPlaying) {
          playing = isPlaying;
          notifyListeners();
        }
      }));
      _subscriptions.add(player.completedChanges.listen((done) {
        if (done) _finish(generation);
      }));
      _subscriptions.add(player.errors.listen((_) => _finish(generation, failed: true)));
      _timer = Timer(const Duration(seconds: 8), () => _finish(generation, failed: true));
      muted = !_initialSound;
      await player.setMuted(muted).timeout(const Duration(seconds: 5));
      if (!_current(generation)) return;
      await player.open(asset).timeout(const Duration(seconds: 8));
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
      await player.togglePlayback();
      if (_current(generation)) { playing = player.playing; notifyListeners(); }
    } catch (_) { _finish(generation, failed: true); }
  }

  Future<void> toggleMute() async {
    final player = _player;
    final generation = _generation;
    if (player == null) return;
    try {
      await player.setMuted(!muted);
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
