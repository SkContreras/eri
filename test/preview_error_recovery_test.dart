import 'dart:io';
import 'package:flutter/services.dart' show MethodCall;
import 'package:jiruhub/services/media/preview_recovery.dart';
import 'package:jiruhub/services/media/preview_native_health.dart';
import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_candidate.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_circuit_breaker.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';
import 'preview_player_contract_test.dart' show FakeHost;

void main() {
  const yt = TrailerSource.youtube;
  const infra = TrailerError(TrailerErrorKind.infrastructure);
  TrailerError code(int code) => TrailerError(TrailerErrorKind.playback, code:code);
  test('official codes have distinct recovery rules', () {
    expect(code(2).reason, PreviewFailureReason.invalidReference);
    expect(code(5).reason, PreviewFailureReason.html5);
    expect(code(100).retryAlternative, isTrue);
    expect(code(101).reason, PreviewFailureReason.embeddingDenied);
    expect(code(150).retryAlternative, isTrue);
    expect(code(153).reason, PreviewFailureReason.clientIdentity);
    expect(code(153).retryAlternative, isFalse);
    expect(code(429).reason, PreviewFailureReason.rateLimited);
  });
  test('three infrastructure failures, cooldown, recovery and persistent identity failure', () {
    var now = DateTime.utc(2026,12,6);
    final gate = PreviewCircuitBreaker(clock:() => now);
    gate.failure(yt, infra); gate.failure(yt, code(100)); gate.failure(yt, infra);
    expect(gate.failures(yt), 2);
    expect(gate.allows(yt), isTrue);
    gate.failure(yt, infra);
    expect(gate.allows(yt), isFalse);
    now = now.add(const Duration(minutes:5));
    expect(gate.allows(yt), isTrue);
    gate.failure(yt, infra);
    expect(gate.allows(yt), isFalse);
    now = now.add(const Duration(minutes:5));
    gate.success(yt);
    expect(gate.failures(yt), 0);
    gate.failure(yt, code(153));
    now = now.add(const Duration(minutes:6));
    expect(gate.allows(yt), isFalse);
    gate.success(yt);
    expect(gate.allows(yt), isFalse);
  });
  test('Retry-After seconds/date and provider-specific cooldown', () async {
    var now = DateTime.utc(2026,12,6,12);
    final gate = TrailerProviderBackoff(clock:() => now);
    expect(TrailerProviderBackoff.retryDelay('Sun, 06 Dec 2026 12:02:00 GMT', now),
      const Duration(minutes:2));
    expect(TrailerProviderBackoff.retryDelay(null, now), const Duration(minutes:1));
    const provider = PreviewDiagnosticProvider.jikan;
    final req = RequestOptions(path:'https://example.org');
    await expectLater(gate.request<void>(provider, () async {
      throw DioException(requestOptions:req, response:Response<void>(
        requestOptions:req, statusCode:429, headers:Headers.fromMap({'retry-after':['120']})));
    }), throwsA(isA<DioException>()));
    expect(gate.allows(provider), isFalse);
    expect(gate.allows(PreviewDiagnosticProvider.tmdb), isTrue);
    await expectLater(gate.request<void>(provider, () async { fail('must not request'); }),
      throwsA(isA<ProviderCoolingDown>()));
    now = now.add(const Duration(seconds:120));
    expect(gate.allows(provider), isTrue);
  });
  test('reference invalidation preserves external playback for embed-denied only', () {
    var now = DateTime.utc(2026,12,6);
    final cache = TrailerCache(clock:() => now);
    final a = TrailerAsset.youtube('abcdefghijk')!;
    final b = TrailerAsset.youtube('abcdefghij2')!;
    cache.store('anime',[TrailerCandidate(asset:a),TrailerCandidate(asset:b)]);
    cache.reject(a, embedOnly:true);
    expect(cache.isRejected(a), isFalse);
    expect(cache.isRejected(a, embedding:true), isTrue);
    cache.reject(b, embedOnly:false);
    expect(cache.lookup('anime')!.single.asset, a);
    expect(cache.isRejected(b), isTrue);
    now = now.add(const Duration(hours:24));
    expect(cache.isRejected(a, embedding:true), isFalse);
    expect(cache.isRejected(b), isFalse);
  });
  test('diagnostics do not serialize arbitrary error values', () {
    final fields = PreviewDiagnostics.fields(PreviewDiagnosticEvent.failure,
      generation:24, source:yt,
      error:const TrailerError(TrailerErrorKind.playback, code:'token=secret'));
    expect(jsonEncode(fields), isNot(contains('secret')));
    expect(fields.keys.toSet(), {'event','generation','source','reason'});
    expect(PreviewDiagnostics.fields(PreviewDiagnosticEvent.failure,error:code(153))['code'],153);
  });
  testWidgets('restricted candidate is replaced only after confirmed disposal', (tester) async {
    final isolation = PlaybackIsolation();
    final circuit = PreviewCircuitBreaker();
    final cache = TrailerCache();
    final hosts = <FakeHost>[];
    final disposal = Completer<void>();
    final previousDisposals = <bool>[];
    final previousLastCommands = <String>[];
    final media = FeaturedMediaController(isolation:isolation,circuit:circuit,cache:cache,
      createSession: (_, __) {
        // The factory is invoked within controller error handling and may
        // execute during a guarded pump. Capture facts, not test assertions.
        if (hosts.isNotEmpty) {
          previousDisposals.add(hosts.last.disposalConfirmed);
          previousLastCommands.add(hosts.last.calls.lastOrNull ?? '');
        }
        final host = FakeHost(autoConfirm:hosts.isNotEmpty,
          disposalBarrier:hosts.isEmpty ? disposal.future : null);
        hosts.add(host);
        return PreviewSession(YouTubePreviewPlayer(host));
      });
    final first = TrailerAsset.youtube('abcdefghijk')!;
    final second = TrailerAsset.youtube('abcdefghij2')!;
    const anime = Featured(title:'Anime',overview:'',meta:[],backdrop:'',reason:'',match:null);
    media.selectAnime(anime,enabled:true,profile:HomePerformanceProfile.balanced,
      resolveAlternatives:(_,__) async => [first,second]);
    await tester.pump(const Duration(seconds:3)); await tester.pump();
    expect(hosts,hasLength(1));
    hosts.first.stream.add(PreviewEvent.failure(code(101)));
    await tester.pump(); await tester.pump();
    expect(hosts.first.calls, containsAllInOrder(['stop', 'dispose']));
    expect(hosts.first.disposalConfirmed, isFalse);
    expect(isolation.previewReserved, isTrue);
    expect(hosts, hasLength(1), reason: 'A pending disposal must block replacement');
    expect(media.videoVisible, isFalse);
    disposal.complete();
    await tester.pump(); await tester.pump();
    expect(hosts,hasLength(2), reason: '${media.error}');
    expect(previousLastCommands, ['dispose']);
    expect(previousDisposals, [true]);
    expect(hosts.last.calls,contains('load:abcdefghij2'));
    expect(media.state,FeaturedMediaState.playing);
    expect(cache.isRejected(first,embedding:true),isTrue);
    expect(cache.isRejected(first),isFalse);
    expect(circuit.failures(yt),0);
    media.dispose(); await tester.pump(); isolation.dispose();
  });
  testWidgets('three initialization failures prevent fourth native allocation', (tester) async {
    final isolation = PlaybackIsolation();
    final circuit = PreviewCircuitBreaker();
    var calls = 0;
    final media = FeaturedMediaController(isolation:isolation,circuit:circuit,
      createSession: (_,__) { calls++; throw StateError('native error'); });
    for (var i=0;i<4;i++) {
      media.select(TrailerAsset.youtube('abcdefghijk'),enabled:true);
      await tester.pump(const Duration(seconds:3)); await tester.pump();
      expect(media.state,FeaturedMediaState.failed);
    }
    expect(calls,3);
    expect(circuit.allows(yt),isFalse);
    expect(media.error?.kind,TrailerErrorKind.circuitOpen);
    expect(isolation.previewReserved,isFalse);
    media.dispose(); await tester.pump(); isolation.dispose();
  });

  test('dirty exit protects exactly the next session, explicit mode is local', () async {
    final temp = await Directory.systemTemp.createTemp('sameeri-preview-');
    addTearDown(() => temp.delete(recursive: true));
    final file = File('${temp.path}/session');
    for (final dirty in [true, false]) {
      if (dirty) await file.writeAsBytes([1]);
      final session = PreviewRecovery();
      await session.begin(file);
      expect(session.safeMode, dirty);
      await session.cleanExit();
      await session.cleanExit();
      expect(await file.length(), 0);
    }
    final forced = PreviewRecovery();
    await forced.begin(file, force: true);
    expect(forced.safeMode, isTrue);
    await forced.cleanExit();
    final unavailable = PreviewRecovery();
    await unavailable.begin(File('${temp.path}/missing/session'));
    expect(unavailable.safeMode, isTrue);
    await unavailable.cleanExit();
  });

  testWidgets('only native ready can unblock a registered surface, late events are ignored', (tester) async {
    final circuit = PreviewCircuitBreaker();
    var ready = 0;
    final errors = <TrailerError>[];
    final hook = PreviewNativeHealth(27, () => ready++, errors.add, circuit: circuit)..attach();
    addTearDown(hook.detach);
    Future<void> send(String method, int id, [String? stage]) =>
        PreviewNativeHealth.dispatch(MethodCall(method, {
          'controllerId': id, 'stage': stage, 'status': -2005270523,
        }));
    await send('onViewCreated', 27);
    await send('ready', 28);
    await send('failure', 27, 'unknown');
    expect(ready, 0);
    expect(errors, isEmpty);
    await send('ready', 27);
    await send('ready', 27);
    expect(ready, 1);
    await send('failure', 27, 'deviceLost');
    await send('failure', 27, 'gpuExited');
    expect(errors.single.kind, TrailerErrorKind.graphics);
    expect(circuit.allows(yt), isFalse);
    hook.detach();
    await send('ready', 27);
    expect(ready, 1);
  });

  testWidgets('native timeouts, WebKit exits and GPU faults block reentry before resolution', (tester) async {
    for (final stage in [NativeStage.nativeWait, NativeStage.webkitExited, NativeStage.gpuExited]) {
      var now = DateTime.utc(2026, 12, 26);
      final gate = PreviewCircuitBreaker(clock: () => now);
      final isolation = PlaybackIsolation();
      var calls = 0;
      final media = FeaturedMediaController(isolation: isolation, circuit: gate,
        createSession: (_, __) { calls++; return null; });
      final errors = <TrailerError>[];
      final hook = PreviewNativeHealth(42, () {}, errors.add, circuit: gate)..attach();
      if (stage == NativeStage.nativeWait) {
        hook.timeout(stage);
      } else {
        await PreviewNativeHealth.dispatch(MethodCall('failure', {
          'controllerId': 42, 'stage': stage.name, 'status': 1,
        }));
      }
      gate.success(yt);
      expect(gate.allows(yt), isFalse);
      expect(errors.single.kind, stage == NativeStage.gpuExited
          ? TrailerErrorKind.graphics : TrailerErrorKind.infrastructure);
      const anime = Featured(title:'Anime',overview:'',meta:[],backdrop:'',reason:'',match:null);
      media.selectAnime(anime, enabled:true, profile:HomePerformanceProfile.balanced,
        resolve:(_,__) async { calls++; return TrailerAsset.youtube('abcdefghijk'); });
      await tester.pump(const Duration(seconds: 4));
      expect(media.error?.kind, TrailerErrorKind.circuitOpen);
      expect(calls, 0);
      expect(isolation.previewReserved, isFalse);
      now = now.add(PreviewCircuitBreaker.cooldown);
      expect(gate.allows(yt), isTrue);
      hook.detach();
      media.dispose();
      await tester.pump();
      isolation.dispose();
    }
  });

  testWidgets('GPU failure during playback closes the player and holds its lease until release', (tester) async {
    final isolation = PlaybackIsolation();
    final gate = PreviewCircuitBreaker();
    final barrier = Completer<void>();
    final host = FakeHost(disposalBarrier: barrier.future);
    final media = FeaturedMediaController(isolation: isolation, circuit: gate,
        createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)));
    media.select(TrailerAsset.youtube('abcdefghijk'), enabled:true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    host.stream.add(const PreviewEvent.failure(TrailerError(TrailerErrorKind.graphics)));
    await tester.pump();
    expect(media.state, FeaturedMediaState.failed);
    expect(media.videoVisible, isFalse);
    expect(gate.allows(yt), isFalse);
    expect(isolation.previewReserved, isTrue);
    expect(host.calls, containsAllInOrder(['stop', 'dispose']));
    barrier.complete();
    await tester.pump();
    expect(isolation.previewReserved, isFalse);
    media.dispose();
    await tester.pump();
    isolation.dispose();
  });
}
