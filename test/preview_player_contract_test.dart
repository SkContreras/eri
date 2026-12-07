import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';

class FakeHost implements YouTubePreviewHost {
  final stream = StreamController<PreviewEvent>.broadcast();
  final calls = <String>[];
  @override
  Stream<PreviewEvent> get events => stream.stream;
  @override
  Future<void> loadVideo(String id) async {
    calls.add('load:$id');
    stream.add(const PreviewEvent(PreviewEventType.ready));
  }
  @override
  Future<void> play() async {
    calls.add('play');
    stream.add(const PreviewEvent(PreviewEventType.playing));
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
  Future<void> dispose() async { calls.add('dispose'); await stream.close(); }
}

void main() {
  test('YouTube adapter rejects direct media and forwards commands', () async {
    final host = FakeHost();
    final player = YouTubePreviewPlayer(host);
    await expectLater(player.load(TrailerAsset.direct('https://example.org/a.mp4')!),
      throwsA(isA<TrailerError>()));
    await player.setMuted(true);
    await player.load(TrailerAsset.youtube('abcdefghijk')!);
    await player.play();
    await player.pause();
    await player.stop();
    await player.dispose();
    expect(host.calls, ['muted:true', 'load:abcdefghijk', 'play', 'pause', 'stop', 'dispose']);
  });

  testWidgets('controller uses only the common events and commands', (tester) async {
    final host = FakeHost();
    final controller = FeaturedMediaController(
      createSession: (_) => PreviewSession(YouTubePreviewPlayer(host)));
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true,
      limit: const Duration(seconds: 20));
    expect(controller.state, FeaturedMediaState.waiting);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(controller.state, FeaturedMediaState.playing);
    expect(controller.playing, isTrue);
    await controller.togglePlayback();
    await tester.pump();
    expect(controller.playing, isFalse);
    await controller.toggleMute();
    expect(controller.muted, isFalse);
    controller.skip();
    await tester.pump();
    expect(controller.state, FeaturedMediaState.finished);
    expect(host.calls, containsAllInOrder(['muted:true', 'load:abcdefghijk', 'play', 'pause', 'muted:false', 'stop', 'dispose']));
    controller.dispose();
  });
}
