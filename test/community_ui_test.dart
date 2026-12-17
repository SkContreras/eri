import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/community/profile_art.dart';
import 'package:jiruhub/views/community/social_bar.dart';
import 'package:jiruhub/views/community/social_panel.dart';
import 'package:jiruhub/views/community/welcome.dart';

class _Community extends Community {
  @override
  bool available = false;
  @override
  String? get provider => available ? 'google' : null;
  String? loginProvider;
  Json? action;
  @override
  Future<bool> refresh() async => true;
  @override
  void markSeen(Iterable<Json> visible) {}
  @override
  void cancel() {}
  @override
  Future<void> login(String provider) async {
    loginProvider = provider;
    available = true;
    notifyListeners();
  }

  @override
  Future<bool> act(String operation, [Json args = const {}]) async {
    action = {'operation': operation, ...args};
    return true;
  }

  @override
  Future<Json> profile(String target) async => {
    'name': 'Haru',
    'alias': 'haru',
    'code': 'EFA000000123',
    'avatar': 'a3',
    'cover': 'c2',
    'discoverable': true,
    'connections': [
      {'name': 'Rin', 'alias': 'rin', 'code': '000000000222', 'avatar': 'a4'},
    ],
  };
  void fixture() {
    available = true;
    name = 'Luna';
    code = '000000000001';
    card = {
      'code': code,
      'revision': 7,
      'alias': 'luna_9',
      'name': name,
      'bio': 'Siempre tengo tiempo para un capítulo más.',
      'avatar': 'a0',
      'cover': 'c1',
      'favorites': ['Frieren', 'Haikyu!!', 'Violet Evergarden'],
    };
    contacts = [
      {
        'kind': 'friend',
        'name': 'Haru',
        'alias': 'haru',
        'code': 'EFA000000123',
        'avatar': 'a3',
        'unread': 2,
      },
      {
        'kind': 'received',
        'name': 'Yui',
        'alias': 'yui',
        'code': '999999999999',
        'avatar': 'a4',
      },
    ];
  }
}

final _snapshot = Platform.environment['ERI_TEST_SCREENSHOTS'];
const _key = Key('surface');
Future<void> _pump(WidgetTester tester, Widget child, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xffff99bb),
            brightness: Brightness.dark,
            primary: const Color(0xffffa9c7),
          ),
          fontFamily: _snapshot == null ? null : 'EriTest',
        ),
        home: Scaffold(
          backgroundColor: const Color(0xff0c0e1a),
          body: Center(child: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (_snapshot == null) return;
  await tester.runAsync(() async {
    await Future.wait([
      for (final image in tester.widgetList<Image>(find.byType(Image)))
        precacheImage(image.image, tester.element(find.byKey(_key))),
    ]);
  });
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_key),
    );
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '$_snapshot/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_snapshot == null) return;
    final loader = FontLoader('EriTest');
    for (final weight in ['Regular', 'Bold']) {
      final file = [
        File('/usr/share/fonts/noto/NotoSans-$weight.ttf'),
        File('/usr/share/fonts/truetype/noto/NotoSans-$weight.ttf'),
      ].firstWhere((font) => font.existsSync());
      loader.addFont(file.readAsBytes().then((v) => ByteData.sublistView(v)));
    }
    await loader.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  testWidgets('private invitations in alerts keep a separate dismiss action', (
    tester,
  ) async {
    final c = _Community()..fixture();
    final room = newPartyKey();
    c.contacts.first['room'] = room;
    await _pump(
      tester,
      SocialPanel(community: c, es: true, initial: SocialPage.alerts),
      const Size(360, 730),
    );
    expect(find.text('Sala de Haru'), findsOneWidget);
    expect(find.text('Unirse a sala'), findsOneWidget);
    expect(find.textContaining(room), findsNothing);
    await _capture(tester, 'private-room');
    await tester.tap(find.byTooltip('Descartar'));
    await tester.pumpAndSettle();
    expect(c.action?['operation'], 'dismiss');
    expect(c.action?['room'], room);
    expect(tester.takeException(), isNull);
  });

  for (final width in [360.0, 1144.0]) {
    testWidgets(
      'onboarding $width offers Google and keeps the chosen display name separate from the alias',
      (tester) async {
        final community = _Community();
        await _pump(
          tester,
          EriWelcome(es: true, first: true, community: community),
          Size(width, width < 500 ? 630 : 710),
        );
        expect(find.text('Explorar sin cuenta'), findsOneWidget);
        final google = find.text('Continuar con Google');
        await _capture(tester, 'welcome-${width.round()}');
        await tester.ensureVisible(google);
        await tester.tap(google);
        await tester.pumpAndSettle();
        expect(community.loginProvider, 'google');
        expect(find.text('Crear perfil social'), findsOneWidget);
        // A two-code-point grapheme occupies two positions in the service.
        await tester.enterText(find.byType(TextField), '👍🏽' * 17);
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '👍🏽' * 16,
        );
        expect(find.text('32 / 32'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Mi nombre');
        expect(find.text('Mi nombre'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets('profile and editor adapt at $width', (tester) async {
      final c = _Community()..fixture();
      await _pump(
        tester,
        SocialPanel(community: c, es: true, initial: SocialPage.me),
        Size(width, 730),
      );
      await _capture(tester, 'profile-${width.round()}');
      expect(find.text('Luna'), findsOneWidget);
      final edit = find.text('Editar perfil');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await tester.pumpAndSettle();
      await _capture(tester, 'editor-${width.round()}');
      expect(find.text('luna_9'), findsOneWidget);
      final bio = find.byWidgetPredicate(
        (v) => v is TextField && v.decoration?.labelText == 'Biografía',
      );
      await tester.scrollUntilVisible(
        bio,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(bio, 'Películas y anime');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final title = find.byWidgetPredicate(
        (v) => v is TextField && v.decoration?.hintText == 'Añadir título',
      );
      await tester.scrollUntilVisible(
        title,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(title, 'Skip and Loafer');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final save = find.text('Guardar perfil');
      await tester.scrollUntilVisible(
        save,
        190,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(c.action?['operation'], 'edit');
      expect(c.action?['revision'], 7);
      expect(c.action?['favorites'], contains('Skip and Loafer'));
      expect(c.action?['name'], 'Luna');
      expect(c.action?['alias'], 'luna_9');
      expect(c.action?['bio'], 'Películas y anime');
      expect(c.action?['favorites'], contains('Frieren'));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('all five social actions are reachable from the compact bar', (
    tester,
  ) async {
    final visits = <SocialPage?>[];
    await _pump(
      tester,
      CommunityActions(
        es: true,
        compact: true,
        card: const {},
        activity: 1,
        messages: 2,
        requests: 3,
        active: false,
        warning: false,
        label: 'Unirse a sala',
        open: ([page]) => visits.add(page),
      ),
      const Size(290, 90),
    );
    for (final title in [
      'Unirse a sala',
      'Amigos y solicitudes',
      'Mensajes',
      'Notificaciones',
      'Mi perfil',
    ]) {
      await tester.tap(find.byTooltip(title));
    }
    expect(visits, [
      null,
      SocialPage.friends,
      SocialPage.inbox,
      SocialPage.alerts,
      SocialPage.me,
    ]);
  });
  testWidgets(
    'friend link shows a profile with opt-in connections, never sends an automatic request',
    (tester) async {
      final c = _Community()..fixture();
      await _pump(
        tester,
        SocialPanel(
          community: c,
          es: true,
          initial: SocialPage.friends,
          target: '@haru',
        ),
        const Size(680, 760),
      );
      expect(find.text('Haru'), findsOneWidget);
      expect(find.text('Rin'), findsOneWidget);
      expect(c.action, isNull);
      expect(c.unread, 2);
      expect(c.requests.length, 1);
    },
  );
  testWidgets(
    'Linux accepts the bundled image chooser and handles cancellation',
    (tester) async {
      const channel = MethodChannel('sameeri/anime_scene_clipboard');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? selection;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickImage');
        return selection;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(await pickProfilePicture(true), isNull);
      selection = File('assets/community/a2.webp').absolute.path;
      final result = await tester.runAsync(() => pickProfilePicture(true));
      expect(ByteData.sublistView(result!).getUint32(16), 240);
    },
    skip: !Platform.isLinux,
  );
  test(
    'profile pictures normalize both crops and reject oversized uploads',
    () async {
      final bytes = await File('assets/community/welcome.webp').readAsBytes();
      for (final avatar in [true, false]) {
        final png = await normalizeProfilePicture(bytes, avatar: avatar);
        if (_snapshot != null) {
          await File(
            '$_snapshot/eri-test-${avatar ? 'avatar' : 'cover'}.png',
          ).writeAsBytes(png);
        }
        final data = ByteData.sublistView(png);
        expect(data.getUint32(16), avatar ? 240 : 864);
        expect(data.getUint32(20), avatar ? 240 : 288);
      }
      await expectLater(
        normalizeProfilePicture(Uint8List(12 * 1024 * 1024 + 1), avatar: true),
        throwsFormatException,
      );
    },
  );
}
