import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/media/preview_circuit_breaker.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';

import 'music_controller_test.dart' show ControlledMusicPlayer, settle, song;
import 'preview_player_contract_test.dart' show FakeHost;

class FailingDisposeHost extends FakeHost {
  @override
  Future<void> dispose() async {
    calls.add('dispose');
    throw StateError('native disposal failed');
  }
}

class DeferredMuteHost extends FakeHost {
  Completer<void>? muteBarrier;

  @override
  Future<void> setMuted(bool muted) async {
    calls.add('muted:$muted');
    await muteBarrier?.future;
  }
}

FeaturedMediaController previews(
  PlaybackIsolation isolation,
  PreviewSessionFactory create,
) => FeaturedMediaController(
  isolation: isolation,
  createSession: create,
  circuit: PreviewCircuitBreaker(),
  cache: TrailerCache(),
);

void main() {
  test('shutdown retains music cleanup after its widget is disposed', () async {
    final gate = PlaybackIsolation();
    final player = ControlledMusicPlayer()..disposing = Completer<void>();
    final music = MusicController(
      isolation: gate,
      enabled: true,
      createPlayer: () => player,
    )..setQueue([song('1')]);
    await music.play(0);

    music.dispose();
    final firstClose = music.close();
    expect(identical(firstClose, music.close()), isTrue);
    var finished = false;
    final shutdown = gate.shutdown.shutdown().then((_) => finished = true);
    await settle();
    expect(finished, isFalse);
    expect(gate.tryAcquirePreview(), isNull);

    player.disposing!.complete();
    await shutdown;
    expect(finished, isTrue);
    expect(player.calls.where((call) => call == 'dispose'), hasLength(1));
    gate.dispose();
  });

  test('shutdown waits for pending music creation and prevents open', () async {
    final gate = PlaybackIsolation();
    final creating = Completer<MusicPlaybackBackend>();
    final player = ControlledMusicPlayer()..disposing = Completer<void>();
    final music = MusicController(
      isolation: gate,
      enabled: true,
      createPlayer: () => creating.future,
    )..setQueue([song('1')]);
    final starting = music.play(0);
    await settle();
    var finished = false;
    final shutdown = gate.shutdown.shutdown().then((_) => finished = true);
    creating.complete(player);
    await settle();
    expect(player.calls, ['stop', 'dispose']);
    expect(finished, isFalse);

    player.disposing!.complete();
    await starting;
    await shutdown;
    expect(player.calls, ['stop', 'dispose']);
    music.dispose();
    gate.dispose();
  });

  test('an earlier music disposal error remains visible at app exit', () async {
    final gate = PlaybackIsolation();
    final player = ControlledMusicPlayer()..failDispose = true;
    final music = MusicController(
      isolation: gate,
      enabled: true,
      createPlayer: () => player,
    )..setQueue([song('1')]);
    await music.play(0);
    await music.stop();
    music.dispose();

    await expectLater(
      gate.shutdown.shutdown(),
      throwsA(isA<PlaybackShutdownException>()),
    );
    expect(gate.previewReserved, isTrue);
    expect(player.calls.where((call) => call == 'dispose'), hasLength(1));
    gate.dispose();
  });

  testWidgets('preview cleanup stays pending beyond its former timeout', (
    tester,
  ) async {
    final gate = PlaybackIsolation();
    final disposal = Completer<void>();
    final host = FakeHost(disposalBarrier: disposal.future);
    final media = previews(
      gate,
      (_, __) => PreviewSession(YouTubePreviewPlayer(host)),
    );
    media.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();

    media.dispose();
    var finished = false;
    final shutdown = gate.shutdown.shutdown().then((_) => finished = true);
    await tester.pump(const Duration(seconds: 6));
    expect(host.calls, contains('dispose'));
    expect(finished, isFalse);
    expect(gate.previewReserved, isTrue);

    disposal.complete();
    await tester.pump();
    await shutdown;
    expect(host.calls.where((call) => call == 'dispose'), hasLength(1));
    expect(gate.previewReserved, isFalse);
    gate.dispose();
  });

  testWidgets('shutdown includes a preview session still being created', (
    tester,
  ) async {
    final gate = PlaybackIsolation();
    final creating = Completer<PreviewSession?>();
    final disposal = Completer<void>();
    final host = FakeHost(disposalBarrier: disposal.future);
    final media = previews(gate, (_, __) => creating.future);
    media.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(gate.previewReserved, isTrue);

    var finished = false;
    final shutdown = gate.shutdown.shutdown().then((_) => finished = true);
    media.dispose();
    creating.complete(PreviewSession(YouTubePreviewPlayer(host)));
    await tester.pump();
    expect(host.calls, ['dispose']);
    expect(finished, isFalse);

    disposal.complete();
    await tester.pump();
    await shutdown;
    expect(host.calls, ['dispose']);
    gate.dispose();
  });

  testWidgets('failed disposal of a late preview cancels successful shutdown', (
    tester,
  ) async {
    final gate = PlaybackIsolation();
    final creating = Completer<PreviewSession?>();
    final host = FailingDisposeHost();
    final media = previews(gate, (_, __) => creating.future);
    media.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();

    final expectation = expectLater(
      gate.shutdown.shutdown(),
      throwsA(isA<PlaybackShutdownException>()),
    );
    creating.complete(PreviewSession(YouTubePreviewPlayer(host)));
    await tester.pump();
    await expectation;
    expect(host.calls, ['dispose']);
    expect(gate.previewReserved, isTrue);
    media.dispose();
    await tester.pump();
    gate.dispose();
  });

  testWidgets('a command timeout does not finish underlying native work', (
    tester,
  ) async {
    final gate = PlaybackIsolation();
    final host = DeferredMuteHost();
    final media = previews(
      gate,
      (_, __) => PreviewSession(YouTubePreviewPlayer(host)),
    );
    media.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    host.muteBarrier = Completer<void>();
    final changing = media.toggleMute();
    var finished = false;
    final shutdown = gate.shutdown.shutdown().then((_) => finished = true);
    await tester.pump(const Duration(seconds: 6));
    expect(host.disposalConfirmed, isTrue);
    expect(finished, isFalse);

    host.muteBarrier!.complete();
    await tester.pump();
    await changing;
    await shutdown;
    media.dispose();
    gate.dispose();
  });

  test(
    'YouTube disposal shares its pending result with every caller',
    () async {
      final disposal = Completer<void>();
      final host = FakeHost(disposalBarrier: disposal.future);
      final player = YouTubePreviewPlayer(host);
      final first = player.dispose();
      final second = player.dispose();
      expect(identical(first, second), isTrue);
      expect(host.calls, ['dispose']);
      disposal.complete();
      await first;
      expect(identical(first, player.dispose()), isTrue);
      expect(host.disposalConfirmed, isTrue);
    },
  );
}
