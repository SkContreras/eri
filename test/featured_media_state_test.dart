import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/controllers/featured_carousel_controller.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'preview_player_contract_test.dart' show FakeHost;
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';

class SavedAudioHost extends FakeHost implements PreferredPreviewAudio {
  SavedAudioHost(this.readMute,this.writeMute);
  final bool Function() readMute;
  final void Function(bool) writeMute;
  @override
  bool get preferredMuted => readMute();
  @override
  Future<void> setMuted(bool muted) async {
    await super.setMuted(muted);
    writeMute(muted);
  }
}

class TimingHost extends FakeHost implements ConfigurablePreviewDuration {
  TimingHost({super.autoConfirm});
  final limits = <Duration?>[];
  @override
  void setPreviewLimit(Duration? limit) => limits.add(limit);
}

void main() {
  testWidgets('full trailer keeps audible playback active past the short limit', (tester) async {
    final gate = PlaybackIsolation();
    final host = TimingHost(autoConfirm: false);
    final media = FeaturedMediaController(
      isolation: gate,
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)),
    );
    const featured = Featured(title: 'Trailer', overview: '', meta: [], backdrop: '', reason: '', match: null);
    media.selectAnime(featured, enabled: true, profile: HomePerformanceProfile.balanced,
      fullPreview: true, immediate: true, resolve: (_, __) async => TrailerAsset.youtube('abcdefghijk'));
    await tester.pump();
    await tester.pump();
    expect(host.limits, [null]);
    expect(host.calls, contains('muted:false'));
    host.stream.add(const PreviewEvent(PreviewEventType.interactionRequired));
    await tester.pump();
    expect(media.state, FeaturedMediaState.paused);
    expect(media.videoVisible, isTrue);
    host.stream.add(const PreviewEvent(PreviewEventType.playing));
    await tester.pump();
    await tester.pump(const Duration(minutes: 3));
    expect(media.state, FeaturedMediaState.playing);
    host.stream.add(const PreviewEvent(PreviewEventType.completed));
    await tester.pump();
    expect(media.state, FeaturedMediaState.finished);
    media.dispose();
    await tester.pump();
    gate.dispose();
  });

  testWidgets('duplicate playback events do not notify unchanged UI state', (tester) async {
    final gate = PlaybackIsolation();
    final host = FakeHost();
    final media = FeaturedMediaController(isolation: gate,
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    var notifications = 0;
    media.addListener(() => notifications++);
    media.select(null, enabled: false);
    expect(notifications, 0);
    media.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(media.state, FeaturedMediaState.playing);
    final playing = notifications;
    host.stream.add(const PreviewEvent(PreviewEventType.playing));
    host.stream.add(const PreviewEvent(PreviewEventType.playing));
    await tester.pump();
    expect(notifications, playing);
    host.stream.add(const PreviewEvent(PreviewEventType.buffering));
    await tester.pump();
    expect(media.state, FeaturedMediaState.buffering);
    expect(notifications, playing + 1);
    host.stream.add(const PreviewEvent(PreviewEventType.buffering));
    await tester.pump();
    expect(notifications, playing + 1);
    await media.toggleMute();
    expect(notifications, playing + 2);
    media.dispose();
    await tester.pump();
    gate.dispose();
  });

  testWidgets('preferred audio is applied to every new native session', (tester) async {
    final gate = PlaybackIsolation();
    var savedMute = false;
    final hosts = <SavedAudioHost>[];
    final media = FeaturedMediaController(isolation:gate,createSession:(_,__){
      final host = SavedAudioHost(()=>savedMute,(value)=>savedMute=value);
      hosts.add(host);
      return PreviewSession(YouTubePreviewPlayer(host));
    });
    media.select(TrailerAsset.youtube('abcdefghijk'),enabled:true);
    await tester.pump(const Duration(seconds:3));await tester.pump();
    expect(hosts.single.calls.first,'muted:false');
    expect(media.muted,isFalse);
    await media.toggleMute();
    expect(savedMute,isTrue);
    media.select(TrailerAsset.youtube('abcdefghij2'),enabled:true);
    await tester.pump(const Duration(seconds:3));await tester.pump();
    expect(hosts,hasLength(2));
    expect(hosts.last.calls.first,'muted:true');
    expect(media.muted,isTrue);
    media.dispose();await tester.pump();gate.dispose();
  });

  const anime = Featured(title:'Anime', overview:'', meta:[], backdrop:'',
    reason:'', match:null, youtubeId:'abcdefghijk');
  testWidgets('resolution is cancelled on manual selection; late result cannot allocate', (tester) async {
    final gate = PlaybackIsolation();
    final late = Completer<TrailerAsset?>();
    var cancelled = false;
    var searchStarted = false;
    var created = 0;
    final media = FeaturedMediaController(isolation:gate, createSession: (_, __) {
      created++; return null;
    });
    final carousel = FeaturedCarouselController(2, rotation:false);
    carousel.beforeSelectionChange = media.suspend;
    media.selectAnime(anime, enabled:true, profile:HomePerformanceProfile.balanced,
      resolve:(token, current) {
        searchStarted = true;
        token.whenCancel.then((_) { cancelled = true; });
        return late.future;
      });
    expect(searchStarted, isTrue);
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
  testWidgets('manual preview starts without the automatic selection delay', (tester) async {
    final gate=PlaybackIsolation();
    final host=FakeHost();
    final media=FeaturedMediaController(isolation:gate,
      createSession:(_,__)=>PreviewSession(YouTubePreviewPlayer(host)));
    media.selectAnime(anime,enabled:true,profile:HomePerformanceProfile.balanced,
      immediate:true,resolve:(_,__)async=>TrailerAsset.youtube('abcdefghijk'));
    await tester.pump();
    await tester.pump();
    expect(media.state,FeaturedMediaState.playing);
    expect(host.calls,contains('load:abcdefghijk'));
    media.dispose();
    await tester.pump();
    gate.dispose();
  });

  testWidgets('replacement waiting state never publishes an obsolete surface', (tester) async {
    final gate=PlaybackIsolation();
    final hosts=<FakeHost>[];
    final media=FeaturedMediaController(isolation:gate,createSession:(_,__){
      final host=FakeHost();hosts.add(host);
      return PreviewSession(YouTubePreviewPlayer(host),surface: const SizedBox());
    });
    media.select(TrailerAsset.youtube('abcdefghijk'),enabled:true);
    await tester.pump(const Duration(seconds:3));await tester.pump();
    expect(media.surface,isNotNull);
    final waitingSurfaces=<Object?>[];
    media.addListener((){
      if(media.state==FeaturedMediaState.waiting)waitingSurfaces.add(media.surface);
    });
    media.select(TrailerAsset.youtube('abcdefghij2'),enabled:true);
    expect(waitingSurfaces,[null]);
    await tester.pump();
    media.dispose();await tester.pump();gate.dispose();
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
  testWidgets('scroll pauses the active trailer, resumes only automatic pause and keeps the original budget', (tester) async {
    final gate = PlaybackIsolation();
    final host = FakeHost();
    final media = FeaturedMediaController(isolation:gate,
      createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    media.select(TrailerAsset.youtube('abcdefghijk'), enabled:true);
    await tester.pump(const Duration(seconds:3)); await tester.pump();
    expect(media.state, FeaturedMediaState.playing);
    media.setScrollPaused(true);
    await tester.pump();
    expect(host.calls,contains('pause'));
    expect(media.state,FeaturedMediaState.paused);
    expect(gate.previewReserved,isTrue);
    final pausedCalls = host.calls.where((c)=>c=='pause').length;
    media.setScrollPaused(true); await tester.pump();
    expect(host.calls.where((c)=>c=='pause').length,pausedCalls);
    media.setScrollPaused(false); await tester.pump();
    expect(media.state,FeaturedMediaState.playing);
    await media.togglePlayback(); await tester.pump();
    expect(media.state,FeaturedMediaState.paused);
    final plays = host.calls.where((c)=>c=='play').length;
    media.setScrollPaused(true); await tester.pump();
    media.setScrollPaused(false); await tester.pump();
    expect(host.calls.where((c)=>c=='play').length,plays);
    expect(media.state,FeaturedMediaState.paused);
    await tester.pump(const Duration(seconds:20)); await tester.pump();
    expect(media.state,FeaturedMediaState.finished);
    expect(gate.previewReserved,isFalse);
    media.dispose(); await tester.pump(); gate.dispose();
  });

  testWidgets('scroll before allocation cancels pending autoplay and pauses carousel rotation', (tester) async {
    final gate = PlaybackIsolation();
    var allocations=0;
    final media = FeaturedMediaController(isolation:gate,createSession:(_,__){
      allocations++;return null;
    });
    final carousel = FeaturedCarouselController(2,interval:const Duration(seconds:4));
    media.select(TrailerAsset.youtube('abcdefghijk'),enabled:true);
    media.setScrollPaused(true);
    carousel.setScrollPaused(true);
    await tester.pump(const Duration(seconds:15));
    expect(allocations,0);
    expect(carousel.index,0);
    expect(media.state,FeaturedMediaState.suspended);
    media.setScrollPaused(false);
    carousel.setScrollPaused(false);
    await tester.pump(const Duration(seconds:4));
    expect(carousel.index,1);
    carousel.dispose();media.dispose();await tester.pump();gate.dispose();
  });

  test('carousel busy states cover all active phases', () {
    expect(FeaturedMediaState.values.where((s) => s.holdsCarousel).toList(),
      [FeaturedMediaState.waiting, FeaturedMediaState.resolving,
       FeaturedMediaState.loading, FeaturedMediaState.buffering,
       FeaturedMediaState.playing, FeaturedMediaState.paused]);
  });
}
