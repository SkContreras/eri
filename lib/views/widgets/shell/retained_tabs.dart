import 'package:flutter/material.dart' show TooltipVisibility;
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:jiruhub/services/thumbnail_reuse.dart';

/// Only visited, frequently used pages survive a tab change. Utility pages
/// (players, pickers, settings) still release their resources when left.
class RetainedTabs extends StatefulWidget {
  const RetainedTabs({
    super.key,
    required this.index,
    required this.child,
    required this.retain,
  });

  final int index;
  final Widget child;
  final Set<int> retain;

  @override
  State<RetainedTabs> createState() => _RetainedTabsState();
}

class _RetainedTabsState extends State<RetainedTabs> with WidgetsBindingObserver {
  final _visited = <int, Widget>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _visited[widget.index] = widget.child;
  }

  @override
  void didUpdateWidget(RetainedTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index && widget.retain.contains(oldWidget.index)) {
      ThumbnailReuse.of(PaintingBinding.instance.imageCache).beginSwitch();
    }
    _visited.removeWhere((i, _) => !widget.retain.contains(i));
    _visited[widget.index] = widget.child;
  }

  @override
  void didHaveMemoryPressure() {
    if (_visited.length > 1) {
      setState(() => _visited.removeWhere((i, _) => i != widget.index));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ThumbnailReuse.of(PaintingBinding.instance.imageCache).clear();
    super.dispose();
  }

  Widget _slot(int i, Widget page) {
    final selected = i == widget.index;
    return Offstage(
      key: ValueKey(i),
      offstage: !selected,
      child: TickerMode(
        enabled: selected,
        child: ExcludeFocus(
          excluding: !selected,
          child: HeroMode(
            enabled: selected,
            // A tooltip overlay outlives an offstage child if its reverse
            // animation is muted with the rest of the inactive tab.
            child: TooltipVisibility(
              visible: selected,
              child: RepaintBoundary(child: page),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [for (final entry in _visited.entries) _slot(entry.key, entry.value)],
  );
}

/// The list order is the MainController desktop index, not the rail order.
const desktopTabs = [
  '/', '/search', '/extension', '/extension_repo', '/settings',
  '/downloads', '/identify', '/favorites', '/music', '/news', '/community',
];

/// A push keeps the location of its original tab in the shell state.
/// Only the top route may own the full-size video surface.
bool musicLibraryVisible(GoRouter router) =>
    router.routerDelegate.currentConfiguration.matches.lastOrNull
        ?.matchedLocation == '/music';

Page<void> desktopTabPage(GoRouterState state, Widget child) {
  final index = desktopTabs.indexOf(state.uri.path);
  // go_router gives each imperative push its own key. Keep it so a filtered
  // library or a search opened from a detail can pop back to the exact tab.
  if (index < 0 || state.pageKey.value != state.uri.path) {
    return NoTransitionPage<void>(key: state.pageKey, child: child);
  }
  return NoTransitionPage<void>(
    key: const ValueKey('desktop-tabs'),
    child: RetainedTabs(index: index, retain: const {0, 1, 7, 8, 9}, child: child),
  );
}
