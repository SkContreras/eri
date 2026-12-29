import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';

Future<void> tick() => Future<void>.delayed(Duration.zero);

class _Source extends ExtensionService {
  _Source(String package) {
    extension = Extension(package: package, name: package, author: '',
      version: '1', lang: 'es', license: '', type: ExtensionType.bangumi,
      webSite: 'https://example.invalid');
  }
  final calls = <String>[];
  final pending = <Completer<List<ExtensionListItem>>>[];
  Future<List<ExtensionListItem>> _request(String call) {
    calls.add(call);
    final result = Completer<List<ExtensionListItem>>();
    pending.add(result);
    return result.future;
  }
  @override
  Future<List<ExtensionListItem>> latest(int page) => _request('latest:$page');
  @override
  Future<List<ExtensionListItem>> search(String kw, int page,
      {Map<String, List<String>>? filter}) => _request('$kw:$page');
}

void main() {
  test('an expired request cancels only its own transport and ignores late errors', () async {
    final parent = DiscoverCancellation();
    final pending = Completer<int>();
    late DiscoverCancellation child;
    await parent.run(() async {
      final slow = DiscoverCancellation.runWithTimeout(
        () {
          child = DiscoverCancellation.current!;
          return pending.future;
        },
        timeout: Duration.zero,
        isCurrent: () => true,
        label: 'slow',
      );
      await expectLater(slow, throwsA(isA<TimeoutException>()));
      expect(child.cancelled, isTrue);
      expect(parent.cancelled, isFalse);
      pending.completeError(StateError('late'));
      await tick();
      expect(await DiscoverCancellation.runWithTimeout(
        () async => 42,
        timeout: const Duration(seconds: 1),
        isCurrent: () => true,
        label: 'sibling',
      ), 42);
    });
    parent.cancel();
  });

  test('a child of a cancelled source never dispatches work', () async {
    final parent = DiscoverCancellation()..cancel();
    var calls = 0;
    final result = parent.run(() => DiscoverCancellation.runWithTimeout(
      () async => ++calls,
      timeout: const Duration(seconds: 1),
      isCurrent: () => true,
      label: 'obsolete',
    ));
    await expectLater(result, throwsA(isA<DiscoverCancelled>()));
    expect(calls, 0);
  });

  test('optional jobs leave capacity for foreground catalog requests', () async {
    final scheduler=DiscoverRequestScheduler(concurrency:3);
    final scope=DiscoverCancellation();
    final first=Completer<int>(),second=Completer<int>();
    var secondStarted=false;
    final a=scheduler.schedule(Object(),scope,()=>first.future,background:true);
    final b=scheduler.schedule(Object(),scope,(){
      secondStarted=true;return second.future;
    },background:true);
    expect(scheduler.activeCount,1);
    expect(secondStarted,isFalse);
    final visible=await Future.wait([
      scheduler.schedule(Object(),scope,()async=>3),
      scheduler.schedule(Object(),scope,()async=>4),
    ]);
    expect(visible,[3,4]);
    expect(secondStarted,isFalse);
    first.complete(1);
    expect(await a,1);
    await tick();
    expect(secondStarted,isTrue);
    second.complete(2);
    expect(await b,2);
    expect(scheduler.activeCount,0);
  });

  test('at most three operations run, even with many sources', () async {
    final scheduler = DiscoverRequestScheduler();
    final generation = DiscoverCancellation();
    final keys = List.generate(8, (_) => Object());
    final requests = List.generate(8, (_) => Completer<int>());
    final started = <int>[];
    final results = [
      for (var i = 0; i < keys.length; i++)
        scheduler.schedule(keys[i], generation, () {
          started.add(i);
          return requests[i].future;
        }),
    ];
    expect(started, [0, 1, 2]);
    expect(scheduler.activeCount, 3);
    expect(scheduler.queuedCount, 5);
    requests[1].complete(1);
    await tick();
    expect(started, [0, 1, 2, 3]);
    for (var i = 0; i < requests.length; i++) {
      if (!requests[i].isCompleted) requests[i].complete(i);
    }
    expect(await Future.wait(results), List.generate(8, (i) => i));
    expect(scheduler.activeCount, 0);
    expect(scheduler.queuedCount, 0);
  });

  test('cancelled work does not start and its occupied runtime stays locked', () async {
    final scheduler = DiscoverRequestScheduler(concurrency: 2);
    final old = DiscoverCancellation();
    final latest = DiscoverCancellation();
    final key = Object();
    final pending = Completer<int>();
    final started = <String>[];
    var transportCancelled = false;
    final first = scheduler.schedule(key, old, () {
      started.add('running');
      DiscoverCancellation.current!.onCancel((_) => transportCancelled = true);
      return pending.future;
    });
    final stale = scheduler.schedule(key, old, () async {
      started.add('stale queued');
      return 2;
    });
    final firstError = expectLater(first, throwsA(isA<DiscoverCancelled>()));
    final staleError = expectLater(stale, throwsA(isA<DiscoverCancelled>()));
    old.cancel();
    await Future.wait([firstError, staleError]);
    final next = scheduler.schedule(key, latest, () async {
      started.add('new');
      return 3;
    });
    expect(transportCancelled, isTrue);
    expect(started, ['running']);
    expect(scheduler.activeCount, 1);
    expect(scheduler.queuedCount, 1);
    pending.complete(1);
    expect(await next, 3);
    expect(started, ['running', 'new']);
  });

  testWidgets('operation timeout releases the caller but not the running slot', (tester) async {
    final scheduler = DiscoverRequestScheduler(concurrency: 1,
      operationTimeout: const Duration(seconds: 2),
      queueTimeout: const Duration(seconds: 10));
    final scope = DiscoverCancellation();
    final pending = Completer<int>();
    final key = Object();
    var transportCancelled = false;
    var secondStarted = false;
    final first = scheduler.schedule(key, scope, () {
      DiscoverCancellation.current!.onCancel((_) => transportCancelled = true);
      return pending.future;
    });
    final error = expectLater(first, throwsA(isA<TimeoutException>()));
    final second = scheduler.schedule(key, scope, () async {
      secondStarted = true;
      return 2;
    });
    await tester.pump(const Duration(seconds: 2));
    await error;
    expect(transportCancelled, isTrue);
    expect(scheduler.activeCount, 1);
    expect(secondStarted, isFalse);
    pending.complete(1);
    await tester.pump();
    expect(await second, 2);
    expect(scheduler.activeCount, 0);
  });

  testWidgets('queued work expires without starting behind a hung runtime', (tester) async {
    final scheduler = DiscoverRequestScheduler(concurrency: 1,
      operationTimeout: const Duration(seconds: 5),
      queueTimeout: const Duration(seconds: 1));
    final scope = DiscoverCancellation();
    final pending = Completer<int>();
    final first = scheduler.schedule(Object(), scope, () => pending.future);
    var started = false;
    final queued = scheduler.schedule(Object(), scope, () async {
      started = true;
      return 2;
    });
    final error = expectLater(queued, throwsA(isA<TimeoutException>()));
    await tester.pump(const Duration(seconds: 1));
    await error;
    expect(started, isFalse);
    expect(scheduler.queuedCount, 0);
    pending.complete(1);
    await tester.pump();
    expect(await first, 1);
  });

  test('serial runtime queue survives errors and skips cancelled operations', () async {
    final queue = ExtensionOperationQueue();
    final pending = Completer<int>();
    final calls = <String>[];
    final first = queue.run(() {
      calls.add('first');
      return pending.future;
    });
    final obsolete = DiscoverCancellation();
    final second = obsolete.run(() => queue.run(() async {
      calls.add('obsolete');
      return 2;
    }));
    final third = queue.run(() async {
      calls.add('third');
      return 3;
    });
    final fail = expectLater(first, throwsStateError);
    final cancelled = expectLater(second, throwsA(isA<DiscoverCancelled>()));
    obsolete.cancel();
    await tick();
    expect(calls, ['first']);
    pending.completeError(StateError('offline'));
    await fail;
    await cancelled;
    expect(await third, 3);
    expect(calls, ['first', 'third']);
  });

  test('rapid queries skip obsolete queued requests and preserve latest results', () async {
    final source = _Source('one');
    final controller = SearchPageController(adultPermission: () => false,
      permissionChanges: const Stream<void>.empty(), runtimes: () => [source],
      scheduler: DiscoverRequestScheduler());
    controller.onInit();
    controller.isPageOpen = true;
    controller.getRuntime();
    controller.search.value = 'a';
    await tick();
    controller.search.value = 'ab';
    await tick();
    controller.search.value = 'abc';
    await tick();
    expect(source.calls, ['latest:1']);
    source.pending.first.complete([]);
    await tick();
    expect(source.calls, ['latest:1', 'abc:1']);
    final item = ExtensionListItem(title: 'ABC', url: '/abc');
    source.pending.last.complete([item]);
    await tick();
    expect(controller.searchResultList.single.result, [item]);
    controller.onClose();
  });

  test('retry runs only failed sources and retains their previous pages', () async {
    final a = _Source('A'), b = _Source('B');
    final controller = SearchPageController(adultPermission: () => false,
      permissionChanges: const Stream<void>.empty(), runtimes: () => [a, b],
      scheduler: DiscoverRequestScheduler());
    controller.onInit();
    controller.getRuntime();
    final item = ExtensionListItem(title: 'A', url: '/a');
    a.pending.last.complete([item]);
    b.pending.last.completeError(StateError('offline'));
    await tick();
    expect(controller.searchResultList.last.error, isNotNull);
    final retry = controller.retryFailed();
    expect(a.calls, ['latest:1']);
    expect(b.calls, ['latest:1', 'latest:1']);
    b.pending.last.complete([item]);
    await retry;
    expect(controller.searchResultList.last.result, [item]);
    expect(controller.searchResultList.last.error, isNull);
    controller.onClose();
  });

  test('ready sources paginate and retry independently while another is pending', () async {
    final fast = _Source('fast'), slow = _Source('slow'), failed = _Source('failed');
    final c = SearchPageController(adultPermission: () => false,
      permissionChanges: const Stream<void>.empty(), runtimes: () => [fast, slow, failed],
      scheduler: DiscoverRequestScheduler());
    c.onInit();
    addTearDown(c.onClose);
    c.getRuntime();
    fast.pending.single.complete([ExtensionListItem(title: 'One', url: '/one')]);
    failed.pending.single.completeError(StateError('temporarily unavailable'));
    await tick();
    final more = c.loadMore();
    final retry = c.retryFailed();
    await c.loadMore();
    expect(fast.calls, ['latest:1', 'latest:2']);
    expect(failed.calls, ['latest:1', 'latest:1']);
    expect(slow.calls, ['latest:1']);
    fast.pending.last.complete([ExtensionListItem(title: 'Two', url: '/two')]);
    failed.pending.last.complete([]);
    await Future.wait([more, retry]);
    expect(c.searchResultList.first.result, hasLength(2));
    expect(c.searchResultList[1].completed, isFalse);
    slow.pending.single.complete([]);
    await tick();
  });

  test('reopening a recent search reuses the first page but explicit refresh fetches', () async {
    final source=_Source('cache');
    final controller=SearchPageController(adultPermission:()=>false,
      permissionChanges:const Stream<void>.empty(),runtimes:()=>[source],
      scheduler:DiscoverRequestScheduler());
    controller.onInit();
    controller.isPageOpen=true;
    controller.getRuntime();
    final item=ExtensionListItem(title:'Anime',url:'/anime');
    source.pending.single.complete([item]);
    await tick();
    controller.pause();
    controller.isPageOpen=true;
    controller.getRuntime();
    await tick();
    expect(source.calls,['latest:1']);
    expect(controller.searchResultList.single.result,[item]);
    controller.callRefresh();
    expect(source.calls,['latest:1','latest:1']);
    source.pending.last.complete([item]);
    await tick();
    controller.onClose();
  });

  test('leaving the page invalidates pending responses and forces refresh', () async {
    final source = _Source('source');
    final controller = SearchPageController(adultPermission: () => false,
      permissionChanges: const Stream<void>.empty(), runtimes: () => [source],
      scheduler: DiscoverRequestScheduler());
    controller.onInit();
    controller.isPageOpen = true;
    controller.getRuntime();
    final stale = controller.searchResultList.single;
    controller.pause();
    source.pending.single.complete([ExtensionListItem(title: 'Late', url: '/late')]);
    await tick();
    expect(stale.result, isNull);
    expect(controller.needRefresh, isTrue);
    expect(controller.isPageOpen, isFalse);
    controller.onClose();
  });
}
