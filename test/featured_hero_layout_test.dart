import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/featured_carousel.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart';

class _Settings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => defaultValue;
}

void main() {
  test('hero grows with available width', () {
    expect(featuredHeroHeight(600, 1080, 1), 360);
    expect(featuredHeroHeight(1280, 1080, 1),
      greaterThan(featuredHeroHeight(900, 1080, 1)));
    expect(featuredHeroHeight(1920, 1440, 1), 680);
  });
  test('short windows cap normal height and large text gets room', () {
    expect(featuredHeroHeight(1920, 720, 1), closeTo(590.4, .01));
    expect(featuredHeroHeight(900, 720, 2),
      greaterThan(featuredHeroHeight(900, 720, 1)));
  });

  testWidgets('returning from a detail rechecks desktop focus while Flutter is inactive', (tester) async {
    JiruHubStorage.settings = _Settings();
    Get.put(PaletteController());
    addTearDown(Get.reset);
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    var focused = true;
    var focusChecks = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'isVisible': return true;
        case 'isMinimized': return false;
        case 'isFocused':
          focusChecks++;
          return focused;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: Scaffold(
      body: FeaturedCarousel(items: const [Featured(title: 'Anime', overview: '',
        backdrop: '', meta: [], reason: '', match: null, youtubeId: 'abcdefghijk')],
        onView: (_) {}, autoplay: false, rotation: false),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Los avances están desactivados.'), findsOneWidget);
    navigator.currentState!.push<void>(MaterialPageRoute(
      builder: (_) => const Scaffold(body: Text('Ficha'))));
    await tester.pumpAndSettle();
    focused = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    final previousChecks = focusChecks;
    focused = true;
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(focusChecks, greaterThan(previousChecks));
    expect(find.text('Los avances están desactivados.'), findsOneWidget);
    expect(find.text('El avance no está en la pantalla activa.'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }, skip: !(Platform.isLinux || Platform.isWindows || Platform.isMacOS));
}
