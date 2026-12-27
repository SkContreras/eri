import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:jiruhub/models/preview_event.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

enum MusicSource { audio, video, youtube }

abstract interface class MusicPlaybackBackend {
  Stream<bool> get playing;
  Stream<bool> get completed;
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<String> get errors;
  Future<void> open(String url);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}

/// Native backends can set a precise level. Web players expose mute only.
abstract interface class MusicVolume {
  Future<void> setVolume(double percent);
}

/// Only native video can lend pixels. Embedded players and audio don't need
/// access to a window, screen capture permission or a second media stream.
abstract interface class MusicFrameSampler {
  Future<Uint8List?> sampleFrame();
}

/// Turn decoding off on the active track without reopening or seeking it.
abstract interface class MusicVideoOutput {
  Future<void> setVideoEnabled(bool enabled);
}

abstract interface class MusicVideoSurface {
  Widget? get surface;
  Future<void> setMuted(bool muted);
  void cancelLoad();
}

typedef MusicPlaybackFactory = FutureOr<MusicPlaybackBackend> Function();
typedef MusicSourceFactory =
    FutureOr<MusicPlaybackBackend> Function(MusicSource source);

FutureOr<MusicPlaybackBackend> createMusicPlayer(MusicSource source) async {
  if (source == MusicSource.youtube) {
    return YouTubeMusicBackend(await createDesktopMusicYouTubeSession());
  }
  return MediaKitMusicBackend(video: source == MusicSource.video);
}

class MediaKitMusicBackend
    implements
        MusicPlaybackBackend,
        MusicVideoSurface,
        MusicFrameSampler,
        MusicVideoOutput,
        MusicVolume {
  MediaKitMusicBackend({bool video = false})
    : _player = Player(
        configuration: const PlayerConfiguration(title: 'Sameeri — Music'),
      ) {
    if (video) {
      final controller = VideoController(
        _player,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: false,
          // A software surface alone does not disable hardware decoding.
          hwdec: VanguardGuard.shared.blockNow ? 'no' : null,
        ),
      );
      _surface = Video(controller: controller, controls: null);
    }
  }

  final Player _player;
  Widget? _surface;

  @override
  Widget? get surface => _surface;
  @override
  Future<void> setVideoEnabled(bool enabled) async {
    if (_surface != null) {
      await _player.setVideoTrack(
        enabled ? VideoTrack.auto() : VideoTrack.no(),
      );
    }
  }

  @override
  Future<Uint8List?> sampleFrame() async {
    final platform = _player.platform;
    if (_surface == null || platform is! NativePlayer) return null;
    return platform.screenshot(format: null, sampleColors: true);
  }

  @override
  Stream<bool> get playing => _player.stream.playing;
  @override
  Stream<bool> get completed => _player.stream.completed;
  @override
  Stream<Duration> get position => _player.stream.position;
  @override
  Stream<Duration> get duration => _player.stream.duration;
  @override
  Stream<String> get errors => _player.stream.error;

  @override
  Future<void> open(String url) => _player.open(Media(url), play: false);
  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> dispose() => _player.dispose();
  @override
  Future<void> setMuted(bool muted) => _player.setVolume(muted ? 0 : 100);
  @override
  Future<void> setVolume(double percent) =>
      _player.setVolume(percent.clamp(0, 100));
  @override
  void cancelLoad() {}
}

class YouTubeMusicBackend implements MusicPlaybackBackend, MusicVideoSurface {
  YouTubeMusicBackend(PreviewSession session)
    : _player = session.player as YouTubePreviewPlayer,
      surface = session.surface;
  final YouTubePreviewPlayer _player;
  final _cancelled = Completer<void>();

  @override
  final Widget? surface;
  @override
  Stream<bool> get playing => _player.events
      .where(
        (event) =>
            event.type == PreviewEventType.playing ||
            event.type == PreviewEventType.paused ||
            event.type == PreviewEventType.buffering,
      )
      .map((event) => event.type == PreviewEventType.playing);
  @override
  Stream<bool> get completed => _player.events
      .where((event) => event.type == PreviewEventType.completed)
      .map((_) => true);
  @override
  Stream<Duration> get position =>
      _player.timeline.map((time) => time.position);
  @override
  Stream<Duration> get duration =>
      _player.timeline.map((time) => time.duration);
  @override
  Stream<String> get errors => _player.events
      .where(
        (event) =>
            event.type == PreviewEventType.error ||
            event.type == PreviewEventType.stopped,
      )
      .map((_) => 'YouTube');

  @override
  Future<void> open(String url) async {
    final asset = TrailerAsset.youtube(Uri.parse(url).queryParameters['v']);
    if (asset == null) throw const FormatException('Invalid YouTube video');
    final ready = Completer<void>();
    final subscription = _player.events.listen((event) {
      if (ready.isCompleted) return;
      if (event.type == PreviewEventType.ready ||
          event.type == PreviewEventType.error ||
          event.type == PreviewEventType.stopped) {
        ready.complete();
      }
    });
    try {
      // The WebView waits for its native surface. Its bridge does not load
      // the iframe until the library has opened the video explicitly.
      await _player.setVisible(true);
      await Future.any([
        _player.load(asset).then((_) => ready.future),
        _cancelled.future.then<void>((_) => throw StateError('Superseded')),
      ]).timeout(const Duration(seconds: 16));
    } finally {
      await subscription.cancel();
    }
  }

  @override
  void cancelLoad() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> dispose() => _player.dispose();
  @override
  Future<void> setMuted(bool muted) => _player.setMuted(muted);
}
