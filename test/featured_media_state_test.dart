import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/controllers/featured_carousel_controller.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'preview_player_contract_test.dart' show FakeHost;
import 'youtube_preview_reuse_test.dart' show ReusableFake;
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';

void main() {
  const anime = Featured(title:'Anime', overview:'', meta:[], backdrop:'',
    reason:'', match:null, youtubeId:'abcdefghijk');
  testWidgets('resolution is cancelled on manual selection; late result cannot allocate', (tester) async {
    final gate = PlaybackIsolation();
    final late = Completer<TrailerAsset?>();
    var cancelled = false;
    var created = 0;
    final media = FeaturedMediaController(isolation:gate, createSession: (_, __) {
      created++; return null;
    });
    final carousel = FeaturedCarouselController(2, rotation:false);
    carousel.beforeSelectionChange = media.suspend;
    media.selectAnime(anime, enabled:true, profile:HomePerformanceProfile.balanced,
      resolve:(token, current) {
        token.whenCancel.then((_) { cancelled = true; });
        return late.future;
      });
    expect(media.state, FeaturedMediaState.waiting);
    await tester.pump(const Duration(seconds:3));
    expect(media.state, FeaturedMediaState.resolving);
    carousel.next();
    expect(media.state, FeaturedMediaState.suspended);
    await tester.pump();
    expect(cancelled, isTrue);
    late.complete(TrailerAsset.youtube('abcdefghijk'));
    await tester.pump();
    expect(created, 0);
    carousel.dispose(); media.dispose(); await tester.pump(); gate.dispose();
  });
  testWidgets('buffering and pause do not extend the original session budget', (tester) async {
    final gate = PlaybackIsolation();
    final host = FakeHost();
    final media = FeaturedMediaController(isolation:gate,
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    media.select(TrailerAsset.youtube('abcdefghijk'), enabled:true);
    await tester.pump(const Duration(seconds:3)); await tester.pump();
    expect(media.state, FeaturedMediaState.playing);
    await tester.pump(const Duration(seconds:10));
    host.stream.add(const PreviewEvent(PreviewEventType.buffering));
    await tester.pump();
    expect(media.state, FeaturedMediaState.buffering);
    expect(media.videoVisible, isFalse);
    host.stream.add(const PreviewEvent(PreviewEventType.playing));
    await tester.pump();
    await media.togglePlayback(); await tester.pump();
    expect(media.state, FeaturedMediaState.paused);
    await tester.pump(const Duration(seconds:10)); await tester.pump();
    expect(media.state, FeaturedMediaState.finished);
    expect(gate.previewReserved, isFalse);
    media.dispose(); await tester.pump(); gate.dispose();
  });
  testWidgets('direct sound opt-in and shorter duration do not affect YouTube', (tester) async {
    final gate = PlaybackIsolation();
    final player = ReusableFake();
    final media = FeaturedMediaController(isolation:gate,
      createSession: (_, __) => PreviewSession(player));
    media.select(TrailerAsset.direct('https://example.org/a.mp4'), enabled:true,
      initialSound:true, limit:const Duration(seconds:10));
    await tester.pump(const Duration(seconds:3)); await tester.pump();
    expect(media.muted, isFalse);
    expect(player.calls, contains('mute:false'));
    await tester.pump(const Duration(seconds:10)); await tester.pump();
    expect(media.state, FeaturedMediaState.finished);
    media.dispose(); await tester.pump(); gate.dispose();
  });
  test('carousel busy states cover all active phases', () {
    expect(FeaturedMediaState.values.where((s) => s.holdsCarousel).toList(),
      [FeaturedMediaState.waiting, FeaturedMediaState.resolving,
       FeaturedMediaState.loading, FeaturedMediaState.buffering,
       FeaturedMediaState.playing, FeaturedMediaState.paused]);
  });
}
