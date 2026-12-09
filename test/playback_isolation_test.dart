import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/models/trailer_asset.dart';

class ControlledPreview implements PreviewPlayer {
  final stream = StreamController<PreviewEvent>.broadcast();
  final released = Completer<void>();
  final calls = <String>[];
  @override
  Stream<PreviewEvent> get events => stream.stream;
  @override
  Future<void> load(TrailerAsset asset) async { calls.add('load'); }
  @override
  Future<void> play() async {
    calls.add('play');
    stream.add(const PreviewEvent(PreviewEventType.playing));
  }
  @override
  Future<void> pause() async { calls.add('pause'); }
  @override
  Future<void> setMuted(bool muted) async { calls.add('mute:$muted'); }
  @override
  Future<void> stop() async { calls.add('stop'); }
  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await released.future;
    await stream.close();
  }
}

void main() {
  test('episode reservation blocks previews until every episode lease is released', () async {
    final gate = PlaybackIsolation();
    final first = gate.reserveEpisode();
    final second = gate.reserveEpisode();
    await first.ready;
    expect(gate.tryAcquirePreview(), isNull);
    first.release();
    expect(gate.tryAcquirePreview(), isNull);
    second.release();
    final preview = gate.tryAcquirePreview();
    expect(preview, isNotNull);
    expect(gate.tryAcquirePreview(), isNull);
    preview!.release();
    gate.dispose();
  });

  testWidgets('episode waits for real preview disposal and ignores late events', (tester) async {
    final gate = PlaybackIsolation();
    final player = ControlledPreview();
    var created = 0;
    final controller = FeaturedMediaController(isolation: gate,
      createSession: (_, __) { created++; return PreviewSession(player); });
    final asset = TrailerAsset.youtube('abcdefghijk');
    controller.select(asset, enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(controller.videoVisible, isTrue);
    final episode = gate.reserveEpisode();
    var ready = false;
    unawaited(episode.ready.then<void>((_) { ready = true; }));
    await tester.pump();
    expect(controller.videoVisible, isFalse);
    expect(controller.state, FeaturedMediaState.suspended);
    expect(player.calls, containsAllInOrder(['stop', 'dispose']));
    expect(ready, isFalse);
    controller.select(asset, enabled: true);
    await tester.pump(const Duration(seconds: 6));
    expect(created, 1);
    expect(ready, isFalse);
    expect(gate.previewReserved, isTrue);
    player.released.complete();
    await tester.pump();
    expect(ready, isTrue);
    expect(gate.tryAcquirePreview(), isNull);
    episode.release();
    final next = gate.tryAcquirePreview();
    expect(next, isNotNull);
    next!.release();
    controller.dispose();
    await tester.pump();
    gate.dispose();
  });

  testWidgets('cancelling during native creation retains the lease until stale session disposal', (tester) async {
    final gate = PlaybackIsolation();
    final player = ControlledPreview();
    final creating = Completer<PreviewSession?>();
    var created = 0;
    final controller = FeaturedMediaController(isolation: gate,
      createSession: (_, __) { created++; return creating.future; });
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    expect(created, 1);
    expect(gate.previewReserved, isTrue);
    final episode = gate.reserveEpisode();
    var ready = false;
    unawaited(episode.ready.then<void>((_) { ready = true; }));
    await tester.pump();
    expect(controller.state, FeaturedMediaState.suspended);
    creating.complete(PreviewSession(player));
    await tester.pump();
    expect(player.calls, ['dispose']);
    expect(ready, isFalse);
    expect(gate.tryAcquirePreview(), isNull);
    player.released.complete();
    await tester.pump();
    expect(ready, isTrue);
    expect(gate.previewReserved, isFalse);
    expect(controller.videoVisible, isFalse);
    episode.release();
    controller.dispose();
    await tester.pump();
    gate.dispose();
  });

  testWidgets('opening an episode cancels a pending preview before allocation', (tester) async {
    final gate = PlaybackIsolation();
    var created = 0;
    final controller = FeaturedMediaController(isolation: gate,
      createSession: (_, __) { created++; return null; });
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    final episode = gate.reserveEpisode();
    await tester.pump(const Duration(seconds: 4));
    expect(created, 0);
    expect(controller.state, FeaturedMediaState.suspended);
    await episode.ready;
    episode.release();
    controller.dispose();
    await tester.pump();
    gate.dispose();
  });
}
