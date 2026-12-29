import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/data/providers/anilist_requests.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/views/dialogs/anilist_tracking_dialog.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart' as network;
import 'package:jiruhub/views/pages/tracking/anilist_more_page.dart';
import 'package:jiruhub/views/pages/tracking/anilist_tracking_page.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';

// Avoid starting an extension and the real metadata pipeline in this UI test.
class _TrackingDetail extends DetailPageController {
  _TrackingDetail() : super(package: 'sample', url: '/first');
  @override
  Future<void> refreshFavorite() async {}
}

class _CountingMap extends MapView<int, bool> {
  _CountingMap(super.map);
  int visits = 0;

  @override
  Iterable<MapEntry<int, bool>> get entries sync* {
    for (final item in super.entries) {
      visits++;
      yield item;
    }
  }
}

class _Settings extends Fake implements Box<dynamic> {
  final valuesByKey = <dynamic, dynamic>{};
  final writes = <dynamic>[];
  final events = StreamController<BoxEvent>.broadcast();

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      valuesByKey.containsKey(key) ? valuesByKey[key] : defaultValue;

  @override
  Future<void> put(dynamic key, dynamic value) async {
    valuesByKey[key] = value;
    writes.add(key);
    events.add(BoxEvent(key, value, false));
  }

  @override
  Future<void> putAll(Map<dynamic, dynamic> entries) async {
    valuesByKey.addAll(entries);
    writes.addAll(entries.keys);
    for (final entry in entries.entries) {
      events.add(BoxEvent(entry.key, entry.value, false));
    }
  }

  @override
  Stream<BoxEvent> watch({dynamic key}) =>
      events.stream.where((event) => key == null || key == event.key);

  void reset() {
    valuesByKey
      ..clear()
      ..addAll({
        SettingKey.aniListToken: 'token-A',
        SettingKey.aniListUserId: '42',
        SettingKey.language: 'en',
      });
    writes.clear();
  }
}

class _Request {
  _Request(this.options);
  final RequestOptions options;
  final result = Completer<ResponseBody>();
  bool cancelled = false;
  String get query => (options.data as Map)['query'] as String;

  void answer(Object data) {
    result.complete(
      ResponseBody.fromString(
        jsonEncode(data),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      ),
    );
  }
}

class _Adapter implements HttpClientAdapter {
  final requests = <_Request>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final request = _Request(options);
    requests.add(request);
    cancelFuture?.then((_) {
      if (request.result.isCompleted) return;
      request.cancelled = true;
      request.result.completeError(
        DioException(requestOptions: options, type: DioExceptionType.cancel),
      );
    });
    return request.result.future;
  }

  @override
  void close({bool force = false}) {}
}

Object _viewer(int id) => {
  'data': {
    'Viewer': {
      'id': id,
      'name': 'Viewer $id',
      'avatar': {'medium': ''},
      'statistics': {
        'anime': {'episodesWatched': 12},
        'manga': {'chaptersRead': 3},
      },
    },
  },
};

Object _collection({int current = 0, int completed = 0, int firstId = 1}) => {
  'data': {
    'MediaListCollection': {
      'lists': [
        for (final entry in {
          'CURRENT': current,
          'COMPLETED': completed,
        }.entries)
          {
            'status': entry.key,
            'entries': [
              for (var i = 0; i < entry.value; i++)
                {
                  'media': {
                    'id': i + firstId,
                    'title': {'userPreferred': '${entry.key} $i'},
                    'coverImage': {'large': ''},
                  },
                },
            ],
          },
      ],
    },
  },
};

Widget _app(Widget child, {Brightness brightness = Brightness.light}) =>
    fluent.FluentApp(
      theme: fluent.FluentThemeData(brightness: brightness),
      home: Material(child: child),
    );

Future<void> _pumpRequests(WidgetTester tester) async {
  // Dio schedules interceptor dispatch with event-queue futures, not only
  // microtasks. Advance the fake clock without settling the loading spinner.
  for (var turn = 0; turn < 8; turn++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

Future<void> _flushRequestEvents() async {
  for (var turn = 0; turn < 8; turn++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final settings = _Settings();
  late _Adapter adapter;

  setUpAll(() {
    Get.testMode = true;
    JiruHubStorage.settings = settings;
    network.dio = Dio()..transformer = SyncTransformer();
  });
  setUp(() {
    settings.reset();
    adapter = _Adapter();
    network.dio.httpClientAdapter = adapter;
  });
  tearDown(() {
    Get.reset();
  });
  tearDownAll(() async {
    network.dio.close(force: true);
    await settings.events.close();
  });

  test('invalid token without a mounted page preserves the transport error', () async {
    final result = AniListProvider.postRequest(queryString: 'query { Viewer { id } }');
    final expected = expectLater(result, throwsA(isA<DioException>()));
    await _flushRequestEvents();
    adapter.requests.single.result.complete(
      ResponseBody.fromString('Invalid token', 400),
    );
    await expected;
    expect(Get.isRegistered<TrackingPageController>(), isFalse);
  });

  test(
    'accepts an authorization URL and validates the account before storing it',
    () async {
      final controller = TrackingPageController();
      final login = controller.connectAniList(
        'https://example.org/callback#token_type=Bearer&access_token=one.two.three&expires_in=3600',
      );
      await _flushRequestEvents();
      expect(settings.get(SettingKey.aniListToken), 'token-A');
      expect(adapter.requests.single.query, contains('Viewer'));
      expect(
        adapter.requests.single.options.headers['Authorization'],
        'Bearer one.two.three',
      );
      adapter.requests.single.answer(_viewer(99));
      await login;
      expect(settings.get(SettingKey.aniListToken), 'one.two.three');
      expect(settings.get(SettingKey.aniListUserId), '99');
      expect(controller.anilistIsLogin.value, isTrue);
      expect(
        TrackingPageController.accessTokenFrom(
          'https://example.org/#error=access_denied',
        ),
        isNull,
      );
    },
  );

  for (final mode in ['save', 'different entry', 'changed user', 'changed season']) {
    testWidgets('season progress validates the displayed release before $mode', (tester) async {
      OfficialInstallment release(int id) => OfficialInstallment(
        id: id, title: 'Series $id', aliases: ['Series $id'], format: 'TV',
        count: 12, date: id == 77 ? '2024-04-01' : '2025-04-01',
        finished: true, prequels: id == 77 ? {} : {77},
        sequels: id == 77 ? {78} : {}, related: {},
      );
      final first = release(77);
      final detail = _TrackingDetail()
        ..aniListID.value = '77'
        ..officialStructure.value = OfficialAnimeStructure.build(first, [first, release(78)]);
      addTearDown(detail.onClose);
      await detail.selectRelease(78);
      await tester.pumpWidget(_app(AnilistTrackingDialog(
        controller: detail,
        anilistType: AnilistType.anime,
        mediaId: detail.trackingMediaId,
      )));
      await _pumpRequests(tester);
      expect(adapter.requests.single.query, contains('Media(id: 78)'));
      expect(find.text('anilist.unbind'), findsNothing);
      final confirm = find.byType(PlatformFilledButton);
      expect(tester.widget<PlatformFilledButton>(confirm).onPressed, isNull);
      if (mode == 'changed user') {
        await settings.put(SettingKey.aniListToken, 'token-B');
        await settings.put(SettingKey.aniListUserId, '43');
      }
      if (mode == 'changed season') await detail.selectRelease(77);
      adapter.requests.single.answer({
        'data': {
          'Media': {
            'id': 78,
            'episodes': 12,
            'mediaListEntry': {
              'mediaId': mode == 'different entry' ? 77 : 78,
              'status': 'CURRENT', 'progress': 4, 'score': 8, 'private': true,
            },
          },
        },
      });
      await _pumpRequests(tester);
      final button = tester.widget<PlatformFilledButton>(confirm);
      if (mode == 'save') {
        expect(button.onPressed, isNotNull);
        button.onPressed!();
        button.onPressed!();
        await _pumpRequests(tester);
        expect(adapter.requests, hasLength(2));
        final mutation = adapter.requests.last.query;
        expect(mutation, contains('SaveMediaListEntry'));
        expect(mutation, contains('mediaId:78'));
        expect(mutation, contains('progress:4'));
        expect(mutation, isNot(contains('private:false')));
        adapter.requests.last.answer({'data': {'SaveMediaListEntry': {'id': 52}}});
        await _pumpRequests(tester);
      } else {
        expect(button.onPressed, isNull);
        expect(find.text('anilist.progress-load-error'), findsOneWidget);
        expect(adapter.requests, hasLength(1));
      }
      expect(detail.aniListID.value, '77');
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }

  test('a rejected save stays queued without blocking another title', () async {
    final sync = AniListLibrarySync();
    await settings.put(AniListLibrarySync.pendingKey, {
      '42': {7: true, 8: true},
      '99': {10: true},
    });
    final update = expectLater(sync.refresh(), throwsA(
      isA<AniListChangesPending>().having((e) => e.mediaIds, 'IDs', [7]),
    ));
    for (final id in [7, 8]) {
      await _flushRequestEvents();
      expect(adapter.requests.last.options.data['variables'], {'mediaId': id});
      adapter.requests.last.answer({
        'data': {'Media': {'id': id, 'mediaListEntry': null}},
      });
      await _flushRequestEvents();
      expect(adapter.requests.last.query, contains('SaveMediaListEntry'));
      adapter.requests.last.answer(id == 7
        ? {'errors': [{'status': 403}]}
        : {'data': {'SaveMediaListEntry': {'id': 88}}});
    }
    await _flushRequestEvents();
    expect(adapter.requests.last.query, contains('MediaListCollection'));
    adapter.requests.last.answer(_collection(current: 1, firstId: 8));
    await update;
    expect(sync.entries.single.id, 8);
    expect(settings.get(AniListLibrarySync.pendingKey), {
      '42': {7: true},
      '99': {10: true},
    });
  });

  test('twenty rejected items rotate behind unattempted work', () async {
    final sync = AniListLibrarySync();
    await settings.put(AniListLibrarySync.pendingKey, {
      '42': {for (var i = 1; i <= 21; i++) i: false},
    });
    final result = expectLater(sync.refresh(), throwsA(isA<AniListChangesPending>()));
    for (var i = 1; i <= 20; i++) {
      await _flushRequestEvents();
      expect(adapter.requests.last.options.data['variables'], {'mediaId': i});
      adapter.requests.last.answer({'errors': [{'status': 404}]});
    }
    await _flushRequestEvents();
    adapter.requests.last.answer(_collection());
    await result;
    final queued = settings.get(AniListLibrarySync.pendingKey)['42'] as Map;
    expect(queued.keys, [21, for (var i = 1; i <= 20; i++) i]);
  });

  test('a rate limit stops the batch and leaves the queue intact', () async {
    final sync = AniListLibrarySync();
    addTearDown(() => TrailerProviderBackoff.shared.clearForTesting(
      PreviewDiagnosticProvider.anilist,
    ));
    final edits = {'42': {7: false, 8: true}};
    await settings.put(AniListLibrarySync.pendingKey, edits);
    final result = expectLater(sync.refresh(), throwsStateError);
    await _flushRequestEvents();
    adapter.requests.single.answer({'errors': [{'status': 429}]});
    await result;
    await expectLater(sync.refresh(), throwsA(isA<AniListRateLimited>()));
    expect(adapter.requests, hasLength(1));
    expect(settings.get(AniListLibrarySync.pendingKey), edits);
  });

  test('account edits and known IDs are indexed once and invalidated by writes', () async {
    final sync = AniListLibrarySync();
    final edits = _CountingMap({for (var i = 1; i <= 100; i++) i: true});
    await settings.put(AniListLibrarySync.pendingKey, {'42': edits});
    await settings.put(AniListLibrarySync.knownKey, {'42': [101]});
    for (var i = 1; i <= 1000; i++) {
      expect(sync.isSaved(i, locally: true), i != 101);
    }
    expect(edits.visits, 100);
    await settings.put(AniListLibrarySync.pendingKey, {'42': {1: false}});
    await settings.put(AniListLibrarySync.knownKey, {'42': [102]});
    expect(sync.isSaved(1, locally: true), isFalse);
    expect(sync.isSaved(101, locally: true), isTrue);
    expect(sync.isSaved(102, locally: true), isFalse);
  });

  test(
    'a favorite creates a Planning entry and refreshes only its account mirror',
    () async {
      final sync = AniListLibrarySync();
      final update = sync.addFavorite(14741);
      await _flushRequestEvents();
      expect(adapter.requests.single.query, contains('mediaListEntry'));
      expect(adapter.requests.single.options.data['variables'], {
        'mediaId': 14741,
      });
      adapter.requests.single.answer({
        'data': {
          'Media': {'id': 14741, 'mediaListEntry': null},
        },
      });
      await _flushRequestEvents();
      expect(adapter.requests.last.query, contains('status: PLANNING'));
      adapter.requests.last.answer({
        'data': {
          'SaveMediaListEntry': {'id': 445},
        },
      });
      await _flushRequestEvents();
      expect(adapter.requests.last.query, contains('MediaListCollection'));
      adapter.requests.last.answer(_collection(current: 1, firstId: 14741));
      await update;
      expect(sync.entries.single.title, 'CURRENT 0');
      expect(sync.entries.single.status, 'CURRENT');
      expect(settings.get(AniListLibrarySync.pendingKey), isEmpty);

      await settings.putAll({
        SettingKey.aniListToken: 'token-B',
        SettingKey.aniListUserId: '99',
      });
      expect(sync.entries, isEmpty);
    },
  );

  test(
    'an existing AniList status is preserved when favoriting locally',
    () async {
      final sync = AniListLibrarySync();
      final update = sync.addFavorite(14741);
      await _flushRequestEvents();
      adapter.requests.single.answer({
        'data': {
          'Media': {
            'id': 14741,
            'mediaListEntry': {'id': 78},
          },
        },
      });
      await _flushRequestEvents();
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.last.query, contains('MediaListCollection'));
      adapter.requests.last.answer(_collection(completed: 1, firstId: 14741));
      await update;
      expect(sync.entries.single.status, 'COMPLETED');
      expect(
        adapter.requests.any((req) => req.query.contains('SaveMediaListEntry')),
        isFalse,
      );
    },
  );

  test(
    'AniList deletions hide linked favorites and are not uploaded again',
    () async {
      final sync = AniListLibrarySync();
      final initial = sync.refresh();
      await _flushRequestEvents();
      adapter.requests.last.answer(_collection(current: 1));
      await initial;
      expect(sync.isSaved(1, locally: false), isTrue);

      final remoteRemoval = sync.syncLocalFavorites([1]);
      await _flushRequestEvents();
      expect(adapter.requests.last.query, contains('MediaListCollection'));
      adapter.requests.last.answer(_collection());
      await remoteRemoval;
      expect(sync.isSaved(1, locally: true), isFalse);

      final nextRefresh = sync.syncLocalFavorites([1]);
      await _flushRequestEvents();
      expect(adapter.requests, hasLength(3));
      expect(adapter.requests.last.query, contains('MediaListCollection'));
      adapter.requests.last.answer(_collection(completed: 1));
      await nextRefresh;
      expect(sync.isSaved(1, locally: true), isTrue);
      expect(sync.entries.single.status, 'COMPLETED');
    },
  );

  test(
    'removing in ERI deletes the AniList list entry by its entry ID',
    () async {
      final sync = AniListLibrarySync();
      final revision = AniListProvider.collectionChanges.value;
      final edit = sync.setSaved(14741, false);
      await _flushRequestEvents();
      adapter.requests.single.answer({
        'data': {
          'Media': {
            'id': 14741,
            'mediaListEntry': {'id': 93},
          },
        },
      });
      await _flushRequestEvents();
      expect(adapter.requests.last.query, contains('DeleteMediaListEntry'));
      expect(adapter.requests.last.options.data['variables'], {'id': 93});
      adapter.requests.last.answer({
        'data': {
          'DeleteMediaListEntry': {'deleted': true},
        },
      });
      await _flushRequestEvents();
      adapter.requests.last.answer(_collection());
      await edit;
      expect(AniListProvider.collectionChanges.value, revision + 1);
      expect(settings.get(AniListLibrarySync.pendingKey), isEmpty);
      expect(sync.isSaved(14741, locally: true), isFalse);
    },
  );

  testWidgets(
    'tracking rebuilds share data and a saved edit invalidates once',
    (tester) async {
      await tester.pumpWidget(
        _app(AniListTrackingPage(key: const ValueKey('tracking'))),
      );
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(1));
      final state = tester.state(find.byType(AniListTrackingPage));
      await tester.pumpWidget(
        _app(
          AniListTrackingPage(key: const ValueKey('tracking')),
          brightness: Brightness.dark,
        ),
      );
      await _pumpRequests(tester);
      expect(tester.state(find.byType(AniListTrackingPage)), same(state));
      expect(adapter.requests, hasLength(1));

      final saved = AniListProvider.editList(
        status: AnilistMediaListStatus.planning,
        mediaId: '7',
      );
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(2));
      adapter.requests[1].answer({
        'data': {
          'SaveMediaListEntry': {'id': 7},
        },
      });
      await _pumpRequests(tester);
      await saved;
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(3));
      expect(adapter.requests.first.cancelled, isTrue);
      expect(adapter.requests.last.query, contains('Viewer'));

      await tester.pumpWidget(const SizedBox());
      await _pumpRequests(tester);
      expect(adapter.requests.last.cancelled, isTrue);
      AniListProvider.collectionChanges.value++;
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changing an authenticated token replaces work and logout cancels it',
    (tester) async {
      await tester.pumpWidget(
        _app(AniListTrackingPage(key: const ValueKey('tracking'))),
      );
      await _pumpRequests(tester);
      await settings.put(SettingKey.aniListToken, 'token-B');
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.first.cancelled, isTrue);
      expect(
        adapter.requests.last.options.headers['Authorization'],
        'Bearer token-B',
      );
      Get.find<TrackingPageController>().logoutAniList();
      await _pumpRequests(tester);
      expect(adapter.requests.last.cancelled, isTrue);
      expect(adapter.requests, hasLength(2));
      await tester.pumpWidget(const SizedBox());
      await _pumpRequests(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'large desktop collections build visible cards and retain spacing',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _app(const AnilistMorePage(anilistType: AnilistType.anime)),
      );
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(1));
      adapter.requests.single.answer(_collection(current: 1000, completed: 3));
      await tester.pumpAndSettle();
      final cards = find.byType(GridItemTile);
      expect(cards.evaluate().length, greaterThan(4));
      expect(cards.evaluate().length, lessThan(60));
      expect(tester.widget<GridItemTile>(cards.first).title, 'CURRENT 0');
      final first = tester.getRect(cards.at(0));
      final second = tester.getRect(cards.at(1));
      final secondRow = tester.getRect(cards.at(4));
      expect(first.left, 30);
      expect(first.width, closeTo(173, .01));
      expect(first.height, closeTo(173 / .6, .01));
      expect(second.left - first.right, closeTo(16, .01));
      expect(secondRow.top - first.bottom, closeTo(16, .01));
      final tabs = find.byType(fluent.ToggleButton);
      final headerBottom = tabs
          .evaluate()
          .map(
            (element) => tester.getBottomLeft(find.byWidget(element.widget)).dy,
          )
          .reduce((a, b) => a > b ? a : b);
      expect(first.top - headerBottom, closeTo(20, .01));

      await tester.tap(tabs.at(1));
      await tester.pumpAndSettle();
      expect(adapter.requests, hasLength(1));
      expect(
        tester.widget<GridItemTile>(find.byType(GridItemTile).first).title,
        'COMPLETED 0',
      );

      AniListProvider.collectionChanges.value++;
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(2));
      Get.find<TrackingPageController>().logoutAniList();
      await _pumpRequests(tester);
      expect(adapter.requests.last.cancelled, isTrue);
      expect(find.byType(GridItemTile), findsNothing);
      expect(adapter.requests, hasLength(2));
      await tester.pumpWidget(const SizedBox());
      await _pumpRequests(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a changed account hides the previous collection while loading the viewer',
    (tester) async {
      await tester.pumpWidget(
        _app(const AnilistMorePage(anilistType: AnilistType.anime)),
      );
      await _pumpRequests(tester);
      adapter.requests.single.answer(_collection(current: 1));
      await tester.pumpAndSettle();
      expect(find.byType(GridItemTile), findsOneWidget);

      await Get.find<TrackingPageController>().updateAniListToken('token-B');
      await _pumpRequests(tester);
      expect(adapter.requests.last.query, contains('Viewer'));
      expect(find.byType(GridItemTile), findsNothing);
      adapter.requests.last.answer(_viewer(99));
      await _pumpRequests(tester);
      adapter.requests.last.answer(_collection(current: 2, firstId: 100));
      await tester.pumpAndSettle();
      expect(find.byType(GridItemTile), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a new account resolves its viewer before opening a saved collection',
    (tester) async {
      final controller = Get.put(TrackingPageController());
      await controller.updateAniListToken('token-B');
      expect(settings.get(SettingKey.aniListUserId), '');
      await tester.pumpWidget(
        _app(const AnilistMorePage(anilistType: AnilistType.anime)),
      );
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.query, contains('Viewer'));
      expect(
        adapter.requests.single.options.headers['Authorization'],
        'Bearer token-B',
      );
      adapter.requests.single.answer(_viewer(99));
      await _pumpRequests(tester);
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.last.query, contains('userId: 99'));
      adapter.requests.last.answer(_collection());
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await _pumpRequests(tester);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'a stale viewer response cannot overwrite the new session user ID',
    () async {
      final result = AniListProvider.getuserData();
      await _flushRequestEvents();
      expect(adapter.requests, hasLength(1));
      await settings.put(SettingKey.aniListToken, 'token-B');
      final rejected = expectLater(result, throwsStateError);
      adapter.requests.single.answer(_viewer(999));
      await rejected;
      expect(settings.get(SettingKey.aniListUserId), '42');
      expect(settings.writes, isNot(contains(SettingKey.aniListUserId)));
    },
  );

  test('collections use the newly saved viewer ID in their request', () async {
    final controller = TrackingPageController();
    final result = controller.initAnilistData();
    await _flushRequestEvents();
    adapter.requests.single.answer(_viewer(99));
    await _flushRequestEvents();
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests[1].query, contains('userId: 99'));
    adapter.requests[1].answer(_collection());
    await _flushRequestEvents();
    expect(adapter.requests, hasLength(3));
    expect(adapter.requests[2].query, contains('userId: 99'));
    adapter.requests[2].answer(_collection());
    expect((await result)['userData']['User'], 'Viewer 99');
  });
}
