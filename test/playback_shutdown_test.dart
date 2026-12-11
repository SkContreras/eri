import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  test(
    'application exit retains a close started by a departing owner',
    () async {
      final shutdown = PlaybackShutdown();
      final disposing = Completer<void>();
      var calls = 0;
      final registration = shutdown.register(
        name: 'departing route',
        close: () {
          calls++;
          return disposing.future;
        },
      );

      final routeClose = registration.close();
      expect(identical(routeClose, registration.close()), isTrue);
      final exit = shutdown.shutdown();
      expect(identical(exit, shutdown.shutdown()), isTrue);
      var exited = false;
      unawaited(exit.then((_) => exited = true));
      await _settle();
      expect(registration.isClosing, isTrue);
      expect(calls, 1);
      expect(exited, isFalse);

      disposing.complete();
      await exit;
      expect(exited, isTrue);
      expect(calls, 1);
    },
  );

  test(
    'all owners start closing and an error still waits for other owners',
    () async {
      final shutdown = PlaybackShutdown();
      final first = Completer<void>();
      final second = Completer<void>();
      final calls = <String>[];
      final error = StateError('native disposal failed');
      shutdown.register(
        name: 'first',
        close: () {
          calls.add('first');
          return first.future;
        },
      );
      shutdown.register(
        name: 'second',
        close: () {
          calls.add('second');
          return second.future;
        },
      );

      var finished = false;
      Object? failure;
      final exit = shutdown.shutdown().then<void>(
        (_) {
          finished = true;
        },
        onError: (Object error, StackTrace stack) {
          failure = error;
          finished = true;
        },
      );
      expect(calls, ['first', 'second']);
      first.completeError(error);
      await _settle();
      expect(finished, isFalse);

      second.complete();
      await exit;
      final report = failure as PlaybackShutdownException;
      expect(report.failures, hasLength(1));
      expect(report.failures.single.owner, 'first');
      expect(report.failures.single.error, same(error));
      expect(shutdown.isShuttingDown, isTrue);
    },
  );

  test(
    'an earlier failed disposal remains visible to application exit',
    () async {
      final shutdown = PlaybackShutdown();
      var calls = 0;
      final failure = StateError('dispose failed before application exit');
      final registration = shutdown.register(
        name: 'removed widget',
        close: () {
          calls++;
          return Future<void>.error(failure);
        },
      );
      await expectLater(registration.close(), throwsA(same(failure)));
      await expectLater(
        shutdown.shutdown(),
        throwsA(
          isA<PlaybackShutdownException>().having(
            (error) => error.failures.single.error,
            'original failure',
            same(failure),
          ),
        ),
      );
      expect(calls, 1);
    },
  );

  test(
    'releasing leases during shutdown cannot admit replacement players',
    () async {
      final gate = PlaybackIsolation();
      final episode = gate.reserveEpisode();
      final disposing = Completer<void>();
      PreviewPlaybackLease? replacement;
      gate.addListener(() {
        if (!gate.episodeReserved) replacement = gate.tryAcquirePreview();
      });
      gate.shutdown.register(
        name: 'episode',
        close: () {
          episode.release();
          return disposing.future;
        },
      );

      final exit = gate.shutdown.shutdown();
      expect(gate.shutdown.isShuttingDown, isTrue);
      expect(replacement, isNull);
      expect(gate.tryAcquirePreview(), isNull);
      expect(gate.reserveEpisode, throwsStateError);
      expect(
        () => gate.shutdown.register(name: 'late', close: () async {}),
        throwsStateError,
      );
      disposing.complete();
      await exit;
      expect(gate.tryAcquirePreview(), isNull);
      gate.dispose();
    },
  );

  test(
    'closing cancels a pending admission without waiting for another owner',
    () async {
      final shutdown = PlaybackShutdown();
      final previewReleased = Completer<void>();
      late final Future<void> startup;
      var allocated = false;
      final registration = shutdown.register(
        name: 'episode awaiting preview',
        close: () => startup,
      );
      startup = () async {
        await Future.any<void>([
          previewReleased.future,
          registration.whenClosing,
        ]);
        if (registration.isClosing || shutdown.isShuttingDown) return;
        allocated = true;
      }();

      await shutdown.shutdown();
      expect(previewReleased.isCompleted, isFalse);
      expect(allocated, isFalse);
      previewReleased.complete();
      await _settle();
      expect(allocated, isFalse);
    },
  );
}
