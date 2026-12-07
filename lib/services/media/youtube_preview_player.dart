import 'dart:async';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'preview_player.dart';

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

class YouTubePreviewPlayer implements ReusablePreviewPlayer, VisibilityAwarePreviewPlayer {
  YouTubePreviewPlayer(this._host);
  final YouTubePreviewHost _host;
  bool _disposed = false;
  bool _loaded = false;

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
    if (asset.source != TrailerSource.youtube) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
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
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _loaded = false;
    await _host.dispose();
  }

  /// The browser fallback cannot provide embedded playback events.
  static Future<bool> openExternal(TrailerAsset asset) {
    if (asset.source != TrailerSource.youtube) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
    return ExternalBrowserService.open(
      Uri.https('www.youtube.com', '/watch', {'v': asset.reference}),
    );
  }
}
