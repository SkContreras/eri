import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../tools/community/preview_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final destination = Platform.environment['ERI_PROFILE_SCREENSHOTS'];
  const key = Key('profile-preview');
  setUpAll(() async {
    if (destination == null) return;
    final loader = FontLoader('Preview');
    for (final weight in [
      'Regular',
      'Medium',
      'SemiBold',
      'Bold',
      'ExtraBold',
    ]) {
      for (final folder in [
        '/usr/share/fonts/noto',
        '/usr/share/fonts/truetype/noto',
      ]) {
        final file = File('$folder/NotoSans-$weight.ttf');
        if (!file.existsSync()) continue;
        loader.addFont(file.readAsBytes().then(ByteData.sublistView));
        break;
      }
    }
    await loader.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await Directory(destination).create(recursive: true);
  });

  Future<void> capture(WidgetTester tester, String name) async {
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await Future.wait([
        for (final widget in tester.widgetList<Image>(find.byType(Image)))
          precacheImage(widget.image, tester.element(find.byKey(key))),
      ]);
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '$destination/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final size in const [Size(1344, 756), Size(390, 844), Size(1180, 940)]) {
    final width = size.width.round();
    testWidgets('profile preview $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final community = (await tester.runAsync(PreviewCommunity.fromAssets))!;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ProfilePreview(community: community, fontFamily: 'Preview'),
        ),
      );
      await capture(tester, 'perfil-$width');
      if (width == 1344) {
        await tester.tap(find.text('Maratonista'));
        await capture(tester, 'detalle');
        await tester.tap(find.text('Cerrar'));
        await tester.pumpAndSettle();
      }
      final customize = find.text('Personalizar');
      await tester.ensureVisible(customize);
      await tester.tap(customize);
      await capture(tester, 'personalizar-$width');
      if (width == 1344) {
        await tester.tap(find.byTooltip('Menta'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Estandartes'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('equip-eclipse')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Guardar cambios'));
        await capture(tester, 'equipado');
        community.card = {...community.card}..remove('showcase');
        await community.refresh();
        await capture(tester, 'sin-logros');
      } else {
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
      }
      if (width == 1180) {
        await tester.tap(find.text('Luna'));
        await capture(tester, 'visitante');
        await tester.tap(find.byTooltip('Volver'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Editar perfil'));
        await capture(tester, 'editar');
      }
    }, skip: destination == null);
  }
}
