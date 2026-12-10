import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/binding_search_controller.dart';

typedef _Request = ({
  String query,
  int page,
  CancelToken token,
  Completer<List<String>> result,
});

void main() {
  late List<_Request> requests;
  late List<Object> errors;
  late int emptyPages;
  late BindingSearchController<String> controller;

  setUp(() {
    requests = [];
    errors = [];
    emptyPages = 0;
    controller = BindingSearchController<String>(
      initialQuery: 'A',
      loadPage: (query, page, token) {
        final result = Completer<List<String>>();
        requests.add((query: query, page: page, token: token, result: result));
        return result.future;
      },
      onEmpty: () => emptyPages++,
      onError: errors.add,
    );
  });

  tearDown(() => controller.dispose());

  test(
    'a replaced search cannot publish after the new search completes',
    () async {
      final first = controller.refresh('A');
      final second = controller.refresh('B');
      expect(requests.first.token.isCancelled, isTrue);
      requests[1].result.complete(['B1']);
      await second;
      requests.first.result.complete(['A1']);
      await first;
      expect(controller.query, 'B');
      expect(controller.items, ['B1']);
      expect(controller.isLoading, isFalse);
      expect(errors, isEmpty);
    },
  );

  test(
    'submit, mobile refresh and repeated scrolling share the active page',
    () async {
      final first = controller.refresh('A');
      final repeatedRefresh = controller.refresh('A');
      final repeatedLoad = controller.loadNext();
      expect(identical(first, repeatedRefresh), isTrue);
      expect(identical(first, repeatedLoad), isTrue);
      expect(requests, hasLength(1));
      requests.single.result.complete(['A1']);
      await first;
      final pageTwo = controller.loadNext();
      final repeatedPageTwo = controller.loadNext();
      expect(identical(pageTwo, repeatedPageTwo), isTrue);
      expect(requests.map((r) => r.page), [1, 2]);
      requests.last.result.complete(['A2']);
      await pageTwo;
      expect(controller.items, ['A1', 'A2']);
    },
  );

  test(
    'refresh cancels an older page without its error changing current loading',
    () async {
      final first = controller.refresh('A');
      requests.single.result.complete(['A1']);
      await first;
      final oldPage = controller.loadNext();
      final refreshed = controller.refresh('A');
      expect(requests[1].token.isCancelled, isTrue);
      expect(requests.map((r) => r.page), [1, 2, 1]);
      requests[1].result.completeError(StateError('old request failed'));
      await oldPage;
      expect(controller.isLoading, isTrue);
      expect(controller.items, isEmpty);
      expect(errors, isEmpty);
      requests.last.result.complete(['new A1']);
      await refreshed;
      expect(controller.items, ['new A1']);
    },
  );

  test(
    'a failed page can retry without skipping it or clearing existing rows',
    () async {
      final first = controller.refresh('A');
      requests.single.result.complete(['A1']);
      await first;
      final failed = controller.loadNext();
      requests.last.result.completeError(StateError('offline'));
      await failed;
      expect(errors, hasLength(1));
      expect(controller.items, ['A1']);
      expect(controller.isLoading, isFalse);
      final retry = controller.loadNext();
      expect(requests.map((r) => r.page), [1, 2, 2]);
      requests.last.result.complete(['A2']);
      await retry;
      expect(controller.items, ['A1', 'A2']);
    },
  );

  test('an empty page stops repeated requests until a refresh', () async {
    final first = controller.refresh('A');
    requests.single.result.complete([]);
    await first;
    await controller.loadNext();
    await controller.loadNext();
    expect(requests, hasLength(1));
    expect(emptyPages, 1);
    expect(controller.hasMore, isFalse);
    final refreshed = controller.refresh('A');
    requests.last.result.complete(['A1']);
    await refreshed;
    expect(controller.hasMore, isTrue);
  });

  test(
    'closing cancels HTTP work and prevents all completion callbacks',
    () async {
      var changes = 0;
      controller.addListener(() => changes++);
      final pending = controller.refresh('A');
      final active = requests.single;
      controller.dispose();
      expect(active.token.isCancelled, isTrue);
      final before = changes;
      active.result.complete([]);
      await pending;
      expect(changes, before);
      expect(emptyPages, 0);
      expect(errors, isEmpty);
    },
  );
}
