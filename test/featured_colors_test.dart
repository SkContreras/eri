import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:extended_image/extended_image.dart' show cacheImageFolderName;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/theme/artwork_colors.dart';
import 'package:jiruhub/theme/cached_banner_colors.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const amber = (accent: Color(0xffffbb33), alternate: Color(0xffffcc55));
  const violet = (accent: Color(0xffb398ff), alternate: Color(0xff8181ff));

  test(
    'both samplers see the right-aligned portion and ignore the cropped left',
    () async {
      final tmp = await Directory.systemTemp.createTemp('eri-palette-');
      addTearDown(() => tmp.delete(recursive: true));
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => tmp.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final dir = await Directory('${tmp.path}/$cacheImageFolderName').create();
      final key = PublicCoverRequest.cacheKey(
        'https://fixture.example/banner.png',
        null,
      )!;
      final file = File('${dir.path}/$key');
      final source = img.Image(width: 240, height: 40);
      for (final pixel in source) {
        if (pixel.x < 160) {
          pixel.setRgb(30, 204, 57);
        } else {
          pixel.setRgb(165, 119, 220);
        }
      }
      final bytes = img.encodePng(source);
      await file.writeAsBytes(bytes);
      final codec = await ui.instantiateImageCodec(bytes);
      addTearDown(codec.dispose);
      final frame = (await codec.getNextFrame()).image;
      addTearDown(frame.dispose);
      final gpu = await DiscoverArtworkColors.extract(frame, bannerAspect: 2);
      final cpu = await CachedBannerColors.read(key, 2);
      for (final light in [cpu, gpu]) {
        expect(
          HSLColor.fromColor(light!.accent).hue,
          inInclusiveRange(260, 275),
        );
        expect(
          HSLColor.fromColor(light.alternate).hue,
          inInclusiveRange(260, 275),
        );
      }
      await file.writeAsBytes(img.encodeJpg(source));
      expect(await CachedBannerColors.read(key, 2), isNotNull);
      await file.writeAsBytes(Uint8List(64));
      expect(await CachedBannerColors.read(key, 2), isNull);
      expect(await CachedBannerColors.read('../$key', 2), isNull);
      await file.delete();
      expect(await CachedBannerColors.read(key, 2), isNull);
    },
  );

  test(
    'protected carousel samples only the current file and reuses its colors',
    () async {
      final guard = VanguardGuard(() => VanguardState.active)..start();
      addTearDown(guard.dispose);
      final called = <String>[];
      final first = Completer<DiscoverLight?>();
      final pc = PaletteController(
        guard: guard,
        readBanner: (key, _) async {
          called.add(key);
          return key == 'a' ? await first.future : violet;
        },
      );
      addTearDown(pc.onClose);
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(const Color(0xffff0000), ui.BlendMode.src);
      final picture = recorder.endRecording();
      addTearDown(picture.dispose);
      final image = await picture.toImage(8, 8);
      addTearDown(image.dispose);
      pc.selectFeatured('First', 'a');
      final neutral = pc.chrome;
      final old = pc.sampleFeatured('First', 'a', image);
      await Future<void>.delayed(Duration.zero);
      pc.selectFeatured('Second', 'b');
      final skipped = pc.sampleFeatured('Second', 'b', null);
      pc.selectFeatured('Third', 'c');
      final current = pc.sampleFeatured('Third', 'c', null);
      expect(pc.chrome, same(neutral));
      expect(called, ['a']);
      first.complete(amber);
      await Future.wait([old, skipped, current]);
      expect(called, ['a', 'c']);
      expect(pc.chrome.accent, violet.accent);
      pc.selectFeatured('Missing', null);
      expect(pc.chrome, same(neutral));
      pc.selectFeatured('Third', 'c');
      await pc.sampleFeatured('Third', 'c', null);
      expect(called, ['a', 'c']);
      expect(pc.chrome.accent, violet.accent);
    },
  );

  test(
    'economy uses cached colors and still respects a fixed palette',
    () async {
      final appearance = Appearance.shared;
      final original = appearance.values.value;
      addTearDown(() => appearance.values.value = original);
      final pc = PaletteController(readBanner: (_, _) async => amber);
      addTearDown(pc.onClose);
      appearance.values.value = {...Appearance.defaults, 'palette': 'neutral'};
      pc.selectFeatured('title', 'art');
      await pc.sampleFeatured('title', 'art', null);
      expect(pc.current.accent, appearance.palette!.accent);
      expect(pc.chrome.accent, pc.current.accent);
      appearance.values.value = {...Appearance.defaults};
      expect(pc.current.accent, amber.accent);
      expect(pc.chrome.accent, amber.accent);
    },
  );
}
