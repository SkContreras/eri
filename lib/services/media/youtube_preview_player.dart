import 'dart:async';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'preview_player.dart';
import 'youtube_bridge_protocol.dart';

/// Platform bridge contract. A WebKitGTK or WebView2 host implements this
/// using the official iframe player API, not extracted media URLs.
abstract class YouTubePreviewHost {
  Stream<PreviewEvent> get events;
  Future<void> loadVideo(String videoId);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> setMuted(bool muted);
  Future<void> dispose();
}

abstract class ReusableYouTubePreviewHost implements YouTubePreviewHost {
  bool get supportsReuse;
  Future<void> resetForReuse();
}

abstract class VisibilityAwareYouTubeHost implements YouTubePreviewHost {
  Future<void> setVisible(bool visible);
}

abstract interface class YouTubeMusicPlayback {
  Stream<YouTubeTimeline> get timeline;
  Future<void> seek(Duration position);
}

class YouTubePreviewPlayer implements ReusablePreviewPlayer, VisibilityAwarePreviewPlayer, PreferredPreviewAudio, YouTubeMusicPlayback, ConfigurablePreviewDuration {
  YouTubePreviewPlayer(this._host);
  final YouTubePreviewHost _host;
  bool _disposed = false;
  bool _loaded = false;
  Future<void>? _disposeWork;

  @override
  void setPreviewLimit(Duration? limit) {
    final host = _host;
    if (host is ConfigurablePreviewDuration) {
      (host as ConfigurablePreviewDuration).setPreviewLimit(limit);
    }
  }

  @override
  Stream<YouTubeTimeline> get timeline {
    final host = _host;
    return host is YouTubeMusicPlayback
        ? (host as YouTubeMusicPlayback).timeline
        : const Stream.empty();
  }

  @override
  Future<void> seek(Duration position) async {
    _ensureActive();
    final host = _host;
    if (_loaded && host is YouTubeMusicPlayback) {
      await (host as YouTubeMusicPlayback).seek(position);
    }
  }

  @override
  bool get preferredMuted {
    final host = _host;
    return host is PreferredPreviewAudio ? (host as PreferredPreviewAudio).preferredMuted : false;
  }

  @override
  bool get supportsReuse {
    final host = _host;
    return !_disposed && host is ReusableYouTubePreviewHost && host.supportsReuse;
  }

  @override
  Future<void> resetForReuse() async {
    _ensureActive();
    final host = _host;
    if (host is! ReusableYouTubePreviewHost || !host.supportsReuse) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
    _loaded = false;
    await host.resetForReuse();
  }

  @override
  Future<void> setVisible(bool visible) async {
    if (_disposed) return;
    final host = _host;
    if (host is VisibilityAwareYouTubeHost) await host.setVisible(visible);
  }

  static const htmlAsset = 'assets/html/youtube_preview.html';

  @override
  Stream<PreviewEvent> get events => _host.events;

  void _ensureActive() {
    if (_disposed) throw const TrailerError(TrailerErrorKind.unavailable);
  }

  @override
  Future<void> load(TrailerAsset asset) async {
    _ensureActive();
    if (_loaded) await stop();
    await _host.loadVideo(asset.reference);
    _loaded = true;
  }

  @override
  Future<void> play() async {
    _ensureActive();
    if (_loaded) await _host.play();
  }

  @override
  Future<void> pause() async {
    _ensureActive();
    if (_loaded) await _host.pause();
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _loaded = false;
    await _host.stop();
  }

  @override
  Future<void> setMuted(bool muted) async {
    _ensureActive();
    await _host.setMuted(muted);
  }

  @override
  Future<void> dispose() {
    final existing = _disposeWork;
    if (existing != null) return existing;
    final done = Completer<void>();
    _disposeWork = done.future;
    _disposed = true;
    _loaded = false;
    Future<void>.sync(_host.dispose).then(done.complete,
      onError: (Object error, StackTrace stack) => done.completeError(error, stack));
    return done.future;
  }

  /// The browser fallback cannot provide embedded playback events.
  static Future<bool> openExternal(TrailerAsset asset) {
    return ExternalBrowserService.open(
      Uri.https('www.youtube.com', '/watch', {'v': asset.reference}),
    );
  }
}
