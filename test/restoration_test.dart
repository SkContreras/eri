import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_anime4k_policy.dart';
import 'package:jiruhub/services/media/episode_video_viewport.dart';
import 'package:jiruhub/services/media/frame_assessment.dart';
import 'package:jiruhub/services/media/restoration_settings.dart';
import 'package:jiruhub/views/pages/settings/restoration_dialog.dart';
import 'package:jiruhub/views/widgets/watch/restoration_comparison.dart';
import 'package:media_kit/media_kit.dart';

FramePixels _frame(int Function(int x, int y) pattern, {int tint = 0}) {
  const width = 320, height = 240;
  final bgr = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    final y = pattern(i % width, i ~/ width);
    bgr[i * 4] = y;
    bgr[i * 4 + 1] = y;
    bgr[i * 4 + 2] = y + tint;
  }
  return (bgr: bgr, width: width, height: height);
}

void main() {
  test(
    'aligned block steps and spatial noise are distinct from clean gradients',
    () {
      int field(int x, int y) => 18 + y * 4 ~/ 5;
      final random = Random(34);
      final clean = assessFrame(_frame(field))!;
      final blocks = assessFrame(
        _frame((x, y) => field(x, y) + ((x ~/ 8) % 2) * 8),
      )!;
      final noise = assessFrame(
        _frame((x, y) => field(x, y) + random.nextInt(15)),
      )!;
      expect(clean.blocked || clean.noisy, isFalse);
      expect(blocks.blocked, isTrue);
      expect(noise.noisy, isTrue);
      expect(noise.blocked, isFalse);
      expect(assessFrame(_frame((x, y) => 0)), isNull);
      expect(assessFrame((width: 128, height: 128, bgr: Uint8List(5))), isNull);
    },
  );

  test('row padding does not change the measured artifacts or color', () {
    final pixels = _frame((x, y) => 18 + y * 4 ~/ 5 + ((x ~/ 8) % 2) * 8);
    final bytes = pixels.width * 4;
    final stride = bytes + 24;
    final padded = Uint8List(stride * pixels.height);
    padded.fillRange(0, padded.length, 255);
    for (var row = 0; row < pixels.height; row++) {
      padded.setRange(
        row * stride,
        row * stride + bytes,
        pixels.bgr,
        row * bytes,
      );
    }
    final result = assessFrame((
      width: pixels.width,
      height: pixels.height,
      bgr: padded,
    ));
    expect(result?.blocked, isTrue);
    expect(result, assessFrame(pixels));
  });

  test(
    'washed neutral ramps get small bounded adjustments, saturated scenes keep their tint',
    () {
      int field(int x, int y) => (x - 32) * 21 ~/ 25 + 14;
      final neutral = assessFrame(_frame(field, tint: 8))!;
      expect(neutral.black, inInclusiveRange(1, 3));
      expect(neutral.temperature, -2);
      expect(neutral.contrast, 2);
      expect(
        assessFrame(_frame((x, y) => x * 3 ~/ 5 + 8, tint: 44))!.temperature,
        0,
      );
    },
  );

  test('only trusted bounded numbers and known choices survive storage', () {
    final saved = RestorationSettings.fromSetting({
      'maxScale': 40,
      'matrix': 'user code',
      'cas': '1.0\n#define X',
      'gamma': -1000,
      'chroma': 1000,
      'unknown': 'unused',
      'model': '../untrusted',
      'remasterMode': 'unbounded',
      'temporal': 'true',
    });
    expect(saved[RestorationControl.cas], 25);
    expect(saved[RestorationControl.gamma], -20);
    expect(saved[RestorationControl.chroma], 100);
    expect(saved.maxScale, 4);
    expect(saved.matrix, ColorCorrection.original);
    expect(saved.model, RemasterModel.auto);
    expect(saved.remasterMode, RemasterMode.balanced);
    expect(saved.temporal, isFalse);
    expect(saved.toMap(), isNot(contains('unknown')));
    expect(
      RestorationSettings.fromSetting(saved.toMap()).toMap(),
      saved.toMap(),
    );
  });

  test('live AI selects native networks independently of custom limits', () {
    Anime4KPlan plan(
      RemasterMode mode, {
      String model = 'auto',
      bool noise = false,
      bool enabled = true,
      VideoSize input = (width: 640, height: 360),
    }) {
      final saved = RestorationSettings.fromSetting({
        'model': model,
        'remasterMode': mode.name,
        'maxScale': 1,
        'temporal': true,
      });
      final settings = RestorationSettings.fromSetting(saved.toMap());
      expect(settings.remasterMode, mode);
      return planAnime4K(
        input: input,
        output: (width: 3840, height: 2160),
        params: VideoParams(dw: input.width, dh: input.height),
        level: EpisodeAnime4K.remaster,
        effectiveFps: 24,
        compressed: noise,
        settings: settings,
        allowTemporal: true,
        allowModel: enabled,
      );
    }

    for (final mode in RemasterMode.values) {
      final sd = plan(mode);
      expect(sd.restoration?.mode, mode);
      expect(sd.restoration?.temporal, isFalse);
      final quality = mode == RemasterMode.quality;
      expect(sd.neuralScale, quality ? 4 : 2);
      expect(
        sd.restoration?.model,
        quality ? RemasterModel.animeVideoV3 : RemasterModel.animeVideoV2,
      );
      expect(
        plan(mode, noise: true).restoration?.model,
        quality ? RemasterModel.cugan : RemasterModel.animeVideoV2,
      );
      expect(
        plan(mode, model: 'cugan').restoration?.model,
        RemasterModel.cugan,
      );
      final hd = plan(mode, input: (width: 1280, height: 720));
      expect(hd.neuralScale, 2);
      expect(hd.restoration?.model, RemasterModel.animeVideoV2);
      final fallback = plan(mode, enabled: false);
      expect(fallback.restoration?.mode, isNull);
      expect(fallback.restoration?.model, isNull);
      expect(fallback.twice, isTrue);
    }
  });

  test(
    'classic selects fused denoising on noisy content but preserves clean lines',
    () {
      const input = (width: 640, height: 360);
      const params = VideoParams(dw: 640, dh: 360, pixelformat: 'yuv420p');
      Anime4KPlan plan(bool noisy) => planAnime4K(
        input: input,
        output: (width: 1920, height: 1080),
        params: params,
        level: EpisodeAnime4K.classic,
        effectiveFps: 24,
        compressed: false,
        allowTemporal: true,
        assessment: (
          blocked: false,
          noisy: noisy,
          black: 1,
          gamma: 2,
          temperature: 0,
          vibrance: 0,
          contrast: 0,
        ),
      );
      final noisy = plan(true);
      expect(noisy.restoration?.temporal, isTrue);
      expect(noisy.neuralScale, 4);
      expect(noisy.content, Anime4KContent.denoise);
      expect(anime4KShaders(noisy), [
        'Eri_Color.glsl',
        'Eri_Clean.glsl',
        'Eri_AA.glsl',
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Upscale_Denoise_CNN_x2_M.glsl',
        'Anime4K_Upscale_CNN_x2_S.glsl',
        'CAS.glsl',
      ]);
      expect(plan(false).content, Anime4KContent.soft);
      expect(plan(false).restoration?.temporal, isFalse);
      expect(noisy, plan(true));
      expect(noisy.matchesPasses('EriClean EriColor EriAA EriCAS'), isFalse);
      expect(
        noisy.matchesPasses(
          'EriClean EriColor EriAA EriCAS Anime4K-v3.2-Upscale-CNN-x2-(S)-Depth-to-Space',
        ),
        isFalse,
      );
      expect(
        noisy.matchesPasses(
          'EriClean EriColor EriAA EriCAS '
          'Anime4K-v3.2-Upscale-Denoise-CNN-x2-(M)-Depth-to-Space '
          'Anime4K-v3.2-Upscale-CNN-x2-(S)-Depth-to-Space',
        ),
        isTrue,
      );
    },
  );

  test(
    'fourfold enlargement obeys source area, cadence and geometry limits',
    () {
      const profile = EpisodeAnime4K.ultraSd;
      const sd = (width: 854, height: 480);
      const settings = RestorationSettings();
      expect(profile.scaleLimit(sd, settings), 4);
      expect(profile.scaleLimit((width: 962, height: 400), settings), 2);
      expect(profile.scaleLimit((width: 720, height: 576), settings), 2);
      expect(
        profile.forSource(sd, const VideoParams(w: 720, h: 480)),
        EpisodeAnime4K.high,
      );
      expect(
        profile.forSource(sd, const VideoParams(rotate: 90)),
        EpisodeAnime4K.high,
      );
      expect(profile.limitFor(30, 1.1), EpisodeAnime4K.high);
      expect(profile.limitFor(60, 1), EpisodeAnime4K.balanced);
      expect(profile.limitFor(null, 1), EpisodeAnime4K.high);
      expect(EpisodeAnime4K.ultra.scaleLimit(sd, settings), 2);
      expect(EpisodeAnime4K.fromSetting('ultraSd'), profile);
    },
  );

  testWidgets(
    'restore settings can be edited, reset and saved on a small display',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 660);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      RestorationSettings? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<RestorationSettings>(
                    context: context,
                    builder: (_) => const RestorationDialog(
                      spanish: true,
                      initial: RestorationSettings(),
                    ),
                  );
                },
                child: const Text('Editar'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Editar'));
      await tester.pumpAndSettle();
      final gamma = find.byKey(const ValueKey('restoration-gamma'));
      await tester.ensureVisible(gamma);
      await tester.pumpAndSettle();
      await tester.drag(gamma, const Offset(50, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(gamma).value, greaterThan(0));
      await tester.tap(find.text('Restablecer'));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(gamma).value, 0);
      final temporal = find.byKey(const ValueKey('restoration-temporal'));
      await tester.ensureVisible(temporal);
      await tester.pumpAndSettle();
      await tester.tap(temporal);
      await tester.pumpAndSettle();
      final render = find.byKey(const ValueKey('restoration-render4K'));
      await tester.ensureVisible(render);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(render).value, isFalse);
      await tester.tap(render);
      await tester.pumpAndSettle();
      final mode = find.byKey(const ValueKey('restoration-remasterMode'));
      await tester.ensureVisible(mode);
      await tester.pumpAndSettle();
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rendimiento').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      expect(result?.temporal, isTrue);
      expect(result?.render4K, isTrue);
      expect(result?.remasterMode, RemasterMode.performance);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('comparison is available only for an attached session', (
    tester,
  ) async {
    final viewport = EpisodeViewport();
    int taps = 0;
    viewport.onCompare = () => taps++;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RestorationComparison(viewport: viewport)),
      ),
    );
    expect(find.byType(IconButton), findsNothing);
    viewport.setEffect('Anime4K 4×');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Anime4K 4× · View original'), findsOneWidget);
    viewport.reportPerformance(16.24, 2);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip(
        'Anime4K 4× · View original\nRendering · 16.2 ms\nDropped frames · 2',
      ),
    );
    await tester.pumpAndSettle();
    expect(viewport.showingOriginal, isTrue);
    await tester.tap(find.byTooltip('Original · Restore Anime4K 4×'));
    await tester.pumpAndSettle();
    expect(taps, 2);
    expect(viewport.showingOriginal, isFalse);
  });
}
