import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/medal_sync.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/banner_catalog.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/views/achievements/prize_art.dart';
import 'package:jiruhub/views/community/profile_art.dart';
import 'package:jiruhub/views/community/profile_banner_canvas.dart';
import 'package:jiruhub/views/community/profile_banner_studio.dart';
import 'package:jiruhub/views/community/profile_editor.dart';
import 'package:jiruhub/views/community/profile_favorites.dart';
import 'package:jiruhub/views/community/social_panel.dart';

import '../tools/community/preview_profile.dart';

class _Catalog extends PreviewCatalog {
  final lookups = <BannerFavorite>[];
  final batches = <Set<int>>[];
  final signals = StreamController<bool>.broadcast(sync: true);
  final pending = <String, Completer<List<BannerMatch>>>{};
  final tokens = <String, CancelToken>{};
  final libraryRows = <LibraryAnime>[];
  final images = <Uri>[];
  int libraryReads = 0;
  bool online = true;
  bool failImage = false;
  bool failSearch = false;

  @override
  bool get enabled => online;
  @override
  Stream<bool> get permissions => signals.stream;
  @override
  Future<List<LibraryAnime>> library() async {
    libraryReads++;
    return libraryRows;
  }

  @override
  Future<List<BannerMatch>> search(
    BannerFavorite favorite,
    CancelToken cancel,
  ) async {
    lookups.add(favorite);
    tokens[favorite.title] = cancel;
    if (failSearch) throw const SocketException('offline');
    return pending[favorite.title]?.future ?? super.search(favorite, cancel);
  }

  @override
  Future<List<BannerMatch>> byId(Set<int> ids, CancelToken cancel) {
    batches.add(ids);
    return super.byId(ids, cancel);
  }

  @override
  Future<Uint8List> image(Uri uri, CancelToken cancel) {
    images.add(uri);
    if (failImage) throw const FormatException('source');
    return super.image(uri, cancel);
  }
}

Future<void> _waitFor(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 80 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
  expect(done(), isTrue);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(target), alignment: .45);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder _key(String id) => find.byKey(ValueKey(id));

Future<PreviewCommunity> _profile(
  WidgetTester tester,
  _Catalog catalog, {
  Size size = const Size(1152, 881),
  double scale = 1,
  bool es = true,
  MedalSync? sync,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  addTearDown(catalog.signals.close);
  final community = (await tester.runAsync(PreviewCommunity.fromAssets))!;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: SocialPanel(
              es: es,
              initial: SocialPage.me,
              community: community,
              medalBook: sync == null ? community.medals : null,
              medalSync: sync,
              showcaseStore: community.store,
              bannerCatalog: catalog,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return community;
}

Future<void> _openStudio(WidgetTester tester) async {
  await tester.tap(_key('profile-change-cover'));
  await tester.pump();
  await _waitFor(tester, () => _key('banner-panel-0').evaluate().isNotEmpty);
}

ProfileBannerPainter _painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((p) => p.painter)
    .whereType<ProfileBannerPainter>()
    .single;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'matches require an anime, a non-adult flag and release-specific AniList artwork',
    () {
      const base = 'https://s4.anilist.co/file/anilistcdn/media/anime';
      const good = {
        'id': 12345,
        'title': {'romaji': 'Series'},
        'seasonYear': 2025,
        'isAdult': false,
        'bannerImage': '$base/banner/12345-Sg64Ku.jpg',
        'coverImage': {
          'large': '$base/cover/large/bx12345-OKJ8Zz.jpg',
          'medium': '$base/cover/medium/b12345-Kqa1dM.png',
        },
      };
      final info = BannerMatch.parse(good)!;
      expect(info.year, 2025);
      expect(info.title, 'Series');
      expect(info.card, info.poster);
      expect(info.banner.toString(), good['bannerImage']);
      expect(info.thumbnail?.path, endsWith('b12345-Kqa1dM.png'));
      final onlyPoster = BannerMatch.parse({...good, 'bannerImage': null})!;
      expect(onlyPoster.poster, isNotNull);
      expect(onlyPoster.banner, isNull);
      for (final flag in [true, null, 'false']) {
        expect(BannerMatch.parse({...good, 'isAdult': flag}), isNull);
      }
      for (final bad in [
        'https://s4.anilist.co.other.net/file/anilistcdn/media/anime/banner/12345.jpg',
        'http://s4.anilist.co/file/anilistcdn/media/anime/banner/12345.jpg',
        'https://secret@s4.anilist.co/file/anilistcdn/media/anime/banner/12345.jpg',
        '$base/banner/12345.jpg?path=other',
        '$base/banner/12345.jpg#x',
        '$base/banner/12346.jpg',
        '$base/banner/12345.svg',
        '$base/cover/large/bx12345.png',
        'asset:assets/community/a2.webp',
        'file:/home/user/foo.jpg',
      ]) {
        expect(
          BannerMatch.parse({...good, 'coverImage': null, 'bannerImage': bad}),
          isNull,
          reason: bad,
        );
      }
    },
  );

  test(
    'artwork reads enforce status, type, byte budget and cancellation',
    () async {
      ResponseBody response(
        List<int> bytes, {
        int status = 200,
        String mime = 'image/jpeg',
        int? length,
      }) => ResponseBody.fromBytes(
        bytes,
        status,
        headers: {
          Headers.contentTypeHeader: [mime],
          if (length != null) Headers.contentLengthHeader: ['$length'],
        },
      );
      final bytes = await AniListBannerCatalog.readImage(
        response([1, 2, 3]),
        CancelToken(),
      );
      expect(bytes, [1, 2, 3]);
      for (final bad in [
        response([1], status: 302),
        response([1], mime: 'text/html'),
        response([]),
        response([1], length: AniListBannerCatalog.maxBytes + 1),
        response(Uint8List(AniListBannerCatalog.maxBytes + 1)),
      ]) {
        await expectLater(
          AniListBannerCatalog.readImage(bad, CancelToken()),
          throwsFormatException,
        );
      }
      await expectLater(
        AniListBannerCatalog.readImage(response([1]), CancelToken()..cancel()),
        throwsFormatException,
      );
    },
  );

  test(
    'favorite references stay aligned and reject missing or out-of-range IDs',
    () {
      const titles = ['A', 'B', 'C'];
      expect(profileFavoriteIds(titles, null), isEmpty);
      expect(profileFavoriteIds(titles, [123]), isEmpty);
      expect(profileFavoriteIds(titles, ['123', -8, 100000000]), isEmpty);
      expect(profileFavoriteIds(titles, [87, null, 51]), {'A': 87, 'C': 51});
    },
  );

  test(
    'reusable cover painter crops, clamps and keeps the three PNG panels in order',
    () async {
      Future<ui.Image> solid(Color color) async {
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(color, BlendMode.src);
        final picture = recorder.endRecording();
        try {
          return await picture.toImage(120, 240);
        } finally {
          picture.dispose();
        }
      }

      final frames = await Future.wait([
        solid(const Color(0xffff0000)),
        solid(const Color(0xff00ff00)),
        solid(const Color(0xff0000ff)),
      ]);
      addTearDown(() {
        for (final image in frames) {
          image.dispose();
        }
      });
      final panels = [for (final frame in frames) BannerPanel(frame, 'Test')];
      final zoom = panels.first
          .adjust(zoom: 10)
          .drag(const Offset(50000, -50000), profileCoverSize);
      expect(zoom.zoom, 2.5);
      expect(zoom.position, const Offset(0, 1));
      expect(zoom.reset().zoom, 1);
      for (var i = 0; i < panels.length; i++) {
        final area = ProfileBannerPainter.bounds(i, 3);
        expect(ProfileBannerPainter.hit(area.center, 3), i);
      }
      final painter = ProfileBannerPainter(panels, BannerTone.original);
      final png = await painter.encode();
      expect(png.length, lessThanOrEqualTo(profileCoverLimit));
      final image = await decodeProfilePicture(png, profileCoverSize);
      addTearDown(image.dispose);
      expect(image.width, 864);
      expect(image.height, 288);
      final pixels = (await image.toByteData())!;
      expect(pixels.getUint32((864 * 144 + 144) * 4), 0xff0000ff);
      expect(pixels.getUint32((864 * 144 + 432) * 4), 0x00ff00ff);
      expect(pixels.getUint32((864 * 144 + 720) * 4), 0x0000ffff);
      final awarded = ProfileBannerPainter(
        panels,
        BannerTone.manga,
        prizes: const [Prize.pilot],
        prizePosition: const Offset(-100, 5000),
      );
      expect(awarded.prizeBounds.left, greaterThan(0));
      expect(awarded.prizeBounds.bottom, lessThan(288));
      expect(await awarded.encode(), isNot(equals(png)));
    },
  );

  test(
    'the profile uses earned prize art without mutating the book or a visitor card',
    () {
      final book = previewMedals();
      final initial = book.pins;
      final data = ProfileShowcase.parse(null);
      final enriched = data.withMedals(book, true);
      expect(Prize.values, hasLength(50));
      final pieces = enriched.items.values
          .map((i) => i.prize)
          .whereType<Prize>();
      expect(pieces, hasLength(book.earnedCount));
      expect(pieces, containsAll(initial));
      expect(pieces.every(book.owns), isTrue);
      expect(
        enriched.items.values
            .where((item) => item.prize == null)
            .map((item) => item.id),
        LevelReward.values
            .where((r) => r.level <= book.experience!.number)
            .map((r) => r.id),
      );
      expect(enriched.look.pins, initial.map((p) => 'eri-prize-${p.name}'));
      expect(enriched.items['eri-prize-legend'], isNull);
      expect(data.items, isEmpty);
      expect(data.withMedals(null, false).items, isEmpty);
      expect(book.pins, initial);
    },
  );

  testWidgets(
    'selecting a favorite reads only its public reference, supports poster mode and can cancel',
    (tester) async {
      final catalog = _Catalog();
      final c = await _profile(tester, catalog);
      expect(catalog.lookups, isEmpty);
      expect(catalog.batches.single, {99000001, 99000002, 99000003, 99000004});
      await _openStudio(tester);
      expect(catalog.lookups, isEmpty);
      await _tap(tester, find.widgetWithText(ActionChip, 'Medianoche'));
      expect(catalog.lookups.single, (
        title: 'Medianoche',
        releaseId: 99000002,
      ));
      await tester.tap(_key('anime-99000002'));
      await _waitFor(tester, () => _painter(tester).panels.single.portrait);
      expect(_painter(tester).panels.single.poster, isTrue);
      await _tap(tester, find.byTooltip('Rellenar portada'));
      expect(_painter(tester).panels.single.poster, isFalse);
      await _tap(tester, _key('tone-dusk'));
      expect(_painter(tester).tone, BannerTone.dusk);
      await _tap(tester, find.byTooltip('Ver en perfil'));
      await _tap(tester, find.byTooltip('Volver al encuadre'));
      await _tap(tester, find.byTooltip('Cerrar editor de portada'));
      expect(c.card['cover'], 'c1');
      expect(c.card['revision'], 1);
      expect(find.text('Mi perfil'), findsOneWidget);
    },
  );

  testWidgets(
    'three independent panels, draggable prizes and draft application preserve the owner data',
    (tester) async {
      final catalog = _Catalog();
      final c = await _profile(tester, catalog);
      final ids = c.card['favoriteIds'];
      await _openStudio(tester);
      for (final (n, key) in ['banner-night-courier', 'banner-c2'].indexed) {
        await _tap(tester, _key('banner-add'));
        expect(
          tester.widget<FilledButton>(_key('banner-apply')).onPressed,
          isNull,
        );
        await tester.tap(_key(key));
        await _waitFor(
          tester,
          () => _key('banner-panel-${n + 1}').evaluate().isNotEmpty,
        );
      }
      expect(_painter(tester).panels, hasLength(3));
      expect(_key('banner-add'), findsNothing);
      await _tap(tester, _key('banner-panel-1'));
      await tester.drag(_key('banner-zoom'), const Offset(62, 0));
      await tester.pumpAndSettle();
      expect(_painter(tester).panels[1].zoom, greaterThan(1));
      expect(_painter(tester).panels.first.zoom, 1);
      final framing = _painter(tester).panels[1].position;
      await tester.drag(_key('banner-canvas'), const Offset(0, 55));
      await tester.pumpAndSettle();
      expect(_painter(tester).panels[1].position, isNot(framing));
      await _tap(tester, find.byTooltip('Mostrar mis logros'));
      final before = _painter(tester);
      expect(before.prizes, c.medals.pins);
      final preview = tester.getRect(_key('banner-canvas'));
      final point =
          preview.topLeft + before.prizeBounds.center * (preview.width / 864);
      await tester.dragFrom(point, const Offset(95, -30));
      await tester.pumpAndSettle();
      expect(
        _painter(tester).prizeBounds.center.dx,
        greaterThan(before.prizeBounds.center.dx),
      );
      await _tap(tester, find.byTooltip('Quitar imagen'));
      expect(_painter(tester).panels, hasLength(2));
      await tester.tap(_key('banner-apply'));
      await _waitFor(
        tester,
        () => find.byType(ProfileBannerStudio).evaluate().isEmpty,
      );
      expect(c.card['cover'], 'c1');
      expect(c.card['revision'], 1);
      await _tap(tester, find.text('Guardar perfil'));
      expect(c.card['revision'], 2);
      expect(c.card['favoriteIds'], ids);
      expect(c.card['cover'], isA<Uint8List>());
      final bytes = ByteData.sublistView(c.card['cover'] as Uint8List);
      expect(bytes.getUint32(16), 864);
      expect(bytes.getUint32(20), 288);
      await _openStudio(tester);
      expect(_painter(tester).panels.single.label, 'Tu portada');
      await _tap(tester, find.byTooltip('Cerrar editor de portada'));
      expect(c.card['revision'], 2);
    },
  );

  testWidgets(
    'a new search cancels the old one and revocation discards catalog results',
    (tester) async {
      final catalog = _Catalog();
      await _profile(tester, catalog);
      await _openStudio(tester);
      final pending = catalog.pending['first'] = Completer<List<BannerMatch>>();
      await tester.enterText(_key('banner-search'), 'first');
      expect(catalog.lookups, isEmpty);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(catalog.lookups.single.title, 'first');
      await tester.enterText(_key('banner-search'), 'Medianoche');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(catalog.tokens['first']!.isCancelled, isTrue);
      expect(_key('anime-99000002'), findsOneWidget);
      pending.complete([PreviewCatalog.items.first]);
      await tester.pumpAndSettle();
      expect(_key('anime-99000001'), findsNothing);
      catalog.online = false;
      catalog.signals.add(false);
      await tester.pumpAndSettle();
      expect(catalog.tokens['Medianoche']!.isCancelled, isTrue);
      expect(_key('banner-search'), findsNothing);
      expect(_key('anime-99000002'), findsNothing);
      expect(find.textContaining('Motor unificado'), findsOneWidget);
      expect(_key('banner-c0'), findsOneWidget);
      await _tap(tester, find.byTooltip('Cerrar editor de portada'));
    },
  );

  testWidgets(
    'a disabled catalog never requests metadata and switching owner closes the studio',
    (tester) async {
      final catalog = _Catalog()..online = false;
      final c = await _profile(tester, catalog);
      await _openStudio(tester);
      expect(catalog.batches, isEmpty);
      expect(catalog.lookups, isEmpty);
      expect(_key('banner-search'), findsNothing);
      expect(_key('banner-c1'), findsOneWidget);
      c.code = 'EEEEEEEEEEEE';
      await c.refresh();
      await tester.pumpAndSettle();
      expect(find.byType(ProfileBannerStudio), findsNothing);
      expect(c.card['cover'], 'c1');
      expect(c.card['revision'], 1);
    },
  );

  testWidgets(
    'an unavailable image keeps the prior crop usable and an empty search keeps the gallery',
    (tester) async {
      final catalog = _Catalog();
      await _profile(tester, catalog);
      await _openStudio(tester);
      final current = _painter(tester).panels.first;
      await tester.enterText(_key('banner-search'), 'missing');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.textContaining('No hay imágenes'), findsOneWidget);
      expect(_key('banner-c1'), findsOneWidget);
      catalog.failImage = true;
      await _tap(tester, find.widgetWithText(ActionChip, 'Medianoche'));
      await _tap(tester, _key('anime-99000002'));
      expect(find.textContaining('No se pudo abrir la imagen'), findsOneWidget);
      expect(_painter(tester).panels.first, same(current));
      await _tap(tester, find.byTooltip('Cerrar editor de portada'));
    },
  );

  testWidgets(
    'edit favorites jumps to the list and ranks keep their release IDs',
    (tester) async {
      final catalog = _Catalog();
      final c = await _profile(tester, catalog, size: const Size(390, 844));
      final shortcut = find.byTooltip('Editar favoritos');
      await tester.scrollUntilVisible(
        shortcut,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(tester, shortcut);
      final first = find.byKey(const ValueKey('favorite-order-Entre nubes'));
      expect(first.hitTestable(), findsOneWidget);
      await _tap(tester, find.byTooltip('Opciones de Un verano azul'));
      await _tap(tester, find.text('Poner primero'));
      expect(c.card['revision'], 1);
      expect((c.card['favorites'] as List).first, 'Entre nubes');
      await _tap(tester, find.byTooltip('Opciones de Medianoche'));
      await _tap(tester, find.text('Quitar de favoritos'));
      await _tap(tester, find.text('Guardar perfil'));
      expect(c.card['favorites'], [
        'Un verano azul',
        'Entre nubes',
        'Luna creciente',
      ]);
      expect(c.card['favoriteIds'], [99000003, 99000001, 99000004]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'revoking metadata permission cancels an in-flight favorite search',
    (tester) async {
      final catalog = _Catalog();
      final c = await _profile(tester, catalog);
      await _tap(tester, find.byTooltip('Editar favoritos'));
      await _tap(tester, _key('profile-find-favorite'));
      final pending = catalog.pending['test'] = Completer<List<BannerMatch>>();
      await tester.enterText(_key('banner-search'), 'test');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(catalog.tokens['test']!.isCancelled, isFalse);
      catalog.online = false;
      catalog.signals.add(false);
      await tester.pumpAndSettle();
      expect(catalog.tokens['test']!.isCancelled, isTrue);
      expect(_key('banner-search'), findsNothing);
      pending.complete([PreviewCatalog.items.first]);
      await tester.pumpAndSettle();
      expect(_key('anime-99000001'), findsNothing);
      await _tap(tester, find.byType(CloseButton).last);
      expect(_key('profile-find-favorite'), findsNothing);
      expect(c.card['revision'], 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'editor links a catalog result to a favorite without changing other references',
    (tester) async {
      final catalog = _Catalog();
      final c = await _profile(tester, catalog, size: const Size(480, 810));
      await _tap(tester, find.text('Editar perfil'));
      final search = _key('profile-find-favorite');
      await tester.scrollUntilVisible(
        search,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(tester, search);
      await tester.enterText(_key('banner-search'), 'Neón');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await _tap(tester, _key('anime-99000006'));
      expect(c.card['favorites'], hasLength(4));
      final save = find.text('Guardar perfil');
      await tester.scrollUntilVisible(
        save,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await _tap(tester, save);
      expect(c.card['favoriteIds'], [
        99000001,
        99000002,
        99000003,
        99000004,
        99000006,
      ]);
      expect((c.card['favorites'] as List).last, 'Neón');
      expect(find.byType(ProfileEditor), findsNothing);
    },
  );

  testWidgets(
    'a visitor sees posters by ID, never local medals, library paths or title queries',
    (tester) async {
      final catalog = _Catalog();
      final c = await _profile(tester, catalog);
      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is PrizeFace,
        ),
        findsNWidgets(5),
      );
      final reads = catalog.libraryReads;
      await _tap(tester, find.text('Luna'));
      expect(_key('profile-change-cover'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is PrizeFace,
        ),
        findsNothing,
      );
      expect(catalog.libraryReads, reads);
      expect(catalog.lookups, isEmpty);
      expect(catalog.batches.last, {99000005, 99000006});
      expect(find.text('Neón'), findsOneWidget);
      expect(c.card['revision'], 1);
    },
  );

  testWidgets(
    'verified decorations come only from the friend lookup and disappear when the account unlinks',
    (tester) async {
      final calls = <String>[];
      final sync = MedalSync((owner, op, args) async {
        calls.add(op);
        expect(owner, 'account');
        expect(args['target'], 'BBBBBBBBBBBB');
        return {
          'status': 'ok',
          'pins': ['seed', 'lantern'],
        };
      }, local: previewMedals())..bind('account', allowed: false, card: true);
      final c = await _profile(tester, _Catalog(), sync: sync);
      expect(find.text('Logros verificados'), findsNothing);
      expect(calls, isEmpty);
      await _tap(tester, find.text('Luna'));
      expect(calls, ['friends']);
      expect(find.text('Logros verificados'), findsOneWidget);
      expect(find.text(Prize.seed.es), findsOneWidget);
      expect(find.text(Prize.lantern.es), findsOneWidget);
      expect(find.text(Prize.reel.es), findsNothing);
      await c.refresh();
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      sync.bind(null, allowed: false, card: false);
      await tester.pumpAndSettle();
      expect(find.text('Logros verificados'), findsNothing);
      expect(find.text(Prize.seed.es), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the profile button uses the synced inventory only when ready', (
    tester,
  ) async {
    final sync = MedalSync(
      (owner, op, args) async => {
        'status': 'ok',
        'book': <String, dynamic>{
          'counts': {'days': 1},
          'parts': <String, dynamic>{},
          'dates': {'premiere': 20261225},
          'sky': 'tide',
          'version': 1,
          'share': false,
          'pins': ['premiere'],
        },
      },
      local: previewMedals(),
    )..bind('account', allowed: true, card: true);
    await sync.idle;
    expect(sync.ready, isTrue);
    await _profile(tester, _Catalog(), sync: sync);
    expect(find.text('1/50'), findsOneWidget);
    expect(find.byTooltip('Ver mis logros verificados'), findsOneWidget);
    sync.bind('account', allowed: false, card: true);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Ver mis logros locales'), findsOneWidget);
    expect(find.text('1/50'), findsNothing);
  });

  for (final local in [true, false]) {
    testWidgets('the poster itself returns an exact anime link, local=$local', (
      tester,
    ) async {
      final catalog = _Catalog();
      addTearDown(catalog.signals.close);
      catalog.libraryRows.add((
        title: 'A local alias',
        releaseId: 99000002,
        package: 'test',
        url: '/info/44',
        cover: null,
      ));
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final route = showDialog<EriLink>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => Dialog(
          child: SizedBox(
            width: 410,
            height: 450,
            child: ProfileFavorites(
              titles: const ['Medianoche'],
              releases: const {'Medianoche': 99000002},
              catalog: catalog,
              es: true,
              edit: local ? () {} : null,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(catalog.libraryReads, local ? 1 : 0);
      expect(catalog.lookups, isEmpty);
      final poster = _key('profile-favorite-0');
      await tester.tapAt(tester.getTopLeft(poster) + const Offset(30, 25));
      await tester.pumpAndSettle();
      final link = await route;
      expect(link?.animeId, 99000002);
      expect(link?.kind, EriDestination.anime);
      expect(link is LocalFavoriteLink, local);
      expect(link!.shareUrl, isNot(contains('/info/44')));
      expect(link.episode, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (size, scale) in const [
    (Size(320, 568), 1.0),
    (Size(320, 568), 2.0),
    (Size(568, 320), 1.7),
    (Size(390, 844), 1.0),
    (Size(1280, 740), 1.0),
  ]) {
    testWidgets('the banner editor reflows at $size with scale $scale', (
      tester,
    ) async {
      final catalog = _Catalog();
      await _profile(tester, catalog, size: size, scale: scale, es: false);
      await _openStudio(tester);
      expect(find.text('Profile cover'), findsOneWidget);
      expect(find.text('Use cover'), findsOneWidget);
      await _tap(tester, find.byTooltip('Close cover editor'));
      expect(find.text('My profile'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
