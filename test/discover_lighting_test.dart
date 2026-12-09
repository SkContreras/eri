import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/pages/search/discover_glass_theme.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

const warm = (accent: Color(0xFFF57837), alternate: Color(0xFF34DDA2));
const cool = (accent: Color(0xFF41A8F1), alternate: Color(0xFFE9A3F4));

Future<ui.Image> fixture() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0,0,24,48), Paint()..color = const Color(0xFFEF6329));
  canvas.drawRect(const Rect.fromLTWH(24,0,8,48), Paint()..color = const Color(0xFF24BAEC));
  final picture = recorder.endRecording();
  try { return await picture.toImage(32,48); }
  finally { picture.dispose(); }
}

Future<void> tick() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('quantized colors preserve dominant hue and choose a contrasting hue', () {
    final pixels = Uint8List.fromList([
      for (var i = 0; i < 30; i++) ...[239,99,41,255],
      for (var i = 0; i < 10; i++) ...[36,186,236,255],
      for (var i = 0; i < 50; i++) ...[255,255,255,255],
      for (var i = 0; i < 50; i++) ...[0,255,0,0],
    ]);
    final result = DiscoverArtworkColors.fromPixels(pixels)!;
    final main = HSLColor.fromColor(result.accent);
    final alt = HSLColor.fromColor(result.alternate);
    expect(main.hue, inInclusiveRange(10,25));
    expect(alt.hue, inInclusiveRange(180,205));
    // Conversion through 8-bit RGB may shift HSL lightness by a channel step.
    const tolerance = 1 / 255;
    expect(main.lightness, inInclusiveRange(.55-tolerance,.69+tolerance));
    expect(alt.lightness, inInclusiveRange(.55-tolerance,.69+tolerance));
    expect(DiscoverArtworkColors.fromPixels(Uint8List.fromList([
      255,255,255,255, 0,0,0,255, 110,110,110,255, 255,0,0,0,
    ])), isNull);
  });

  test('palette key uses only valid public URL and sanitized headers', () {
    const url = 'https://example.invalid/art.png';
    expect(DiscoverArtworkColors.key(url, {'Cookie':'secret'}), DiscoverArtworkColors.key(url,null));
    expect(DiscoverArtworkColors.key(url, {'Referer':'https://example.invalid/path?private=1'}),
      DiscoverArtworkColors.key(url, {'Referer':'https://example.invalid/'}));
    expect(DiscoverArtworkColors.key(url, {'Accept':'image/png'}),
      isNot(DiscoverArtworkColors.key(url, {'Accept':'image/webp'})));
    expect(DiscoverArtworkColors.key('file:///secret',null), isNull);
  });

  test('real decoded image is reduced to a small two-hue palette', () async {
    final image = await fixture();
    try {
      final light = await DiscoverArtworkColors.extract(image);
      expect(light, isNotNull);
      expect(HSLColor.fromColor(light!.accent).hue, inInclusiveRange(10,25));
      expect(HSLColor.fromColor(light.alternate).hue, inInclusiveRange(180,205));
      expect(DiscoverArtworkColors.sampleWidth,32);
      expect(DiscoverArtworkColors.sampleHeight,48);
    } finally { image.dispose(); }
  });

  test('cache coalesces requests, serializes work, bounds queue and evicts LRU', () async {
    final image = await fixture();
    final calls = <Completer<DiscoverLight?>>[];
    final cache = DiscoverPaletteCache(capacity: 2, maxPending: 2, extractor: (_) {
      final next = Completer<DiscoverLight?>();
      calls.add(next);
      return next.future;
    });
    try {
      final a = cache.request('a',image);
      expect(identical(a,cache.request('a',image)),isTrue);
      final b = cache.request('b',image);
      expect(await cache.request('overflow',image),isNull);
      expect(cache.pendingCount,2);
      await tick();
      expect(calls,hasLength(1));
      calls.first.complete(warm);
      expect(await a,warm);
      await tick();
      expect(calls,hasLength(2));
      calls.last.complete(cool);
      expect(await b,cool);
      expect(cache.lookup('a'),warm); // refresh LRU position
      final c = cache.request('c',image);
      await tick();
      calls.last.complete(warm);
      expect(await c,warm);
      expect(cache.cachedCount,2);
      expect(cache.lookup('b'),isNull);
      expect(await cache.request('a',image),warm);
      expect(calls,hasLength(3));
    } finally { cache.dispose(); image.dispose(); }
  });

  test('cancelled samples cannot publish and queued jobs release their slot', () async {
    final image = await fixture();
    final calls = <Completer<DiscoverLight?>>[];
    final cache = DiscoverPaletteCache(maxPending: 2, extractor: (_) {
      final next = Completer<DiscoverLight?>();
      calls.add(next);
      return next.future;
    });
    try {
      final old = cache.request('old',image);
      final queued = cache.request('queued',image);
      await tick();
      expect(calls,hasLength(1));
      cache.cancelPending();
      expect(await old,isNull);
      expect(await queued,isNull);
      expect(cache.pendingCount,1);
      final newer = cache.request('new',image);
      expect(cache.pendingCount,2);
      calls.first.complete(warm);
      await tick();
      expect(cache.lookup('old'),isNull);
      expect(calls,hasLength(2));
      calls.last.complete(cool);
      expect(await newer,cool);
      expect(cache.cachedCount,1);
      final late = cache.request('late',image);
      await tick();
      cache.dispose();
      expect(await late,isNull);
      calls.last.complete(warm);
      await tick();
      expect(cache.cachedCount,0);
      expect(cache.pendingCount,0);
    } finally { cache.dispose(); image.dispose(); }
  });

  test('ambient follows hovered artwork before keyboard focus and resets to session seed', () async {
    final controller = DiscoverAmbientController();
    final a = Object(), b = Object();
    controller.seed(cool);
    await tick();
    expect(controller.value,cool);
    controller.highlight(a,warm,hover:false,focus:true);
    await tick();
    expect(controller.value,warm);
    controller.highlight(b,cool,hover:true,focus:false);
    await tick();
    expect(controller.value,cool);
    controller.remove(b);
    await tick();
    expect(controller.value,warm);
    controller.remove(a);
    await tick();
    expect(controller.value,cool);
    controller.reset();
    await tick();
    expect(controller.value,DiscoverArtworkColors.fallback);
    controller.dispose();
  });

  testWidgets('ambient changes repaint the surface, not the scrolling child', (tester) async {
    final controller = DiscoverAmbientController();
    addTearDown(controller.dispose);
    var builds = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DiscoverGlassPanel(
      ambient: controller,
      child: Builder(builder: (_) { builds++; return const SizedBox.expand(); }),
    ))));
    final initial = builds;
    controller.seed(warm);
    await tester.pump();
    await tester.pumpAndSettle();
    final painter = tester.widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((widget) => widget.painter).whereType<DiscoverAmbientPainter>().single;
    expect(painter.light,warm);
    expect(builds,initial);
    expect(find.byType(BackdropFilter),findsNothing);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('decoded thumbnail updates its rim and ambient without a second image provider', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const url = 'https://example.invalid/colors.png';
    final provider = DiscoverThumbnail.provider(url,null,const Size(156,242),1);
    final imageKey = await provider.obtainKey(ImageConfiguration.empty);
    final imageCache = PaintingBinding.instance.imageCache;
    await tester.runAsync(() async {
      final image = await fixture();
      imageCache.putIfAbsent(imageKey, () =>
        OneFrameImageStreamCompleter(Future.value(ImageInfo(image:image))));
      await tick();
    });
    var calls = 0;
    final cache = DiscoverPaletteCache(extractor: (_) async { calls++; return warm; });
    final ambient = DiscoverAmbientController();
    addTearDown(() { cache.dispose(); ambient.dispose(); imageCache.evict(imageKey); });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:Center(
      child:SizedBox(width:160,height:246,child:DiscoverPoster(
        title:'Fixture',subtitle:'Source',cover:url,headers:null,onTap:(){},
        paletteCache:cache,ambient:ambient,
      )),
    ))));
    await tester.pumpAndSettle();
    DiscoverGlassRim rim() => tester.widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((widget) => widget.foregroundPainter).whereType<DiscoverGlassRim>().single;
    expect(calls,1);
    expect(rim().accent,warm.accent);
    expect(rim().alternate,warm.alternate);
    expect(ambient.value,warm);
    final mouse = await tester.createGesture(kind:PointerDeviceKind.mouse);
    await mouse.addPointer(location:const Offset(0,0));
    await mouse.moveTo(tester.getCenter(find.byType(DiscoverPoster)));
    await tester.pumpAndSettle();
    expect(rim().active,isTrue);
    expect(calls,1);
    expect(tester.getSize(find.byType(DiscoverPoster)),const Size(160,246));
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(),isNull);
  });
}
