import 'dart:async';
import 'dart:ui' as ui;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/artwork_preload.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/theme/artwork_colors.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const delay = Duration(milliseconds: 650);
  const light = (accent: ui.Color(0xffff4400), alternate: ui.Color(0xff0000ff));

  test('rapid navigation debounces and never starts two decodes', () {
    fakeAsync((clock) {
      final guard = VanguardGuard(() => VanguardState.inactive)..start();
      final first = Completer<void>();
      final starts = <int>[];
      var selected = 0;
      final job = ArtworkPreload(
        guard: guard,
        eligible: () => true,
        delay: delay,
        load: () {
          starts.add(selected);
          return starts.length == 1 ? first.future : Future.value();
        },
      );
      job.request();
      clock.elapse(const Duration(milliseconds: 600));
      selected = 1;
      job.request();
      expect(starts, isEmpty);
      clock.elapse(delay);
      selected = 2;
      job.request();
      clock.elapse(delay);
      selected = 3;
      job.request();
      clock.elapse(delay);
      expect(starts, [1]);
      first.complete();
      clock.flushMicrotasks();
      clock.elapse(delay);
      expect(starts, [1, 3]);
      job.dispose();
      guard.dispose();
    });
  });

  test('hidden, protected and disposed carousels skip speculative work', () {
    fakeAsync((clock) {
      var state = VanguardState.inactive;
      final guard = VanguardGuard(() => state)..start();
      var visible = true;
      var loads = 0;
      final job = ArtworkPreload(
        guard: guard,
        eligible: () => visible,
        delay: delay,
        load: () async {
          loads++;
        },
      )..request();
      visible = false;
      clock.elapse(delay);
      visible = true;
      job.request();
      for (final next in [VanguardState.active, VanguardState.unknown]) {
        state = next;
        guard.refresh();
        job.request();
        clock.elapse(delay);
      }
      expect(loads, 0);
      state = VanguardState.inactive;
      guard.refresh();
      clock.elapse(delay);
      expect(loads, 1);
      job.request();
      job.dispose();
      clock.elapse(delay);
      expect(loads, 1);
      guard.dispose();
    });
  });

  Future<ui.Image> frame() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(light.accent, ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(12, 8);
    picture.dispose();
    addTearDown(image.dispose);
    return image;
  }

  test(
    'protection reuses cached palettes and declines new image handles',
    () async {
      var state = VanguardState.inactive;
      final guard = VanguardGuard(() => state)..start();
      addTearDown(guard.dispose);
      var samples = 0;
      final cache = DiscoverPaletteCache(
        guard: guard,
        extractor: (_) async {
          samples++;
          return light;
        },
      );
      addTearDown(cache.dispose);
      final image = await frame();
      expect(await cache.request('saved', image), light);
      for (final next in [VanguardState.active, VanguardState.unknown]) {
        state = next;
        guard.refresh();
        expect(await cache.request('saved', image), light);
        expect(await cache.request('new', image), isNull);
        expect(cache.pendingCount, 0);
        expect(cache.cachedCount, 1);
      }
      expect(samples, 1);
    },
  );

  test(
    'activation cancels queued readbacks and discards an obsolete result',
    () async {
      final image = await frame();
      var state = VanguardState.inactive;
      final guard = VanguardGuard(() => state)..start();
      addTearDown(guard.dispose);
      final pending = Completer<DiscoverLight?>();
      final frames = <ui.Image>[];
      final cache = DiscoverPaletteCache(
        guard: guard,
        extractor: (sample) {
          frames.add(sample);
          return frames.length == 1 ? pending.future : Future.value(light);
        },
      );
      addTearDown(cache.dispose);
      final first = cache.request('active', image);
      final second = cache.request('queued', image);
      await Future<void>.delayed(Duration.zero);
      expect(frames, hasLength(1));
      state = VanguardState.unknown;
      guard.refresh();
      expect(await first, isNull);
      expect(await second, isNull);
      state = VanguardState.inactive;
      guard.refresh();
      final fresh = cache.request('fresh', image);
      expect(frames, hasLength(1));
      pending.complete(light);
      expect(await fresh, light);
      expect(cache.pendingCount, 0);
      expect(cache.lookup('active'), isNull);
      expect(cache.lookup('queued'), isNull);
      expect(frames, hasLength(2));
      expect(frames.every((sample) => sample.debugDisposed), isTrue);
      expect(image.debugDisposed, isFalse);
    },
  );
}
