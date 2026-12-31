import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:jiruhub/controllers/application_controller.dart';
import 'package:jiruhub/views/widgets/shell/mobile_palette_theme.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/shell/mobile_frame.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/media_surface_theme.dart';
import 'package:jiruhub/views/widgets/shell/neon_background.dart';
import 'package:jiruhub/views/pages/settings/appearance_settings.dart';

void main() {
  final style = Appearance.shared;
  setUp(() => Get.put(PaletteController()));
  tearDown(() {
    style.values.value = {...Appearance.defaults};
    Get.reset();
  });

  testWidgets('mobile background follows artwork until a preset is selected', (
    tester,
  ) async {
    final pc = Get.find<PaletteController>();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = ApplicationController();
    controller.themeText.value = 'system';
    final boundary = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: RepaintBoundary(
          key: boundary,
          child: MobilePaletteTheme(
            controller: controller,
            child: EriMobileFrame(
              selected: 0,
              onSelect: (_) {},
              onSearch: (_) {},
              onGuide: () {},
              onAdd: () {},
              rail: (_) => const SizedBox(),
              child: const SizedBox(),
            ),
          ),
        ),
      ),
    );
    Future<List<Color>> pixels() async {
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      return (await tester.runAsync(() async {
        final image = await box.toImage();
        final bytes = (await image.toByteData())!;
        final result = [
          for (final y in [4, 270, 640, 840])
            Color.fromARGB(
              255,
              bytes.getUint8((image.width * y + 180) * 4),
              bytes.getUint8((image.width * y + 180) * 4 + 1),
              bytes.getUint8((image.width * y + 180) * 4 + 2),
            ),
        ];
        image.dispose();
        return result;
      }))!;
    }

    Future<void> feature(String name, Color color) async {
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(color, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(8, 8);
        picture.dispose();
        pc.selectFeatured(name, name);
        await pc.sampleFeatured(name, name, image);
        image.dispose();
      });
      await tester.pumpAndSettle();
    }

    Color accent() => tester
        .widget<GlassBackground>(find.byType(GlassBackground))
        .palette
        .accent;
    await feature('first', const Color(0xffff3000));
    final warm = accent();
    final first = await pixels();
    expect(first.every((c) => c.computeLuminance() < .28), isTrue);
    await feature('second', const Color(0xff0066ff));
    expect(accent(), isNot(warm));
    final second = await pixels();
    for (var i = 0; i < first.length; ++i) {
      expect(second[i], isNot(first[i]), reason: 'sample $i');
    }
    // Two banners may share the same golden primary but have different scenery.
    const gold = Color(0xffdfb55a);
    pc.palette.value = SameeriPalette.fromArtwork(
      gold,
      const Color(0xff78dcff),
    );
    await tester.pumpAndSettle();
    final blueScene = await pixels();
    pc.palette.value = SameeriPalette.fromArtwork(
      gold,
      const Color(0xffff83be),
    );
    await tester.pumpAndSettle();
    final pinkScene = await pixels();
    expect(pinkScene[2], isNot(blueScene[2]));
    style.values.value = {...Appearance.defaults, 'palette': 'amber'};
    await tester.pumpAndSettle();
    final amber = await pixels();
    await feature('third', const Color(0xff00ff50));
    expect(await pixels(), amber);
    expect(accent(), style.palette!.accent);
    style.values.value = {...Appearance.defaults};
    await tester.pumpAndSettle();
    expect(accent(), pc.palette.value.accent);
    expect(await pixels(), isNot(amber));
    controller.desktopPalette.value = false;
    await tester.pumpAndSettle();
    expect((await pixels())[1].computeLuminance(), greaterThan(.5));
  });

  testWidgets('the episode retains its own artwork when the detail closes', (
    tester,
  ) async {
    final pc = Get.find<PaletteController>();
    final owner = Object();
    final first = SameeriPalette.forTitle('A');
    final second = SameeriPalette.forTitle('B');
    pc.showArtwork(owner, first, identity: 'anilist:1');
    pc.showArtwork(owner, null);
    pc.showArtwork(owner, second, identity: 'anilist:2');
    pc.showArtwork(owner, null);
    expect(pc.episodeColors('B', '2'), same(second));
    expect(pc.episodeColors('A', '1'), same(first));
    const probe = Key('episode');
    await tester.pumpWidget(
      MaterialApp(
        home: Obx(
          () => MediaSurfaceTheme(
            palette: pc.episodeColors('A', '1'),
            child: const SizedBox(key: probe),
          ),
        ),
      ),
    );
    ThemeData theme() => Theme.of(tester.element(find.byKey(probe)));
    expect(theme().colorScheme.primary, first.accent);
    style.values.value = {...Appearance.defaults, 'accent': '#81EAD7'};
    await tester.pump();
    expect(theme().colorScheme.primary, const Color(0xff81ead7));
    expect(pc.chrome.accent, theme().colorScheme.primary);
    style.values.value = {...Appearance.defaults};
    await tester.pump();
    expect(theme().scaffoldBackgroundColor, first.background);
  });

  testWidgets('phone preview and color controls fit at 320 logical pixels', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: AppearanceSettings(es: true)),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('pattern-waves')), findsOneWidget);
    expect(find.byKey(const ValueKey('palette-auto')), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);
    expect(
      tester
          .widget<GlassBackground>(
            find.byKey(const ValueKey('catalog-preview')),
          )
          .light,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
