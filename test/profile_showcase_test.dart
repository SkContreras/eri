import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/views/community/showcase_art.dart';
import 'package:jiruhub/views/community/social_panel.dart';

import '../tools/community/preview_profile.dart';

class _Artwork extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) {
    if (key == 'assets/community/showcase/test.webp') {
      return rootBundle.load('assets/community/a2.webp');
    }
    return rootBundle.load(key);
  }
}

Future<void> _open(
  WidgetTester tester,
  PreviewCommunity community, {
  ShowcaseStore? store,
  Size size = const Size(1120, 940),
  bool es = true,
  bool blur = true,
  bool contrast = false,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            highContrast: contrast,
            textScaler: TextScaler.linear(scale),
          ),
          child: Scaffold(
            body: Center(
              child: SocialPanel(
                community: community,
                es: es,
                initial: SocialPage.me,
                profileBlur: blur,
                showcaseStore: store ?? community.store,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(target), alignment: .45);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder _equip(String id) => find.byKey(ValueKey('equip-$id'));

void main() {
  test(
    'demo picks bundled artwork by ID without changing the real catalog',
    () {
      final preview = PreviewCommunity(
        assets: const {
          'assets/community/showcase/marathon.png',
          'assets/community/showcase/aurora.webp',
          'assets/community/night.webp',
        },
      );
      final data = ProfileShowcase.parse(preview.card['showcase']);
      expect(data.items['marathon']!.icon, 'marathon.png');
      expect(data.items['aurora']!.icon, 'aurora.webp');
      expect(data.items['night']!.icon, isNull);
      expect(
        ProfileShowcase.parse(sampleShowcase).items['marathon']!.icon,
        isNull,
      );
    },
  );
  test(
    'saved selections survive a Hive reopen without inventory data',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri-showcase-');
      addTearDown(() => dir.delete(recursive: true));
      Future<Box<dynamic>> open() =>
          Hive.openBox<dynamic>('profile', path: dir.path);
      final data = ProfileShowcase.parse(sampleShowcase);
      final original = await open();
      await ShowcaseStore.onDevice(original).save('owner', data.look.toJson());
      await original.close();
      final reopened = await open();
      addTearDown(reopened.close);
      final device = ShowcaseStore.onDevice(reopened);
      expect(device.readLocal!('other'), isNull);
      final raw = device.readLocal!('owner') as Map<Object?, Object?>;
      expect(
        raw.keys,
        unorderedEquals([
          'accent',
          'pins',
          'banner',
          'frame',
          'decoration',
          'title',
        ]),
      );
      expect(data.resolve(raw).toJson(), data.look.toJson());
    },
  );

  testWidgets('drag handle moves a pin and changing photos keeps the outfit', (
    tester,
  ) async {
    final c = PreviewCommunity();
    await _open(tester, c);
    await _tap(tester, find.text('Personalizar'));
    final handles = find.byType(ReorderableDragStartListener);
    final start = tester.getCenter(handles.first);
    final target = tester.getCenter(handles.at(2));
    await tester.timedDragFrom(
      start,
      target - start,
      const Duration(milliseconds: 680),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Guardar cambios'));
    final saved = c.store.readLocal!(c.code!) as Map<Object?, Object?>;
    expect(saved['pins'], ['night', 'host', 'marathon', 'music', 'original']);
    await _tap(tester, find.text('Editar perfil'));
    expect(find.byTooltip('Aurora'), findsOneWidget);
    expect(find.byTooltip('Órbita solar'), findsOneWidget);
    expect(find.text('Otaku'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('Avatar 1'));
    await _tap(tester, find.bySemanticsLabel('Portada 1'));
    expect(find.byTooltip('Aurora'), findsOneWidget);
    expect(c.store.readLocal!(c.code!), same(saved));
    expect(tester.takeException(), isNull);
  });

  testWidgets('only the first four friends load until more are requested', (
    tester,
  ) async {
    final c = PreviewCommunity();
    c.contacts.addAll([
      for (int i = 0; i < 8; i++)
        {'kind': 'friend', 'code': '00000000000$i', 'name': 'Amigo $i'},
    ]);
    await _open(tester, c);
    expect(find.text('Amigo 1'), findsOneWidget);
    expect(find.text('Amigo 2'), findsNothing);
    await _tap(tester, find.text('Ver más amigos'));
    expect(find.text('Amigo 7'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('old or malformed cards do not invent any profile data', () {
    for (final raw in [
      null,
      123,
      <Object?, Object?>{'level': 5, 'items': 'no', 'stats': []},
      {
        'level': {'number': -2, 'xp': 7},
        'stats': {'hours': double.infinity, 'rooms': -1, 'anime': '10'},
        'items': [
          null,
          1,
          <String, Object>{},
          {'kind': 'medal', 'id': '#', 'name': 'Bad'},
        ],
        'look': {
          'pins': ['id'],
          'accent': 7,
          'frame': 'missing',
        },
      },
    ]) {
      final data = ProfileShowcase.parse(raw);
      expect(data.level, isNull);
      expect(data.stats, isEmpty);
      expect(data.items, isEmpty);
      expect(data.look.toJson(), {'accent': 'automatic', 'pins': <String>[]});
    }
    final data = ProfileShowcase.parse({
      'level': {'number': 0, 'xp': 0, 'nextXp': 0},
      'stats': {'streak': 0, 'hours': 9, 'extra': 22},
    });
    expect(data.level, (number: 0, xp: 0, nextXp: null));
    expect(data.stats, {ProfileMetric.streak: 0, ProfileMetric.hours: 9});
  });

  test('artwork is restricted to a single local PNG or WebP file', () {
    final data = ProfileShowcase.parse({
      'items': [
        for (final (index, file) in [
          'maraton-2.png',
          'gift_v2.webp',
          'https://example.org/i.png',
          '../x.png',
          'a/b.png',
          'image.svg',
          'a.webp?x=1',
        ].indexed)
          {'id': 'id$index', 'kind': 'medal', 'name': 'Item', 'icon': file},
        {'id': 'id1', 'kind': 'banner', 'name': 'Duplicate'},
        {'id': 'unknown', 'kind': 'other', 'name': 'Later'},
      ],
    });
    expect(data.items, hasLength(7));
    expect(data.items['id0']!.icon, 'maraton-2.png');
    expect(data.items['id1']!.icon, 'gift_v2.webp');
    expect(data.items.values.skip(2).map((i) => i.icon), everyElement(isNull));
  });

  test('only five unique owned awards and correctly typed slots survive', () {
    final data = ProfileShowcase.parse(sampleShowcase);
    final look = data.resolve({
      'accent': 'violet',
      'banner': 'ocean',
      'frame': 'ocean',
      'title': 'missing',
      'stats': {'rooms': 1},
      'level': {'number': 800},
      'pins': [
        'host',
        1,
        'host',
        'otaku',
        'night',
        'original',
        'missing',
        'music',
        'spring',
        'marathon',
      ],
    });
    expect(look.toJson(), {
      'accent': 'violet',
      'pins': ['host', 'night', 'original', 'music', 'spring'],
      'frame': 'ocean',
    });
    expect(look.toggle(data.items['marathon']!), same(look));
    expect(look.move(0, 5), same(look));
    expect(look.move(0, 4).pins.last, 'host');
    expect(look.pins.first, 'host');
    expect(look.toggle(data.items['solar']!).worn, {
      ShowcaseKind.frame: 'solar',
    });
    expect(look.toggle(data.items['ocean']!).worn, isEmpty);
    final smaller = ProfileShowcase.parse({
      'items': [
        {'id': 'host', 'kind': 'medal', 'name': 'Host'},
      ],
    });
    expect(smaller.resolve(look.toJson()).toJson(), {
      'accent': 'violet',
      'pins': ['host'],
    });
  });

  testWidgets(
    'packaged artwork replaces the fallback and missing files recover',
    (tester) async {
      final data = ProfileShowcase.parse({
        'items': [
          for (final id in ['test', 'missing'])
            {'id': id, 'kind': 'medal', 'name': id, 'icon': '$id.webp'},
        ],
      });
      final bundle = _Artwork();
      await tester.pumpWidget(
        MaterialApp(
          home: DefaultAssetBundle(
            bundle: bundle,
            child: Row(
              children: [
                for (final item in data.items.values)
                  ShowcaseArt(item, key: ValueKey(item.id)),
              ],
            ),
          ),
        ),
      );
      final failed = <Object>[];
      await tester.runAsync(() async {
        final context = tester.element(find.byKey(const ValueKey('test')));
        for (final image in tester.widgetList<Image>(find.byType(Image))) {
          await precacheImage(
            image.image,
            context,
            onError: (e, _) => failed.add(e),
          );
        }
      });
      await tester.pumpAndSettle();
      expect(failed, hasLength(1));
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('owner filters, reorders, equips and saves only appearance IDs', (
    tester,
  ) async {
    final c = PreviewCommunity();
    await _open(tester, c);
    expect(find.text('Nivel 42'), findsOneWidget);
    expect(find.text('7350 / 10000 XP'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget);
    await tester.tap(find.byTooltip('Aurora'));
    await tester.pumpAndSettle();
    expect(find.text('Aurora'), findsOneWidget);
    await _tap(tester, find.text('Cerrar'));
    await _tap(tester, find.text('Maratonista'));
    expect(find.textContaining('Terminaste una temporada'), findsOneWidget);
    await _tap(tester, find.text('Cerrar'));
    await _tap(tester, find.text('Personalizar'));
    expect(find.text('Solo visible en este dispositivo.'), findsOneWidget);
    await _tap(tester, find.text('Logros'));
    expect(tester.widget<IconButton>(_equip('spring')).onPressed, isNull);
    await _tap(tester, find.byTooltip('Maratonista'));
    await _tap(tester, find.text('Mover después'));
    await _tap(tester, _equip('music'));
    await _tap(tester, _equip('spring'));
    await _tap(tester, find.text('Estandartes'));
    await _tap(tester, _equip('eclipse'));
    await _tap(tester, find.byTooltip('Violeta'));
    await _tap(tester, find.text('Guardar cambios'));
    expect(c.store.readLocal!(c.code!), {
      'accent': 'violet',
      'pins': ['night', 'marathon', 'host', 'original', 'spring'],
      'banner': 'eclipse',
      'frame': 'solar',
      'title': 'otaku',
      'decoration': 'sky',
    });
    expect(find.byTooltip('Eclipse'), findsOneWidget);
    expect(find.text('Primavera'), findsOneWidget);
    await _tap(tester, find.text('Personalizar'));
    await _tap(tester, find.byTooltip('Noctámbulo'));
    await _tap(tester, find.text('Quitar de la vitrina'));
    await _tap(tester, find.text('Cancelar'));
    expect(find.text('Noctámbulo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('visitor sees the public collection with no local preferences', (
    tester,
  ) async {
    final c = PreviewCommunity();
    final reads = <String>[];
    await _open(
      tester,
      c,
      store: ShowcaseStore(
        readLocal: (code) {
          reads.add(code);
          return {
            'accent': 'ocean',
            'pins': ['original'],
          };
        },
        save: (_, _) async => fail('visitor attempted to write'),
      ),
    );
    await _tap(tester, find.text('Luna'));
    expect(find.text('Fan del anime'), findsOneWidget);
    expect(find.text('Primavera'), findsOneWidget);
    expect(find.text('Pionero'), findsNothing);
    expect(find.text('Amigos'), findsNothing);
    expect(find.text('Personalizar'), findsNothing);
    expect(find.text('Editar perfil'), findsNothing);
    await _tap(tester, find.text('Ver colección'));
    expect(find.text('Guardar cambios'), findsNothing);
    expect(_equip('marathon'), findsNothing);
    await _tap(tester, find.text('Maratonista'));
    expect(find.textContaining('Terminaste una temporada'), findsOneWidget);
    await _tap(tester, find.text('Cerrar'));
    await _tap(tester, find.byTooltip('Volver'));
    await _tap(tester, find.byTooltip('Volver'));
    expect(find.text('Pionero'), findsOneWidget);
    expect(find.text('Primavera'), findsNothing);
    expect(reads, isNotEmpty);
    expect(reads, everyElement(c.code));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a failed save preserves the draft and blocks duplicate requests',
    (tester) async {
      final c = PreviewCommunity();
      final pending = Completer<void>();
      var attempts = 0;
      final store = ShowcaseStore(
        save: (code, look) async {
          expect(code, c.code);
          expect(look['accent'], 'ocean');
          attempts++;
          if (attempts == 1) throw StateError('offline');
          await pending.future;
        },
      );
      await _open(tester, c, store: store);
      await _tap(tester, find.text('Personalizar'));
      expect(find.text('Solo visible en este dispositivo.'), findsNothing);
      await _tap(tester, find.byTooltip('Océano'));
      final save = find.text('Guardar cambios');
      await _tap(tester, save);
      expect(find.textContaining('No se pudo guardar'), findsOneWidget);
      await tester.tap(save);
      await tester.pump();
      await tester.tap(save);
      await tester.pump();
      expect(attempts, 2);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      pending.complete();
      await tester.pumpAndSettle();
      expect(find.text('Personalizar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a refresh reconciles the draft and a new session discards it', (
    tester,
  ) async {
    final c = PreviewCommunity();
    await _open(tester, c);
    await _tap(tester, find.text('Personalizar'));
    await _tap(tester, find.byTooltip('Menta'));
    c.card = {
      ...c.card,
      'showcase': {
        'items': [
          {'id': 'music', 'kind': 'achievement', 'name': 'Melómano'},
        ],
      },
    };
    await c.refresh();
    await tester.pumpAndSettle();
    expect(find.text('1 / 5'), findsOneWidget);
    expect(find.byTooltip('Aurora'), findsNothing);
    await _tap(tester, find.text('Guardar cambios'));
    final owner = c.code!;
    expect(c.store.readLocal!(owner), {
      'pins': ['music'],
      'accent': 'mint',
    });
    await _tap(tester, find.text('Personalizar'));
    await _tap(tester, find.byTooltip('Rosa'));
    c.code = 'BBBBBBBBBBBB';
    await c.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Volver a entrar'), findsOneWidget);
    expect(c.store.readLocal!(c.code!), isNull);
    expect(
      (c.store.readLocal!(owner) as Map<Object?, Object?>)['accent'],
      'mint',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty inventory allows only an accent and no fake stats', (
    tester,
  ) async {
    final c = PreviewCommunity();
    c.card.remove('showcase');
    c.card['favorites'] = <String>[];
    c.contacts.clear();
    await _open(tester, c, blur: false, size: const Size(360, 670));
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.textContaining('Nivel'), findsNothing);
    expect(find.text('Animes vistos'), findsNothing);
    await _tap(tester, find.text('Personalizar'));
    expect(find.text('Colección'), findsNothing);
    await _tap(tester, find.byTooltip('Rosa'));
    await _tap(tester, find.text('Guardar cambios'));
    expect(c.store.readLocal!(c.code!), {'accent': 'rose', 'pins': <String>[]});
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'system Back cancels the draft and favorites return their Eri link',
    (tester) async {
      final c = PreviewCommunity();
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final route = showDialog<EriLink>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => SocialPanel(
          community: c,
          es: true,
          initial: SocialPage.me,
          showcaseStore: c.store,
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Personalizar'));
      await _tap(tester, find.byTooltip('Rosa'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Mi perfil'), findsOneWidget);
      expect(c.store.readLocal!(c.code!), isNull);
      await _tap(tester, find.text('Dandadan'));
      final link = await route;
      expect(link?.kind, EriDestination.anime);
      expect(link?.value, 'Dandadan');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('copy link only puts the public profile URL on the clipboard', (
    tester,
  ) async {
    final c = PreviewCommunity();
    final messenger = tester.binding.defaultBinaryMessenger;
    Object? clipboard;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = call.arguments;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _open(tester, c);
    await _tap(tester, find.text('Copiar enlace'));
    expect(clipboard, {'text': c.shareUrl});
    expect(find.text('Enlace de perfil copiado.'), findsOneWidget);
    expect(c.store.readLocal!(c.code!), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'equipped title, frame and decoration can be replaced or removed',
    (tester) async {
      final c = PreviewCommunity();
      await _open(tester, c);
      await _tap(tester, find.text('Personalizar'));
      await _tap(tester, find.text('Títulos'));
      await _tap(tester, _equip('fan'));
      await _tap(tester, find.text('Marcos'));
      await _tap(tester, _equip('ocean'));
      await _tap(tester, find.text('Decoraciones'));
      await _tap(tester, _equip('sky'));
      await _tap(tester, find.text('Guardar cambios'));
      final saved = c.store.readLocal!(c.code!) as Map<Object?, Object?>;
      expect(saved['title'], 'fan');
      expect(saved['frame'], 'ocean');
      expect(saved.containsKey('decoration'), isFalse);
      expect(find.byTooltip('Mar profundo'), findsOneWidget);
      expect(find.text('Fan del anime'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (size, scale) in const [
    (Size(320, 620), 1.0),
    (Size(320, 568), 2.0),
    (Size(568, 320), 1.7),
    (Size(390, 844), 1.6),
    (Size(780, 420), 1.0),
    (Size(1344, 756), 2.0),
  ]) {
    testWidgets('profile with large text and high contrast at $size / $scale', (
      tester,
    ) async {
      final c = PreviewCommunity();
      await _open(
        tester,
        c,
        size: size,
        scale: scale,
        es: false,
        contrast: true,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('My profile'), findsOneWidget);
      final customize = find.text('Customize');
      if (customize.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          customize,
          230,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await _tap(tester, customize);
      expect(find.text('Save changes'), findsOneWidget);
      await _tap(tester, find.text('Cancel'));
      expect(c.store.readLocal!(c.code!), isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
