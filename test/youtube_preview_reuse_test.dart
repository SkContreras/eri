import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/preview_session.dart';

class ReusableFake implements ReusablePreviewPlayer {
  ReusableFake({this.failReset = false, this.disposalBarrier});
  final bool failReset;
  final Future<void>? disposalBarrier;
  bool disposalConfirmed = false;
  final calls = <String>[];
  final stream = StreamController<PreviewEvent>.broadcast();
  @override
  bool get supportsReuse => true;
  @override
  Stream<PreviewEvent> get events => stream.stream;
  @override
  Future<void> load(TrailerAsset asset) async { calls.add('load:${asset.reference}'); }
  @override
  Future<void> play() async {
    calls.add('play');
    stream.add(const PreviewEvent(PreviewEventType.playing));
  }
  @override
  Future<void> pause() async {}
  @override
  Future<void> setMuted(bool muted) async { calls.add('mute:$muted'); }
  @override
  Future<void> resetForReuse() async {
    calls.add('reset');
    if (failReset) throw StateError('missing acknowledgement');
  }
  @override
  Future<void> stop() async { calls.add('stop'); }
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
  final first = TrailerAsset.youtube('abcdefghijk')!;
  final second = TrailerAsset.youtube('abcdefghij2')!;
  testWidgets('opt-in reuse keeps one surface and lease; episode releases it', (tester) async {
    final gate = PlaybackIsolation();
    final player = ReusableFake();
    var created = 0;
    final controller = FeaturedMediaController(isolation: gate,
      reuseYouTubeBetweenSelections: true, createSession: (_, __) {
        created++;
        return PreviewSession(player, surface: const SizedBox());
      });
    controller.select(first, enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(controller.state, FeaturedMediaState.playing);
    final surface = controller.surface;
    controller.select(second, enabled: true);
    await tester.pump();
    expect(controller.surface, same(surface));
    expect(gate.previewReserved, isTrue);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(created, 1);
    expect(player.calls, ['mute:false','load:abcdefghijk','play','reset',
      'mute:false','load:abcdefghij2','play']);
    final episode = gate.reserveEpisode();
    await tester.pump();
    await episode.ready;
    expect(player.calls, containsAllInOrder(['stop','dispose']));
    expect(controller.surface, isNull);
    expect(controller.state, FeaturedMediaState.suspended);
    expect(gate.tryAcquirePreview(), isNull);
    episode.release();
    controller.dispose();
    await tester.pump();
    gate.dispose();
  });
  testWidgets('failed reset destroys the old player before creating another', (tester) async {
    final gate = PlaybackIsolation();
    final players = <ReusableFake>[];
    final disposal = Completer<void>();
    final previousDisposals = <bool>[];
    final previousLastCommands = <String>[];
    final controller = FeaturedMediaController(isolation: gate,
      reuseYouTubeBetweenSelections: true, createSession: (_, __) {
        if (players.isNotEmpty) {
          previousDisposals.add(players.last.disposalConfirmed);
          previousLastCommands.add(players.last.calls.lastOrNull ?? '');
        }
        final player = ReusableFake(failReset: players.isEmpty,
          disposalBarrier: players.isEmpty ? disposal.future : null);
        players.add(player);
        return PreviewSession(player, surface: const SizedBox());
      });
    controller.select(first, enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    controller.select(second, enabled: true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(players.first.calls, containsAllInOrder(['reset','stop','dispose']));
    expect(players.first.disposalConfirmed, isFalse);
    expect(players.length, 1, reason: 'The failed reset must wait for confirmed disposal');
    expect(gate.previewReserved, isTrue);
    expect(controller.videoVisible, isFalse);
    disposal.complete();
    await tester.pump();
    await tester.pump();
    expect(players.length, 2, reason: '${controller.error}');
    expect(previousLastCommands, ['dispose']);
    expect(previousDisposals, [true]);
    expect(players.last.calls, contains('load:abcdefghij2'));
    controller.select(null, enabled: false);
    await tester.pump();
    expect(players.last.calls.last, 'dispose');
    expect(gate.previewReserved, isFalse);
    controller.dispose();
    await tester.pump();
    gate.dispose();
  });
}
