import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:jiruhub/theme/artwork_colors.dart';

export 'package:jiruhub/theme/artwork_colors.dart';

/// Local to Discover. Hover wins over keyboard focus; both restore the
/// default light on exit. Deferred notification avoids rebuilds during layout.
class DiscoverAmbientController extends ValueNotifier<DiscoverLight> {
  DiscoverAmbientController() : super(DiscoverArtworkColors.fallback);
  final _active = LinkedHashMap<Object, ({DiscoverLight light, bool hover, bool focus})>();
  bool _scheduled = false, _closed = false;
  DiscoverLight? _idle;

  // Use the first successful artwork color for this catalog session. Hover
  // and focus override it; a new query/category starts with the default.
  void seed(DiscoverLight light) {
    if (_closed || _idle != null) return;
    _idle = light;
    _publish();
  }

  void highlight(Object owner, DiscoverLight light, {required bool hover, required bool focus}) {
    if (_closed) return;
    _active.remove(owner);
    if (hover || focus) _active[owner] = (light: light, hover: hover, focus: focus);
    _publish();
  }

  void remove(Object owner) {
    if (_closed) return;
    if (_active.remove(owner) != null) _publish();
  }

  void reset() {
    if (_closed) return;
    _active.clear();
    _idle = null;
    _publish();
  }

  void _publish() {
    if (_closed || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (_closed) return;
      final rows = _active.values.toList().reversed;
      final hovered = rows.where((entry) => entry.hover).firstOrNull;
      final focused = rows.where((entry) => entry.focus).firstOrNull;
      value = (hovered ?? focused)?.light ?? _idle ?? DiscoverArtworkColors.fallback;
    });
  }

  @override
  void dispose() {
    _closed = true;
    _active.clear();
    super.dispose();
  }
}
