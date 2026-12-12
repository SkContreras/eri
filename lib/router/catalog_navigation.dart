import 'dart:async';

import 'package:go_router/go_router.dart';

/// A sidebar go() replaces the route stack. In go_router 12 this can remove
/// a pushed page without completing its pop future. Retained tabs await this
/// operation to unlock their next tap, including the catalog's own guard.
Future<void> pushCatalogPage(
  GoRouter router,
  String location, {
  Object? extra,
}) async {
  final delegate = router.routerDelegate;
  final depth = delegate.currentConfiguration.matches.length;
  final removed = Completer<void>();
  ImperativeRouteMatch? pushed;

  void onChange() {
    if (removed.isCompleted) return;
    final stack = delegate.currentConfiguration.matches;
    final entry = stack.length > depth ? stack[depth] : null;
    // Another detail above this one must not unlock its caller. A refresh
    // may recreate the match while retaining the same push completer.
    if (entry is ImperativeRouteMatch &&
        (pushed == null || identical(entry.completer, pushed!.completer))) {
      pushed = entry;
    } else {
      removed.complete();
    }
  }

  delegate.addListener(onChange);
  try {
    await Future.any<void>([
      router.push<void>(location, extra: extra),
      removed.future,
    ]);
  } finally {
    delegate.removeListener(onChange);
  }
}
