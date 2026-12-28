import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/community/profile_banner_studio.dart';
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

  Future<void> waitForImage(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 100 && !ready(); ++i) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 45));
    }
    expect(ready(), isTrue);
    await tester.pumpAndSettle();
  }

  for (final size in const [Size(1344, 756), Size(390, 844)]) {
    final width = size.width.round();
    testWidgets('profile cover and favorite details $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final community = (await tester.runAsync(PreviewCommunity.fromAssets))!;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: ProfilePreview(community: community, fontFamily: 'Preview'),
        ),
      );
      await tester.pumpAndSettle();
      final favorite = find.byKey(const ValueKey('profile-favorite-1'));
      await Scrollable.ensureVisible(tester.element(favorite), alignment: .55);
      await tester.pumpAndSettle();
      if (width == 390) await capture(tester, 'favoritos-$width');
      await tester.tap(favorite);
      await capture(tester, 'ficha-$width');
      expect(find.textContaining('Ficha de muestra'), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('profile-change-cover')));
      await tester.pump();
      await waitForImage(
        tester,
        () =>
            find.byKey(const ValueKey('banner-panel-0')).evaluate().isNotEmpty,
      );
      await capture(tester, 'portadas-$width');
      await tester.tap(find.byKey(const Key('banner-add')));
      await tester.pumpAndSettle();
      final second = find.byKey(const ValueKey('banner-night-courier'));
      await tester.ensureVisible(second);
      await tester.pumpAndSettle();
      await tester.tap(second);
      await waitForImage(
        tester,
        () =>
            find.byKey(const ValueKey('banner-panel-1')).evaluate().isNotEmpty,
      );
      await tester.tap(find.byTooltip('Mostrar mis logros'));
      await tester.pumpAndSettle();
      await capture(tester, 'collage-$width');
      await tester.tap(find.byKey(const Key('banner-apply')));
      await waitForImage(
        tester,
        () => find.byType(ProfileBannerStudio).evaluate().isEmpty,
      );
      await capture(tester, 'borrador-$width');
      expect(community.card['cover'], 'c1');
      await tester.tap(find.text('Guardar perfil'));
      await capture(tester, 'portada-guardada-$width');
      expect(community.card['cover'], isA<Uint8List>());
    }, skip: destination == null);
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
      if (width == 1344 || width == 390) {
        final progress = find.byKey(const Key('profile-progress'));
        await tester.tap(progress);
        await capture(tester, 'experiencia-$width');
        expect(find.text('Mi experiencia'), findsOneWidget);
        final rewards = find.byKey(const Key('xp-rewards'));
        await tester.tap(rewards);
        await capture(tester, 'recompensas-$width');
        expect(find.text('Recompensas'), findsOneWidget);
        await tester.tap(find.byType(CloseButton).last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('profile-activity-settings')));
        await capture(tester, 'privacidad-actividad-$width');
        expect(find.text('Mostrarme en línea'), findsOneWidget);
        await tester.tap(find.byType(CloseButton).last);
        await tester.pumpAndSettle();
      }
      if (width == 1344) {
        await tester.tap(find.text('Un arco completo'));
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
        await capture(tester, 'perfil-local');
      } else {
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
      }
      if (width == 1180 || width == 390) {
        final favoriteEditor = find.byTooltip('Editar favoritos');
        await tester.ensureVisible(favoriteEditor);
        await tester.pumpAndSettle();
        await tester.tap(favoriteEditor);
        await capture(tester, 'editar-favoritos-$width');
        await tester.tap(find.byType(BackButton).first);
        await tester.pumpAndSettle();
      }
      if (width == 1180) {
        await tester.tap(find.text('Luna'));
        await capture(tester, 'visitante');
        await tester.tap(find.text('Luz de verano'));
        await capture(tester, 'cancion');
        expect(find.text('Mika Hoshi · Canción de muestra'), findsOneWidget);
        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Editar perfil'));
        await capture(tester, 'editar');
      }
    }, skip: destination == null);
  }
}
