import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/theme/video_palette.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('home ignores late artwork and restores the active title on pop', () async {
    final controller = PaletteController();
    addTearDown(controller.onClose);
    controller.selectFeatured('first', 'a');
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xffff3000), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(8, 8);
    picture.dispose();
    addTearDown(image.dispose);
    final old = controller.sampleFeatured('first', 'a', image);
    controller.selectFeatured('second', 'b');
    final loading = controller.chrome;
    await old;
    expect(controller.chrome, same(loading));
    await controller.sampleFeatured('second', 'b', image);
    final home = controller.chrome;
    expect(home, isNot(same(loading)));
    final owner = Object();
    final detail = SameeriPalette.forTitle('other');
    controller.showArtwork(owner, detail);
    controller.showArtwork(Object(), null);
    expect(controller.chrome, same(detail));
    controller.showArtwork(owner, null);
    expect(controller.chrome, same(home));
  });

  test('video changes color by scene, ignoring cuts, noise and repeated frames', () {
    Uint8List pixels(int r, int g, int b) => Uint8List.fromList([
      for (var i = 0; i < 576; i++) ...[r, g, b, 255],
    ]);
    final engine = VideoPalette();
    expect(engine.accept(pixels(244, 60, 30)), isTrue);
    final warm = engine.current!;
    expect(engine.accept(pixels(0, 0, 0)), isFalse);
    expect(engine.accept(pixels(255, 255, 255)), isFalse);
    expect(engine.accept(pixels(244, 61, 31)), isFalse);
    expect(engine.current, same(warm));
    expect(engine.accept(pixels(35, 95, 230)), isTrue);
    expect(engine.current!.accent, isNot(warm.accent));
    expect(engine.current!.accent.computeLuminance(), greaterThanOrEqualTo(.36));
  });
}
