import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

/// Reuse the already painted poster strips during vertical motion on Windows.
/// Keep the hero, videos, navigation and other pages live.
class HomeScrollCache extends StatefulWidget {
  const HomeScrollCache({super.key, required this.child});

  final Widget child;

  static Widget rail(BuildContext context, Size size, Widget child) {
    final scope = context.dependOnInheritedWidgetOfExactType<_RailCacheScope>();
    if (scope == null) return child;
    final physical = size * MediaQuery.devicePixelRatioOf(context);
    // Bound each temporary image to ~4 MiB at 32 bpp, even at high DPI.
    final fits =
        physical.isFinite &&
        !physical.isEmpty &&
        physical.width <= 4096 &&
        physical.width.ceil() * physical.height.ceil() <= 1048576;
    // Keep the same ListView element and its horizontal offset on DPI changes.
    return SnapshotWidget(
      controller: fits ? scope.controller : scope.live,
      mode: SnapshotMode.permissive,
      autoresize: true,
      child: child,
    );
  }

  @override
  State<HomeScrollCache> createState() => _HomeScrollCacheState();
}

class _HomeScrollCacheState extends State<HomeScrollCache> {
  final _controller = SnapshotController();
  final _live = SnapshotController();
  Timer? _idle;

  void _resume() {
    _idle?.cancel();
    _idle = null;
    _controller.allowSnapshotting = false;
  }

  bool _onScroll(ScrollNotification event) {
    if (event.metrics.axis == Axis.horizontal) {
      if (event is ScrollStartNotification ||
          event is ScrollUpdateNotification) {
        _resume();
      }
    } else if (event.depth == 0 &&
        event is ScrollUpdateNotification &&
        (event.scrollDelta ?? 0) != 0) {
      // A mouse wheel can send start/update/end in the same frame. Only
      // capture on sustained movement and release after the last wheel tick.
      if (_idle != null) _controller.allowSnapshotting = true;
      _idle?.cancel();
      _idle = Timer(const Duration(milliseconds: 120), _resume);
    }
    return false;
  }

  @override
  void dispose() {
    _idle?.cancel();
    _controller.dispose();
    _live.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows) return widget.child;
    return _RailCacheScope(
      controller: _controller,
      live: _live,
      child: Listener(
        onPointerDown: (_) => _resume(),
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: widget.child,
        ),
      ),
    );
  }
}

class _RailCacheScope extends InheritedWidget {
  const _RailCacheScope({
    required this.controller,
    required this.live,
    required super.child,
  });

  final SnapshotController controller, live;

  @override
  bool updateShouldNotify(_RailCacheScope oldWidget) =>
      controller != oldWidget.controller || live != oldWidget.live;
}
