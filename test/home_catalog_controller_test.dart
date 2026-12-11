import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/home_catalog_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';

void main() {
  final data = (recent: <Map<dynamic, dynamic>>[{'id': 1}], trending: <Map<dynamic, dynamic>>[{'id': 2}], stale: false);

  testWidgets('cached catalog is visible before a slow refresh completes',(tester)async{
    final pending=Completer<HomeCatalogData?>();
    final cached=(recent:data.recent,trending:data.trending,stale:true);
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
    await tester.pump(const Duration(seconds: 30));
    expect(count, 3);
    controller.dispose();
  });

  testWidgets('stale disk data retries; revoking permission discards a late response', (tester) async {
    final pending = Completer<HomeCatalogData?>();
    var calls = 0;
    final controller = HomeCatalogController(load: ({bool refresh = false}) async {
      if (++calls > 1) return pending.future;
      return (recent: data.recent, trending: data.trending, stale: true);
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
