import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/playback_lifecycle.dart';
import 'package:jiruhub/services/media/torrent_lease.dart';

void main() {
  test('turning off recommendations removes the taste timer without interrupting quality checks', () {
    fakeAsync((clock) {
      var quality = 0, taste = 0;
      final samples = PlaybackSamplingTimers(
        onQuality: () { quality++; },
        onTaste: () { taste++; },
      );
      samples.setTasteEnabled(false);
      samples.setPlaying(true);
      expect(clock.pendingTimers, hasLength(1));
      clock.elapse(const Duration(minutes: 1));
      expect(quality, 60);
      expect(taste, 0);
      samples.setTasteEnabled(true);
      samples.setTasteEnabled(true);
      expect(clock.pendingTimers, hasLength(2));
      clock.elapse(const Duration(seconds: 4));
      expect(taste, 2);
      samples.setTasteEnabled(false);
      expect(clock.pendingTimers, hasLength(1));
      clock.elapse(const Duration(seconds: 4));
      expect(taste, 2);
      expect(quality, 68);
      samples.setPlaying(false);
      samples.setTasteEnabled(true);
      expect(clock.pendingTimers, isEmpty);
      samples.dispose();
      samples.setTasteEnabled(false);
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test('metric sampling has no timers while paused and resumes once', () {
    fakeAsync((clock) {
      var quality = 0;
      var taste = 0;
      final samples = PlaybackSamplingTimers(
        onQuality: () { quality++; },
        onTaste: () { taste++; },
      );

      expect(samples.setPlaying(false), isFalse);
      expect(clock.pendingTimers, isEmpty);
      clock.elapse(const Duration(minutes: 1));
      expect(quality, 0);
      expect(taste, 0);

      expect(samples.setPlaying(true), isTrue);
      expect(samples.setPlaying(true), isFalse);
      expect(clock.pendingTimers, hasLength(2));
      clock.elapse(const Duration(seconds: 4));
      expect(quality, 4);
      expect(taste, 2);

      expect(samples.setPlaying(false), isTrue);
      expect(samples.setPlaying(false), isFalse);
      expect(clock.pendingTimers, isEmpty);
      clock.elapse(const Duration(minutes: 1));
      expect(quality, 4);
      expect(taste, 2);

      expect(samples.setPlaying(true), isTrue);
      clock.elapse(const Duration(seconds: 2));
      expect(quality, 6);
      expect(taste, 3);
      samples.dispose();
      expect(samples.setPlaying(true), isFalse);
      expect(clock.pendingTimers, isEmpty);
      clock.elapse(const Duration(minutes: 1));
      expect(quality, 6);
      expect(taste, 3);
    });
  });

  test(
    'pointer activity preserves three-second hiding without idle rebuilds',
    () {
      fakeAsync((clock) {
        final controls = PlaybackControlsVisibility();
        final changes = <bool>[];
        controls.addListener(() => changes.add(controls.visible));
        controls.show();
        clock.elapse(const Duration(seconds: 2));
        controls.show();
        controls.show();
        expect(changes, isEmpty);
        clock.elapse(const Duration(seconds: 2));
        expect(controls.visible, isTrue);
        clock.elapse(const Duration(seconds: 1));
        expect(changes, [false]);
        expect(clock.pendingTimers, isEmpty);
        clock.elapse(const Duration(minutes: 1));
        expect(changes, [false]);
        controls.show();
        expect(changes, [false, true]);
        controls.dispose();
        expect(clock.pendingTimers, isEmpty);
        clock.elapse(const Duration(minutes: 1));
        expect(changes, [false, true]);
      });
    },
  );

  test(
    'replacing a slow device never overlaps polls or publishes stale data',
    () {
      fakeAsync((clock) {
        final poller = PlaybackPoller();
        final slow = Completer<void>();
        var oldCalls = 0;
        var newCalls = 0;
        final updates = <String>[];
        poller.start((current) async {
          oldCalls++;
          await slow.future;
          if (current()) updates.add('old');
        });
        clock.elapse(const Duration(seconds: 5));
        expect(oldCalls, 1);
        poller.start((current) async {
          newCalls++;
          if (current()) updates.add('new');
        });
        clock.elapse(const Duration(seconds: 3));
        expect(newCalls, 0);
        slow.complete();
        clock.flushMicrotasks();
        expect(updates, isEmpty);
        clock.elapse(const Duration(seconds: 1));
        expect(newCalls, 1);
        expect(updates, ['new']);
        poller.dispose();
        expect(clock.pendingTimers, isEmpty);
        clock.elapse(const Duration(minutes: 1));
        expect(newCalls, 1);
      });
    },
  );

  test(
    'a slow poll finishing after close cannot update the disposed session',
    () {
      fakeAsync((clock) {
        final result = Completer<void>();
        final poller = PlaybackPoller();
        var updates = 0;
        poller.start((current) async {
          await result.future;
          if (current()) updates++;
        });
        clock.elapse(const Duration(seconds: 1));
        poller.dispose();
        result.complete();
        clock.flushMicrotasks();
        expect(updates, 0);
        expect(clock.pendingTimers, isEmpty);
      });
    },
  );

  test('closing the player drops queued messages and cancels their timer', () {
    fakeAsync((clock) {
      final visible = <String?>[];
      final messages = PlaybackMessages<String>(
        duration: (_) => const Duration(seconds: 3),
        onChanged: visible.add,
      );
      messages.add('first');
      messages.add('second');
      messages.add('third');
      expect(visible, ['first']);
      clock.elapse(const Duration(seconds: 3));
      expect(visible, ['first', 'second']);
      messages.dispose();
      messages.add('after close');
      expect(clock.pendingTimers, isEmpty);
      clock.elapse(const Duration(minutes: 1));
      expect(visible, ['first', 'second']);
    });
  });

  test('a normally completed message clears the overlay exactly once', () {
    fakeAsync((clock) {
      final visible = <String?>[];
      final messages = PlaybackMessages<String>(
        duration: (_) => const Duration(seconds: 3),
        onChanged: visible.add,
      );
      messages.add('message');
      clock.elapse(const Duration(seconds: 6));
      expect(visible, ['message', null]);
      expect(clock.pendingTimers, isEmpty);
      messages.dispose();
    });
  });

  test('closing from a message callback cannot create a new timer', () {
    fakeAsync((clock) {
      late PlaybackMessages<String> messages;
      messages = PlaybackMessages<String>(
        duration: (_) => const Duration(seconds: 3),
        onChanged: (_) => messages.dispose(),
      );
      messages.add('message');
      expect(clock.pendingTimers, isEmpty);
    });
  });

  test(
    'one player cannot remove a torrent another player still owns',
    () async {
      final removed = <String>[];
      final registry = TorrentLeaseRegistry(
        existing: () async => <String>{},
        add: (_) async => 'same-hash',
        remove: (hash) async {
          removed.add(hash);
        },
      );
      final bytes = Uint8List(0);
      final first = await registry.acquire(bytes, isActive: () => true);
      final second = await registry.acquire(bytes, isActive: () => true);
      await first.release();
      expect(removed, isEmpty);
      await second.release();
      await second.release();
      expect(removed, ['same-hash']);
    },
  );

  test(
    'an add finishing after cancellation immediately releases its hash',
    () async {
      final added = Completer<String>();
      final removed = <String>[];
      var active = true;
      final registry = TorrentLeaseRegistry(
        existing: () async => <String>{},
        add: (_) => added.future,
        remove: (hash) async {
          removed.add(hash);
        },
      );
      final acquisition = registry.acquire(
        Uint8List(0),
        isActive: () => active,
      );
      final rejected = expectLater(acquisition, throwsStateError);
      // Let the queued operation reach the server before cancellation.
      await Future<void>.delayed(Duration.zero);
      active = false;
      added.complete('late-hash');
      await rejected;
      expect(removed, ['late-hash']);
    },
  );

  test(
    'release finishes before reacquiring a hash so it cannot delete a new session',
    () async {
      final release = Completer<void>();
      final calls = <String>[];
      final registry = TorrentLeaseRegistry(
        existing: () async => <String>{},
        add: (_) async {
          calls.add('add');
          return 'hash';
        },
        remove: (_) async {
          calls.add('remove');
          await release.future;
        },
      );
      final first = await registry.acquire(Uint8List(0), isActive: () => true);
      final releasing = first.release();
      final next = registry.acquire(Uint8List(0), isActive: () => true);
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['add', 'remove']);
      release.complete();
      await releasing;
      final second = await next;
      expect(calls, ['add', 'remove', 'add']);
      await second.release();
    },
  );
  for (final preexisting in [
    <String>{'existing-hash'},
    null,
  ]) {
    test(
      'preexisting or unknown torrent ownership is preserved: $preexisting',
      () async {
        final removed = <String>[];
        final registry = TorrentLeaseRegistry(
          existing: () async => preexisting,
          add: (_) async => 'existing-hash',
          remove: (hash) async {
            removed.add(hash);
          },
        );
        final lease = await registry.acquire(
          Uint8List(0),
          isActive: () => true,
        );
        await lease.release();
        expect(removed, isEmpty);
      },
    );
  }

  test('cancellation during inventory does not register a torrent', () async {
    final inventory = Completer<Set<String>?>();
    var active = true;
    var registrations = 0;
    final registry = TorrentLeaseRegistry(
      existing: () => inventory.future,
      add: (_) async {
        registrations++;
        return 'hash';
      },
      remove: (_) async {},
    );
    final acquisition = registry.acquire(Uint8List(0), isActive: () => active);
    final rejected = expectLater(acquisition, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    active = false;
    inventory.complete(<String>{});
    await rejected;
    expect(registrations, 0);
  });
}
