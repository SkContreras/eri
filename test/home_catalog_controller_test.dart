import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/home_catalog_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class _CatalogSettings extends Fake implements Box<dynamic> {
  _CatalogSettings(this.catalog);
  final Map<String, Object?> catalog;
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => switch (key) {
    SettingKey.homeOnlineDiscovery => true,
    'sameeri.discovery.v3.rec.home.catalog.v1' => {
      'at': DateTime.now().millisecondsSinceEpoch,
      'data': catalog,
    },
    _ => defaultValue,
  };
}

void main() {
  final settings = _CatalogSettings({});
  setUpAll(() => JiruHubStorage.settings = settings);
  setUp(settings.catalog.clear);
  final data = (recent: <Map<dynamic, dynamic>>[{'id': 1}], trending: <Map<dynamic, dynamic>>[{'id': 2}],
    announced: <Map<dynamic, dynamic>>[{'id': 3}], stale: false);

  test('catalog separates published episodes from announcements, music and theatrical films', () {
    final now = DateTime.now();
    Map<String, Object?> row(int id, String status, {String format = 'TV',
        int? count, int? next, int days = -2, bool dated = true}) {
      final date = now.add(Duration(days: days));
      return {
        'id': id, 'title': {'romaji': 'Anime $id'}, 'isAdult': false,
        'status': status, 'format': format, 'episodes': count,
        if (next != null) 'nextAiringEpisode': {'episode': next},
        if (dated) 'startDate': {'year': date.year, 'month': date.month, 'day': date.day},
      };
    }
    settings.catalog.addAll({
      'recent': [
        row(1, 'FINISHED', count: 1),
        row(2, 'RELEASING', next: 2),
        row(3, 'RELEASING', count: 12, next: 1),
        row(4, 'NOT_YET_RELEASED', count: 12),
        row(5, 'FINISHED', count: 1, format: 'MUSIC'),
        row(6, 'FINISHED', count: 1, format: 'MOVIE'),
        row(7, 'FINISHED'),
        row(8, 'FINISHED', count: 1, days: 3),
      ],
      'announced': [row(4, 'NOT_YET_RELEASED', dated: false),
        row(9, 'NOT_YET_RELEASED', format: 'MOVIE', days: 15),
        row(10, 'CANCELLED'), row(1, 'FINISHED', count: 1)],
      'trending': [row(2, 'RELEASING', next: 2), row(11, 'RELEASING', next: 5)],
    });
    final result = AnimeDiscovery.cachedHomeCatalog()!;
    expect(result.recent.map((row) => row['id']), [1, 2]);
    expect(result.announced.map((row) => row['id']), [4, 9]);
    expect(result.trending.map((row) => row['id']), [11]);
  });

  testWidgets('cached catalog is visible before a slow refresh completes',(tester)async{
    final pending=Completer<HomeCatalogData?>();
    final cached=(recent:data.recent,trending:data.trending,announced:data.announced,stale:true);
    final controller=HomeCatalogController(readCached:()=>cached,
      load:({bool refresh=false})=>pending.future);
    controller.setEnabled(true);
    expect(controller.data,cached);
    expect(controller.loading,isTrue);
    pending.complete(data);
    await tester.pump();
    expect(controller.data,data);
    controller.setEnabled(false);
    expect(controller.data,isNull);
    controller.dispose();
  });

  testWidgets('manual refresh queued during loading runs once and publishes its data', (tester) async {
    final initial = Completer<HomeCatalogData?>();
    final manual = Completer<HomeCatalogData?>();
    final calls = <bool>[];
    final controller = HomeCatalogController(
      load: ({bool refresh = false}) {
        calls.add(refresh);
        return refresh ? manual.future : initial.future;
      },
    );
    controller.setEnabled(true);
    final first = controller.refresh();
    final second = controller.refresh();
    expect(calls, [false]);
    initial.complete(data);
    await tester.pump();
    expect(calls, [false, true]);
    expect(controller.data, data);
    expect(controller.loading, isTrue);
    final updated = (recent: <Map<dynamic, dynamic>>[{'id': 9}], trending: data.trending,
      announced: data.announced, stale: false);
    manual.complete(updated);
    await Future.wait([first, second]);
    expect(controller.data, updated);
    expect(controller.loading, isFalse);
    controller.dispose();
  });

  testWidgets('revoking permission cancels a queued manual refresh', (tester) async {
    final initial = Completer<HomeCatalogData?>();
    final calls = <bool>[];
    final controller = HomeCatalogController(
      load: ({bool refresh = false}) {
        calls.add(refresh);
        return initial.future;
      },
    );
    controller.setEnabled(true);
    final queued = controller.refresh();
    controller.setEnabled(false);
    await queued;
    initial.complete(data);
    await tester.pump();
    expect(calls, [false]);
    expect(controller.data, isNull);
    controller.dispose();
  });

  testWidgets('hidden tabs defer a retry and resume it only once', (tester) async {
    final requests = <bool>[];
    final controller = HomeCatalogController(load: ({bool refresh = false}) async {
      requests.add(refresh);
      return requests.length == 1 ? null : data;
    });
    addTearDown(controller.dispose);
    controller.setEnabled(true);
    await tester.pump();
    controller.setVisible(false);
    await tester.pump(const Duration(minutes: 3));
    expect(requests, [false]);
    controller.setVisible(true);
    controller.setVisible(true);
    await tester.pump();
    expect(requests, [false, true]);
    expect(controller.data, data);
    controller.setVisible(false);
    controller.setEnabled(false);
    controller.setVisible(true);
    await tester.pump(const Duration(minutes: 3));
    expect(requests, [false, true]);
    expect(controller.data, isNull);
  });

  testWidgets('hidden completion publishes the loaded catalog and defers refresh',
      (tester) async {
    final first = Completer<HomeCatalogData?>();
    final calls = <bool>[];
    final controller = HomeCatalogController(
      readCached: () => null,
      load: ({bool refresh = false}) {
        calls.add(refresh);
        return refresh ? Future.value(data) : first.future;
      },
    );
    addTearDown(controller.dispose);
    final states = <bool>[];
    controller.addListener(() => states.add(controller.loading));
    controller.setEnabled(true);
    final queued = controller.refresh();
    controller.setVisible(false);
    first.complete(data);
    await tester.pump();
    await queued;
    expect(controller.data, data);
    expect(states, [true, false]);
    expect(calls, [false]);
    controller.setVisible(true);
    controller.setVisible(true);
    await tester.pump();
    expect(calls, [false, true]);
    expect(states, [true, false, true, false]);
  });

  testWidgets('an empty failure retries without a rebuild and manual refresh bypasses the cache', (tester) async {
    final requests = <bool>[];
    final controller = HomeCatalogController(load: ({bool refresh = false}) async {
      requests.add(refresh);
      return requests.length == 1 ? null : data;
    });
    controller.setEnabled(true);
    await tester.pump();
    expect(controller.data, isNull);
    await tester.pump(const Duration(seconds: 29));
    expect(requests, [false]);
    await tester.pump(const Duration(seconds: 1));
    expect(controller.data, data);
    await controller.refresh();
    expect(requests, [false, true, true]);
    await tester.pump(const Duration(minutes: 59));
    expect(requests.length, 3);
    controller.dispose();
  });

  testWidgets('a failed refresh retains both rows until recovery', (tester) async {
    var count = 0;
    final controller = HomeCatalogController(load: ({bool refresh = false}) async {
      count++;
      if (count == 2) throw StateError('offline');
      return data;
    });
    controller.setEnabled(true);
    await tester.pump();
    await controller.refresh();
    expect(controller.data?.recent, data.recent);
    expect(controller.data?.trending, data.trending);
    expect(controller.data?.announced, data.announced);
    await tester.pump(const Duration(seconds: 30));
    expect(count, 3);
    controller.dispose();
  });

  testWidgets('stale disk data retries; revoking permission discards a late response', (tester) async {
    final pending = Completer<HomeCatalogData?>();
    var calls = 0;
    final controller = HomeCatalogController(load: ({bool refresh = false}) async {
      if (++calls > 1) return pending.future;
      return (recent: data.recent, trending: data.trending, announced: data.announced, stale: true);
    });
    controller.setEnabled(true);
    await tester.pump();
    expect(controller.data?.stale, isTrue);
    await tester.pump(const Duration(seconds: 30));
    await controller.refresh();
    expect(calls, 2);
    controller.setEnabled(false);
    pending.complete(data);
    await tester.pump(const Duration(hours: 1));
    expect(controller.data, isNull);
    expect(calls, 2);
    controller.dispose();
  });
}
