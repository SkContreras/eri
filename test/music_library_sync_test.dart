import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/data/providers/anime_themes_account.dart';
import 'package:jiruhub/data/providers/anime_themes_browser.dart'
    show ThemesBrowserRateLimit;
import 'package:jiruhub/data/services/anime_themes_sync.dart';
import 'package:jiruhub/data/services/music_library.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/music_library_page.dart';

AnimeTheme track(int id, {bool nsfw = false}) => AnimeTheme(
  id: '$id',
  entryId: id,
  aniListId: null,
  slug: 'OP1',
  title: 'Track $id',
  audioUrl: 'https://a.animethemes.moe/track$id.ogg',
  nsfw: nsfw,
);

class _Server extends AnimeThemesAccountClient {
  final favoritesOnSite = <int>{2};
  final toggles = <int>[];
  bool loseResponse = false;
  bool expire = false;

  @override
  Future<String> signIn(
    String email,
    String password,
    CancelToken cancelToken,
  ) async => 'test-session';

  @override
  Future<AnimeThemesFavorites> favorites(
    String session,
    CancelToken cancelToken,
  ) async {
    if (expire) throw const AnimeThemesSessionExpired();
    final ids = {...favoritesOnSite};
    return AnimeThemesFavorites(
      (id: 40, name: 'Themes user'),
      ids,
      [for (final id in ids) track(id, nsfw: id == 3)],
    );
  }

  @override
  Future<bool> toggle(String session, int id, CancelToken cancelToken) async {
    toggles.add(id);
    final wasSaved = favoritesOnSite.remove(id);
    if (!wasSaved) favoritesOnSite.add(id);
    if (loseResponse) {
      throw const SocketException('The response was interrupted');
    }
    return !wasSaved;
  }
}

class _WebAccount implements AnimeThemesBrowser {
  final openings = <bool>[];
  final closings = <bool>[];
  final limits = <String?>[];
  int calls = 0;
  final remote = <int>{2};
  int? accountId = 40;
  int changes = 0;
  bool fail = false;

  @override
  Future<void> open({
    required bool interactive,
    required CancelToken cancel,
  }) async {
    openings.add(interactive);
  }

  @override
  Future<void> close({required bool forget}) async {
    closings.add(forget);
  }

  @override
  Future<Map<Object?, Object?>> request(
    String query,
    Map<String, Object?> variables,
  ) async {
    expectSync(query, isNot(contains('password')));
    expectSync(query, isNot(contains('login(')));
    expectSync(variables.keys.every((key) => key == 'id'), isTrue);
    calls++;
    if (limits.isNotEmpty) throw ThemesBrowserRateLimit(limits.removeAt(0));
    if (fail) {
      return {
        'errors': [
          {
            'extensions': {'code': 429},
          },
        ],
        'data': {'me': null},
      };
    }
    if (query.contains('toggleFavorite')) {
      changes++;
      final id = variables['id'] as int;
      final added = remote.add(id);
      if (!added) remote.remove(id);
      return {
        'data': {
          'toggleFavorite': added ? {'id': id} : null,
        },
      };
    }
    if (query.contains('logout')) {
      return {
        'data': {'logout': true},
      };
    }
    return {
      'data': {
        'me': accountId == null
            ? null
            : {
                'id': accountId,
                'name': 'Web account',
                'favorites': [
                  for (final id in remote)
                    {
                      'entry': {
                        'id': id,
                        'nsfw': false,
                        'spoiler': false,
                        'theme': {
                          'id': id,
                          'slug': 'OP1',
                          'type': 'OP',
                          'anime': {'slug': 'test'},
                        },
                        'videos': {
                          'nodes': [
                            {'link': 'https://v.animethemes.moe/track.webm'},
                          ],
                        },
                      },
                    },
                ],
              },
      },
    };
  }
}

class _DesktopController extends MainController {
  @override
  void onReady() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  late Directory directory;
  late Box<dynamic> settings;
  late MusicLibrary library;
  late _Server server;
  late AnimeThemesSync sync;

  List<int?> saved({bool nsfw = false}) =>
      library.themes(allowNsfw: nsfw).map((theme) => theme.entryId).toList();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('eri-music-test');
    settings = await Hive.openBox<dynamic>('music-test', path: directory.path);
    await settings.put(SettingKey.language, 'es');
    library = MusicLibrary(settings);
    server = _Server();
    sync = AnimeThemesSync(library, server, storage, () => true);
  });

  tearDown(() async {
    sync.dispose();
    await settings.close();
    await directory.delete(recursive: true);
  });

  test('web login allows only the official HTTPS site', () {
    expect(
      AnimeThemesBrowser.entryPage(interactive: true),
      'https://animethemes.moe/profile',
    );
    expect(
      AnimeThemesBrowser.entryPage(interactive: false),
      'https://animethemes.moe/',
    );
    expect(
      AnimeThemesBrowser.accepts(Uri.parse('https://animethemes.moe/')),
      isTrue,
    );
    for (final url in [
      'http://animethemes.moe',
      'https://user@animethemes.moe',
      'https://animethemes.moe.invalid',
      'https://animethemes.moe:8000',
      'file:///test',
    ]) {
      expect(AnimeThemesBrowser.accepts(Uri.parse(url)), isFalse);
    }
  });

  testWidgets('short HTTP limits keep the same login window open', (
    tester,
  ) async {
    final browser = _WebAccount()..limits.addAll(['1', null]);
    final client = AnimeThemesAccountClient(browser: browser);
    final request = CancelToken();
    final result = client.inBrowser(
      request,
      () => client.favorites(AnimeThemesBrowser.marker, request),
      interactive: true,
    );
    await tester.pump();
    expect(browser.calls, 1);
    await tester.pump(const Duration(seconds: 4));
    expect(browser.calls, 2);
    expect(browser.closings, isEmpty);
    await tester.pump(const Duration(seconds: 8));
    expect((await result).account.id, 40);
    expect(browser.calls, 4);
    expect(browser.openings, [true]);
    expect(browser.closings, [false]);
  });

  testWidgets('favorites stop after two retries or cancellation', (
    tester,
  ) async {
    final browser = _WebAccount()..limits.addAll([null, null, null, null]);
    final client = AnimeThemesAccountClient(browser: browser);
    final request = CancelToken();
    final limited = expectLater(
      client.favorites(AnimeThemesBrowser.marker, request),
      throwsA(ThemesFailure.rateLimit),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 8));
    await limited;
    expect(browser.calls, 3);
    final cancelled = expectLater(
      client.favorites(AnimeThemesBrowser.marker, request),
      throwsA(ThemesFailure.cancelled),
    );
    await tester.pump();
    request.cancel();
    await tester.pump();
    await cancelled;
    await tester.pump(const Duration(seconds: 4));
    expect(browser.calls, 4);
  });

  test(
    'a long Retry-After or a mutation never triggers an automatic retry',
    () async {
      final browser = _WebAccount()..limits.addAll(['90', '1', null]);
      final client = AnimeThemesAccountClient(browser: browser);
      final request = CancelToken();
      const marker = AnimeThemesBrowser.marker;
      await expectLater(
        client.favorites(marker, request),
        throwsA(ThemesFailure.rateLimit),
      );
      await expectLater(
        client.toggle(marker, 2, request),
        throwsA(ThemesFailure.rateLimit),
      );
      await expectLater(
        client.signOut(marker, request),
        throwsA(ThemesFailure.rateLimit),
      );
      expect(browser.calls, 3);
      expect(browser.changes, 0);
    },
  );

  test(
    'isolated web login, bidirectional changes, resume and disconnect',
    () async {
      final browser = _WebAccount();
      final client = AnimeThemesAccountClient(browser: browser);
      final web = AnimeThemesSync(library, client, storage, () => true);
      addTearDown(web.dispose);
      await library.setSaved(track(1), true);
      await web.connectBrowser();
      expect(web.account?.id, 40);
      expect(browser.remote, {1, 2});
      expect(saved(), unorderedEquals([1, 2]));
      final resumed = AnimeThemesSync(library, client, storage, () => true);
      addTearDown(resumed.dispose);
      browser.remote.add(3);
      await library.setSaved(track(1), false);
      await resumed.sync();
      expect(browser.remote, {2, 3});
      expect(saved(), unorderedEquals([2, 3]));
      expect(library.pending, isEmpty);
      await resumed.disconnect();
      expect(browser.openings, [true, false, false]);
      expect(browser.closings, [false, false, true]);
      expect(await storage.read(key: AnimeThemesSync.sessionKey), isNull);
    },
  );

  test(
    'web sync preserves favorites during errors and never writes to another account',
    () async {
      final browser = _WebAccount();
      final web = AnimeThemesSync(
        library,
        AnimeThemesAccountClient(browser: browser),
        storage,
        () => true,
      );
      addTearDown(web.dispose);
      await web.connectBrowser();
      await library.setSaved(track(3), true);
      browser.fail = true;
      await web.sync();
      expect(web.failed, isTrue);
      expect(web.account?.id, 40);
      expect(saved(), unorderedEquals([2, 3]));
      browser.fail = false;
      browser.accountId = 99;
      await web.sync();
      expect(web.account, isNull);
      expect(browser.changes, 0);
      expect(library.pending, {3: true});
      expect(saved(), unorderedEquals([2, 3]));
      expect(browser.closings, hasLength(3));
    },
  );

  test(
    'direct sign-in distinguishes HTTP limits and service failures',
    () async {
      final dio = Dio();
      final client = AnimeThemesAccountClient(dio: dio);
      addTearDown(dio.close);
      final statuses = [429, 503];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: statuses.removeAt(0),
                data: 'temporarily unavailable',
              ),
            );
          },
        ),
      );
      for (final failure in [ThemesFailure.rateLimit, ThemesFailure.service]) {
        await expectLater(
          client.signIn('test@example.invalid', 'test', CancelToken()),
          throwsA(failure),
        );
      }
      expect(statuses, isEmpty);
    },
  );

  test(
    'account requests use the official endpoint and its session cookie',
    () async {
      final dio = Dio();
      final client = AnimeThemesAccountClient(dio: dio);
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            expect(request.uri.toString(), 'https://graphql.animethemes.moe/');
            expect(request.followRedirects, isFalse);
            expect(request.maxRedirects, 0);
            expect(request.validateStatus(308), isFalse);
            final body = request.data as Map<Object?, Object?>;
            final query = body['query'] as String;
            final data = <String, Object?>{};
            final headers = Headers();
            if (query.contains('mutation Login')) {
              expect(request.headers[HttpHeaders.cookieHeader], isNull);
              data['login'] = {'id': 40};
              headers.add(
                HttpHeaders.setCookieHeader,
                'id=test-session; Secure; HttpOnly',
              );
            } else {
              expect(
                request.headers[HttpHeaders.cookieHeader],
                'id=test-session',
              );
              data['me'] = {
                'id': 40,
                'name': 'Themes user',
                'favorites': [
                  {
                    'entry': {
                      'id': 5085,
                      'nsfw': false,
                      'spoiler': false,
                      'theme': {
                        'id': 4457,
                        'slug': 'OP1',
                        'type': 'OP',
                        'anime': {'slug': 'chuunibyou_demo_koi_ga_shitai'},
                        'song': {
                          'title': {'romaji': 'Sparkling Daydream'},
                        },
                      },
                      'videos': {
                        'nodes': [
                          {
                            'audio': {
                              'link':
                                  'https://a.animethemes.moe/Chuunibyou-OP1.ogg',
                            },
                          },
                        ],
                      },
                    },
                  },
                  {
                    'entry': {'id': 5086, 'spoiler': true, 'nsfw': false},
                  },
                ],
              };
            }
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: HttpStatus.ok,
                headers: headers,
                data: {'data': data},
              ),
            );
          },
        ),
      );
      final request = CancelToken();
      final token = await client.signIn('user@example.com', 'test', request);
      final favorites = await client.favorites(token, request);
      expect(favorites.ids, {5085, 5086});
      expect(favorites.themes.single.entryId, 5085);
      expect(favorites.themes.single.playable, isTrue);
    },
  );

  test(
    'favorites persist before sign-in and sync additions and removals both ways',
    () async {
      await library.setSaved(track(1), true);
      expect(MusicLibrary(settings).contains(track(1)), isTrue);
      await sync.connect('user@example.com', 'test');
      expect(server.favoritesOnSite, {1, 2});
      expect(saved(), unorderedEquals([1, 2]));
      expect(library.pending, isEmpty);

      server.favoritesOnSite
        ..remove(2)
        ..add(3);
      await library.setSaved(track(1), false);
      await sync.sync();
      expect(server.favoritesOnSite, {3});
      expect(server.toggles, [1, 1]);
      expect(saved(), isEmpty);
      expect(saved(nsfw: true), [3]);
      expect(library.pending, isEmpty);
    },
  );

  test(
    'lost toggle response is reconciled without replaying a toggle',
    () async {
      await sync.connect('user@example.com', 'test');
      await library.setSaved(track(1), true);
      server.loseResponse = true;
      await sync.sync();
      expect(server.favoritesOnSite, {1, 2});
      expect(sync.failed, isTrue);
      expect(library.pending, {1: true});

      final restarted = AnimeThemesSync(library, server, storage, () => true);
      addTearDown(restarted.dispose);
      await restarted.sync();
      expect(server.toggles, [1]);
      expect(library.pending, isEmpty);

      server.expire = true;
      await restarted.sync();
      expect(restarted.account, isNull);
      expect(saved(), unorderedEquals([1, 2]));
      expect(await storage.read(key: AnimeThemesSync.sessionKey), isNull);
    },
  );
  testWidgets(
    'the desktop route shows the sidebar music icon and the library',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const channel = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      JiruHubStorage.settings = settings;
      await tester.runAsync(
        () => library.setSaved(
          const AnimeTheme(
            entryId: 4,
            id: '4',
            aniListId: 171018,
            title: 'Otonoke',
            slug: 'OP1',
            animeTitle: 'DAN DA DAN',
            animeYear: 2024,
            episodes: '1–12',
            artists: ['Creepy Nuts'],
            youtubeResourceUrl: 'https://youtu.be/Nw_XzGZ35As',
          ),
          true,
        ),
      );
      Get.put<MainController>(_DesktopController());
      Get.put(PaletteController());
      addTearDown(Get.reset);

      router.go('/music');
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: [I18nUtils.flutterI18nDelegate],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MusicLibraryPage), findsOneWidget);
      expect(find.byTooltip('Biblioteca de música'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('music-artwork-entry:4')),
        findsOneWidget,
      );
      expect(find.text('Conectar AnimeThemes'), findsOneWidget);
      final stage = find.byKey(const ValueKey('music-library-stage'));
      final queue = find.text('En cola');
      final dock = find.byKey(const ValueKey('music-library-toggle'));
      expect(
        tester.getCenter(queue).dx,
        greaterThan(tester.getRect(stage).right),
      );
      expect(
        tester.getCenter(dock).dy,
        greaterThan(tester.getRect(stage).bottom),
      );
      tester.view.physicalSize = const Size(620, 800);
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(queue).dy,
        greaterThan(tester.getRect(stage).bottom),
      );
      expect(tester.takeException(), isNull);
      tester.view.physicalSize = const Size(1400, 900);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Información'));
      await tester.pumpAndSettle();
      expect(find.text('DAN DA DAN'), findsOneWidget);
      final info = find.byKey(const ValueKey('music-track-details'));
      expect(
        find.descendant(of: info, matching: find.text('Creepy Nuts')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('music-transport-glass')),
          matching: find.text('Creepy Nuts'),
        ),
        findsOneWidget,
      );
      expect(find.text('2024'), findsOneWidget);
      final youtube = find.descendant(
        of: info,
        matching: find.text('Buscar en YouTube'),
      );
      await tester.scrollUntilVisible(
        youtube,
        100,
        scrollable: find.descendant(
          of: info,
          matching: find.byType(Scrollable),
        ),
      );
      expect(youtube, findsOneWidget);
      expect(
        find.descendant(
          of: info,
          matching: find.byIcon(Icons.smart_display_outlined),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('En cola'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('music-actions-entry:4')));
      await tester.pumpAndSettle();
      expect(find.text('Buscar en YouTube'), findsOneWidget);
      expect(find.text('Ver en YouTube'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      // T06. Imported metadata can be saved without a usable media URL.
      await tester.runAsync(() async {
        await library.setSaved(
          const AnimeTheme(
            entryId: 5,
            id: '5',
            aniListId: 1,
            title: 'Sin enlace',
            slug: 'OP1',
          ),
          true,
        );
        await settings.put(SettingKey.animeThemesEnabled, true);
      });
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(dock).onPressed, isNull);
      final stagePlay = find.byKey(const ValueKey('music-stage-play'));
      expect(tester.widget<IconButton>(stagePlay).onPressed, isNull);
      expect(
        find.text('Este tema no tiene una fuente de reproducción disponible.'),
        findsOneWidget,
      );
      expect(find.textContaining('Amplía el reproductor'), findsNothing);
      await tester.runAsync(() => library.setSaved(track(6), true));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(dock).onPressed, isNotNull);
      expect(tester.widget<IconButton>(stagePlay).onPressed, isNotNull);
      expect(find.textContaining('no tiene una fuente'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
