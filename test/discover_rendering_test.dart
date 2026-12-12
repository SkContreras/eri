import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/thumbnail_reuse.dart';
import 'package:jiruhub/views/pages/search/discover_glass_theme.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';

const _size = Size(150, 220);
String _url(int index) => 'https://example.invalid/cover-$index.png';

ui.Image _image(int width, int height) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.indigo, BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(width, height);
  } finally {
    picture.dispose();
  }
}

Future<Object> _seed(
  int index, {
  Size size = _size,
  Future<ImageInfo>? pending,
}) async {
  final provider = DiscoverThumbnail.provider(_url(index), null, size, 1);
  final key = await provider.obtainKey(ImageConfiguration.empty);
  final pixels = DiscoverThumbnail.decodeSize(size, 1);
  imageCache.putIfAbsent(
    key,
    () => OneFrameImageStreamCompleter(
      pending ??
          Future.value(ImageInfo(image: _image(pixels.width, pixels.height))),
    ),
  );
  return key;
}

Widget _app(Widget child) => MaterialApp(
  home: Scaffold(
    body: MediaQuery(
      data: const MediaQueryData(devicePixelRatio: 1),
      child: Center(child: child),
    ),
  ),
);

Widget _grid(ScrollController controller) => SizedBox(
  width: 300,
  height: 440,
  child: GridView.builder(
    controller: controller,
    scrollCacheExtent: const ScrollCacheExtent.pixels(0),
    addAutomaticKeepAlives: false,
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      mainAxisExtent: 220,
    ),
    itemCount: 64,
    itemBuilder: (_, index) => DiscoverThumbnail(url: _url(index)),
  ),
);

void main() {
  testWidgets('64 covers retain only the current grid and release it on exit', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final initial = imageCache.currentSizeBytes;
    var highWater = 0;
    for (var first = 0; first < 64; first += 4) {
      for (var index = first; index < first + 4; index++) {
        await _seed(index);
      }
      if (first == 0) {
        await tester.pumpWidget(_app(_grid(controller)));
      } else {
        controller.jumpTo(first ~/ 4 * 440.0);
      }
      await tester.pumpAndSettle();
      expect(find.byType(DiscoverThumbnail), findsNWidgets(4));
      expect(
        tester
            .widgetList<RawImage>(find.byType(RawImage))
            .where((widget) => widget.image != null),
        hasLength(4),
      );
      final bytes = imageCache.currentSizeBytes - initial;
      if (bytes > highWater) highWater = bytes;
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final afterExit = imageCache.currentSizeBytes - initial;
    debugPrint(
      '64 covers: peak after settling = $highWater bytes, after exit = $afterExit bytes',
    );
    expect(highWater, 4 * 150 * 220 * 4);
    expect(afterExit, 0);
  });

  testWidgets(
    'hover animates the rim without painting the image or labels again',
    (tester) async {
      await _seed(0, size: const Size(156, 242));
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 160,
            height: 246,
            child: MediaPoster(
              title: 'Title',
              subtitle: 'Source',
              cover: _url(0),
              headers: null,
              onTap: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final image = tester.renderObject<RenderImage>(find.byType(RawImage));
      expect(image.image, isNotNull);
      final labels = <RenderObject>{
        tester.renderObject(find.text('Title')),
        tester.renderObject(find.text('Source')),
      };
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(MediaPoster)));
      await tester.pump();
      var images = 0, texts = 0, rims = 0;
      final previous = debugOnProfilePaint;
      debugOnProfilePaint = (node) {
        if (node == image) images++;
        if (labels.contains(node)) texts++;
        if (node is RenderCustomPaint &&
            node.foregroundPainter is DiscoverGlassRim) {
          rims++;
        }
      };
      try {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      } finally {
        debugOnProfilePaint = previous;
        await mouse.removePointer();
      }
      debugPrint('Hover: $rims rims, $images images, $texts labels');
      expect(rims, 8);
      expect(images, 0);
      expect(texts, 0);
    },
  );

  testWidgets(
    'a shared frame survives until the last card leaves, including a size change',
    (tester) async {
      final key = await _seed(0);
      final other = await _seed(1);
      Widget card(double width) => SizedBox(
        width: width,
        height: 220,
        child: DiscoverThumbnail(url: _url(0)),
      );
      await tester.pumpWidget(_app(Row(children: [card(150), card(150)])));
      await tester.pumpAndSettle();
      expect(find.byType(RawImage), findsNWidgets(2));
      final first = tester.widget<RawImage>(find.byType(RawImage).first).image!;
      await tester.pumpWidget(_app(Row(children: [card(150)])));
      await tester.pumpAndSettle();
      expect(imageCache.statusForKey(key).live, isTrue);
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image!.isCloneOf(first),
        isTrue,
      );
      final resized = await _seed(0, size: const Size(151, 220));
      await tester.pumpWidget(_app(Row(children: [card(151)])));
      await tester.pumpAndSettle();
      expect(imageCache.statusForKey(key).untracked, isTrue);
      expect(imageCache.statusForKey(resized).live, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(imageCache.statusForKey(resized).untracked, isTrue);
      expect(imageCache.statusForKey(other).keepAlive, isTrue);
      imageCache.evict(other);
    },
  );

  testWidgets(
    'a late frame cannot repopulate the cache after its card is gone',
    (tester) async {
      final download = Completer<ImageInfo>();
      final key = await _seed(1, pending: download.future);
      var samples = 0;
      await tester.pumpWidget(
        _app(
          SizedBox.fromSize(
            size: _size,
            child: DiscoverThumbnail(url: _url(1), onDecoded: (_) => samples++),
          ),
        ),
      );
      expect(imageCache.statusForKey(key).pending, isTrue);
      await tester.pumpWidget(const SizedBox());
      download.complete(ImageInfo(image: _image(150, 220)));
      await tester.pumpAndSettle();
      expect(imageCache.statusForKey(key).untracked, isTrue);
      expect(samples, 0);
    },
  );

  testWidgets(
    'reduced motion samples the visible frame without loading again',
    (tester) async {
      await _seed(0);
      var samples = 0;
      await tester.pumpWidget(
        _app(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: SizedBox.fromSize(
              size: _size,
              child: DiscoverThumbnail(
                url: _url(0),
                onDecoded: (_) => samples++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(RawImage), findsOneWidget);
      expect(samples, 1);
      expect(imageCache.pendingImageCount, 0);
    },
  );

  testWidgets('rapid return reuses the same frame, then expires without listeners',
      (tester) async {
    final reuse = ThumbnailReuse.of(imageCache)..configure(8 << 20);
    addTearDown(() => reuse.configure(0));
    final key = await _seed(5);
    Widget tab(int index) => _app(RetainedTabs(
      index: index, retain: const {0, 1},
      child: index == 0
          ? Center(child: SizedBox.fromSize(size: _size,
              child: DiscoverThumbnail(url: _url(5))))
          : const Text('Other'),
    ));
    await tester.pumpWidget(tab(0));
    await tester.pumpAndSettle();
    final frame = tester.widget<RawImage>(find.byType(RawImage)).image!.clone();
    addTearDown(frame.dispose);
    await tester.pumpWidget(tab(1));
    expect(imageCache.statusForKey(key).live, isFalse);
    expect(imageCache.statusForKey(key).keepAlive, isTrue);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(tab(0));
    await tester.pumpAndSettle();
    expect(tester.widget<RawImage>(find.byType(RawImage)).image!.isCloneOf(frame), isTrue);
    await tester.pumpWidget(tab(1));
    await tester.pump(const Duration(seconds: 7));
    expect(imageCache.statusForKey(key).keepAlive, isFalse);
  });

  testWidgets('a switch honors the byte budget, pressure and live cards', (tester) async {
    final reuse = ThumbnailReuse.of(imageCache)..configure(150 * 220 * 4);
    addTearDown(() => reuse.configure(0));
    final keys = [await _seed(1), await _seed(2), await _seed(3)];
    await tester.pump();
    reuse.beginSwitch();
    reuse.detached(keys[0], 150 * 220 * 4);
    reuse.detached(keys[1], 150 * 220 * 4);
    expect(imageCache.statusForKey(keys[0]).keepAlive, isFalse);
    expect(imageCache.statusForKey(keys[1]).keepAlive, isTrue);
    reuse.configure(0);
    expect(imageCache.statusForKey(keys[1]).keepAlive, isFalse);
    expect(imageCache.statusForKey(keys[2]).keepAlive, isTrue);
    imageCache.evict(keys[2]);
    await tester.pump();
  });

  testWidgets('retained tabs release frames, then restore the scrolled grid', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final grid = _grid(controller);
    Widget tab(int index) => _app(
      SizedBox(
        width: 300,
        height: 440,
        child: RetainedTabs(
          index: index,
          retain: const {0, 1},
          child: index == 0 ? grid : const Text('Other tab'),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await _seed(i);
    }
    await tester.pumpWidget(tab(0));
    controller.jumpTo(440);
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsNWidgets(4));
    final position = controller.position;
    await tester.pumpWidget(tab(1));
    await tester.pumpAndSettle();
    expect(find.byType(RawImage, skipOffstage: false), findsNothing);
    expect(imageCache.currentSizeBytes, 0);
    for (var i = 4; i < 8; i++) {
      await _seed(i);
    }
    await tester.pumpWidget(tab(0));
    await tester.pumpAndSettle();
    expect(controller.position, same(position));
    expect(controller.offset, 440);
    expect(
      tester
          .widget<DiscoverThumbnail>(find.byType(DiscoverThumbnail).first)
          .url,
      _url(4),
    );
    expect(find.byType(RawImage), findsNWidgets(4));
  });

  testWidgets(
    'the PNG decoder respects physical pixels at three display scales',
    (tester) async {
      final sizes = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('eri-render-');
        final source = _image(600, 880);
        try {
          final png = await source.toByteData(format: ui.ImageByteFormat.png);
          final file = await File(
            '${dir.path}/cover.png',
          ).writeAsBytes(png!.buffer.asUint8List());
          final result = <Size>[];
          for (final scale in [1.0, 1.5, 2.0]) {
            final provider = DiscoverThumbnail.resize(
              FileImage(file),
              _size,
              scale,
            );
            final stream = provider.resolve(ImageConfiguration.empty);
            final decoded = Completer<Size>();
            final listener = ImageStreamListener((info, _) {
              decoded.complete(
                Size(info.image.width.toDouble(), info.image.height.toDouble()),
              );
              info.dispose();
            }, onError: decoded.completeError);
            stream.addListener(listener);
            try {
              result.add(
                await decoded.future.timeout(const Duration(seconds: 5)),
              );
            } finally {
              stream.removeListener(listener);
            }
          }
          return result;
        } finally {
          source.dispose();
          await dir.delete(recursive: true);
        }
      });
      expect(sizes, const [Size(150, 220), Size(225, 330), Size(300, 440)]);
    },
  );
}
