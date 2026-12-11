import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';

class FakeHost implements YouTubePreviewHost {
  FakeHost({this.autoConfirm = true, this.autoReady = true, this.disposalBarrier});
  final bool autoConfirm;
  final bool autoReady;
  final Future<void>? disposalBarrier;
  bool disposalConfirmed = false;
  final stream = StreamController<PreviewEvent>.broadcast();
  final calls = <String>[];
  @override
  Stream<PreviewEvent> get events => stream.stream;
  @override
  Future<void> loadVideo(String id) async {
    calls.add('load:$id');
    if (autoReady) stream.add(const PreviewEvent(PreviewEventType.ready));
  }
  @override
  Future<void> play() async {
    calls.add('play');
    if (autoConfirm) stream.add(const PreviewEvent(PreviewEventType.playing));
  }
  @override
  Future<void> pause() async {
    calls.add('pause');
    stream.add(const PreviewEvent(PreviewEventType.paused));
  }
  @override
  Future<void> stop() async {
    calls.add('stop');
    stream.add(const PreviewEvent(PreviewEventType.stopped));
  }
  @override
  Future<void> setMuted(bool muted) async { calls.add('muted:$muted'); }
  @override
  Future<void> dispose() async {
    calls.add('dispose');
    final barrier = disposalBarrier;
    if (barrier != null) await barrier;
    await stream.close();
    disposalConfirmed = true;
  }
}

void main() {
  test('YouTube adapter forwards commands', () async {
    final host = FakeHost();
    final player = YouTubePreviewPlayer(host);
    await player.setMuted(true);
    await player.load(TrailerAsset.youtube('abcdefghijk')!);
    await player.play();
    await player.pause();
    await player.stop();
    await player.dispose();
    expect(host.calls, ['muted:true', 'load:abcdefghijk', 'play', 'pause', 'stop', 'dispose']);
  });

  testWidgets('economy does not create a player', (tester) async {
    var calls = 0;
    final controller = FeaturedMediaController(createSession: (_, __) {
      calls++;
      return null;
    });
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true,
      profile: HomePerformanceProfile.economy);
    await tester.pump(const Duration(seconds: 4));
    expect(controller.state, FeaturedMediaState.idle);
    expect(calls, 0);
    controller.dispose();
    await tester.pump();
  });

  testWidgets('broadcast event detachment does not block confirmed native cleanup', (tester) async {
    final host = FakeHost();
    final gate = PlaybackIsolation();
    final controller = FeaturedMediaController(isolation: gate,
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(controller.state, FeaturedMediaState.playing);
    expect(host.stream.hasListener, isTrue);
    controller.skip();
    expect(host.stream.hasListener, isFalse);
    expect(controller.videoVisible, isFalse);
    // No wall-clock sleep or runAsync: fake-clock cancellation bookkeeping
    // must not be a dependency of native teardown.
    await tester.pump();
    expect(host.calls, containsAllInOrder(['stop', 'dispose']));
    expect(gate.previewReserved, isFalse);
    expect(controller.state, FeaturedMediaState.finished);
    controller.dispose();
    await tester.pump();
    gate.dispose();
  });

  testWidgets('global preview slot and profile limit are enforced', (tester) async {
    final host = FakeHost();
    final profiles = <HomePerformanceProfile>[];
    final first = FeaturedMediaController(createSession: (_, profile) {
      // This callback executes during tester.pump's guarded async scope.
      // Record observations here; assert outside production's catch boundary.
      profiles.add(profile);
      return PreviewSession(YouTubePreviewPlayer(host));
    });
    var secondCalls = 0;
    final second = FeaturedMediaController(createSession: (_, __) {
      secondCalls++;
      return null;
    });
    final asset = TrailerAsset.youtube('abcdefghijk');
    first.select(asset, enabled: true, limit: const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(profiles, [HomePerformanceProfile.balanced]);
    expect(first.state, FeaturedMediaState.playing, reason: '${first.error}');
    expect(PlaybackIsolation.shared.previewReserved, isTrue);
    second.select(asset, enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(secondCalls, 0);
    expect(second.state, FeaturedMediaState.failed);
    await tester.pump(const Duration(seconds: 17));
    await tester.pump();
    expect(first.state, FeaturedMediaState.finished);
    expect(host.calls, containsAllInOrder(['stop', 'dispose']));
    expect(host.disposalConfirmed, isTrue);
    expect(PlaybackIsolation.shared.previewReserved, isFalse);
    first.dispose();
    second.dispose();
    await tester.pump();
  });

  testWidgets('loading and ready cannot expose a video; only playing can', (tester) async {
    final host = FakeHost(autoConfirm: false);
    final controller = FeaturedMediaController(
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(host.calls, containsAllInOrder(['muted:false', 'load:abcdefghijk', 'play']));
    expect(controller.state, FeaturedMediaState.loading);
    expect(controller.videoVisible, isFalse);
    host.stream.add(const PreviewEvent(PreviewEventType.playing));
    await tester.pump();
    expect(controller.videoVisible, isTrue);
    host.stream.add(const PreviewEvent(PreviewEventType.buffering));
    await tester.pump();
    expect(controller.videoVisible, isFalse);
    expect(controller.state, FeaturedMediaState.buffering);
    host.stream.add(const PreviewEvent(PreviewEventType.playing));
    await tester.pump();
    expect(controller.videoVisible, isTrue);
    host.stream.add(const PreviewEvent(PreviewEventType.completed));
    await tester.pump();
    expect(controller.state, FeaturedMediaState.finished);
    expect(controller.videoVisible, isFalse);
    expect(host.calls, containsAllInOrder(['stop', 'dispose']));
    controller.dispose();
    await tester.pump();
  });

  testWidgets('missing playback confirmation times out and releases resources', (tester) async {
    final host = FakeHost(autoConfirm: false);
    final controller = FeaturedMediaController(
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(controller.state, FeaturedMediaState.loading);
    await tester.pump(HomePerformanceProfile.balanced.previewStartTimeout);
    await tester.pump();
    expect(controller.state, FeaturedMediaState.failed);
    expect(controller.error?.kind, TrailerErrorKind.loadTimeout);
    expect(controller.videoVisible, isFalse);
    expect(controller.surface, isNull);
    expect(host.calls, containsAllInOrder(['stop', 'dispose']));
    controller.dispose();
    await tester.pump();
  });

  testWidgets('late readiness gets a separate, non-renewable startup window', (tester) async {
    const profile = HomePerformanceProfile.balanced;
    const beforeDeadline = Duration(milliseconds: 100);
    final host = FakeHost(autoReady: false, autoConfirm: false);
    final controller = FeaturedMediaController(
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(profile.previewDelay);
    await tester.pump();
    await tester.pump(profile.previewLoadTimeout - beforeDeadline);
    host.stream.add(const PreviewEvent(PreviewEventType.ready));
    host.stream.add(const PreviewEvent(PreviewEventType.buffering));
    await tester.pump();
    await tester.pump(profile.previewStartTimeout - beforeDeadline);
    expect(controller.state, FeaturedMediaState.buffering);
    host.stream.add(const PreviewEvent(PreviewEventType.ready));
    await tester.pump();
    await tester.pump(beforeDeadline);
    expect(controller.state, FeaturedMediaState.failed);
    expect(controller.error?.kind, TrailerErrorKind.loadTimeout);
    expect(host.calls, containsAllInOrder(['stop', 'dispose']));
    controller.dispose();
    await tester.pump();
  });

  testWidgets('changing anime rejects late playback events from old session', (tester) async {
    final host = FakeHost(autoConfirm: false);
    final controller = FeaturedMediaController(
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    controller.select(null, enabled: false);
    host.stream.add(const PreviewEvent(PreviewEventType.playing));
    await tester.pump();
    expect(controller.state, FeaturedMediaState.idle);
    expect(controller.videoVisible, isFalse);
    expect(host.calls, containsAllInOrder(['stop', 'dispose']));
    controller.dispose();
    await tester.pump();
  });

  testWidgets('controller uses only the common events and commands', (tester) async {
    final host = FakeHost();
    final controller = FeaturedMediaController(
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true,
      limit: const Duration(seconds: 20));
    expect(controller.state, FeaturedMediaState.waiting);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(controller.state, FeaturedMediaState.playing);
    expect(controller.playing, isTrue);
    expect(controller.muted, isFalse);
    await controller.togglePlayback();
    await tester.pump();
    expect(controller.playing, isFalse);
    expect(controller.state, FeaturedMediaState.paused);
    await controller.toggleMute();
    expect(controller.muted, isTrue);
    controller.skip();
    await tester.pump();
    expect(controller.state, FeaturedMediaState.finished);
    expect(host.calls, containsAllInOrder(['muted:false', 'load:abcdefghijk', 'play', 'pause', 'muted:true', 'stop', 'dispose']));
    controller.dispose();
  });
}
