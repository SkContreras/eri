import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// A value snapshot avoids sorting/grouping when a parent passes a new list
/// (or freshly loaded model instances) with the same contents.
class HomeCollapsedRows<T> {
  List<Object?>? _snapshot;
  List<T> items = [];

  void update(
    List<T> rows, {
    required Object? Function(T) signature,
    required List<T> Function(List<T>) project,
    bool force = false,
  }) {
    if (!changed(rows, signature: signature, force: force)) return;
    items = project(rows);
  }

  bool changed(
    List<T> rows, {
    required Object? Function(T) signature,
    bool force = false,
  }) {
    final next = rows.map(signature).toList(growable: false);
    if (!force && listEquals(_snapshot, next)) return false;
    _snapshot = next;
    return true;
  }
}

/// Bindings and extension versions affect collapse independently of the rows.
mixin HomeCatalogRowsState<W extends StatefulWidget> on State<W> {
  StreamSubscription<BoxEvent>? _bindingChanges;

  void refreshRows({bool force = false});

  void _catalogChanged() {
    if (mounted) setState(() => refreshRows(force: true));
  }

  @override
  void initState() {
    super.initState();
    refreshRows();
    ExtensionUtils.runtimeChanges.addListener(_catalogChanged);
    // Isolated widget tests can render without initializing Hive storage.
    try {
      _bindingChanges = JiruHubStorage.settings
          .watch(key: UnifiedCatalogStore.bindingsKey)
          .listen((_) => _catalogChanged());
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant W oldWidget) {
    super.didUpdateWidget(oldWidget);
    refreshRows();
  }

  @override
  void dispose() {
    _bindingChanges?.cancel();
    ExtensionUtils.runtimeChanges.removeListener(_catalogChanged);
    super.dispose();
  }
}
