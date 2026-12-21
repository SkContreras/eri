import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum TvDirection { left, right, up, down }

TvDirection? tvDirection(KeyEvent event) {
  if (event is KeyUpEvent) return null;
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.arrowLeft) return TvDirection.left;
  if (key == LogicalKeyboardKey.arrowRight) return TvDirection.right;
  if (key == LogicalKeyboardKey.arrowUp) return TvDirection.up;
  if (key == LogicalKeyboardKey.arrowDown) return TvDirection.down;
  return null;
}

/// Keep the entire button in view in both a shelf and its vertical parent.
/// Jump only when clipped. Queued animations fall behind held remote keys.
void tvReveal(BuildContext context) {
  if (!context.mounted) return;
  for (final policy in const [
    ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
  ]) {
    Scrollable.ensureVisible(context, alignmentPolicy: policy);
  }
}

typedef TvMove = bool Function(
  TvPadState pad,
  int row,
  int column,
  TvDirection direction,
);

/// A local arrow map. Only mounted cells register, so a series with thousands
/// of episodes costs as much as the visible list plus its scroll cache.
class TvPad extends StatefulWidget {
  const TvPad({
    super.key,
    required this.child,
    this.onTop,
    this.onMove,
    this.page,
  });

  final Widget child;
  final VoidCallback? onTop;
  final TvMove? onMove;
  final int? page;

  static TvPadState? of(BuildContext context) =>
      context.findAncestorStateOfType<TvPadState>();

  @override
  State<TvPad> createState() => TvPadState();
}

class TvPadState extends State<TvPad> {
  final _cells = <_TvCellState>{};
  final _history = <int?, _TvCellState>{};
  _TvCellState? get _last => _history[widget.page];
  _TvCellState? _from, _to;
  bool Function()? _waiting;
  bool _scheduled = false;

  @override
  void didUpdateWidget(TvPad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page) {
      _waiting = null;
      _from = _to = null;
    }
  }

  void _remember(_TvCellState cell) {
    _history[widget.page] = cell;
    _waiting = null;
  }

  (int, int)? get focused {
    final cell = _last;
    if (cell == null || !cell.region.hasFocus) return null;
    return (cell.row, cell.column);
  }

  void _register(_TvCellState cell) {
    _cells.add(cell);
    if (_waiting == null || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final active = _waiting;
      if (active == null) return;
      if (active()) {
        enter(whenReady: active);
      } else {
        _waiting = null;
      }
    });
  }

  void _unregister(_TvCellState cell) {
    _cells.remove(cell);
    if (_from == cell || _to == cell) _from = _to = null;
    final wasCurrent = _last == cell;
    _history.removeWhere((_, value) => value == cell);
    if (!wasCurrent || !cell.region.hasFocus) return;
    // A retry, delete or async refresh can remove the selected item.
    final row = cell.row, column = cell.column, old = cell.target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true)) return;
      final focus = FocusManager.instance.primaryFocus;
      if (focus != null && focus != old && focus is! FocusScopeNode &&
          focus.context?.mounted == true) return;
      if (go(row, column)) return;
      // Removing the last item in a row should land on an adjacent row.
      if (go(row - 1, column) || go(row + 1, column)) return;
      enter(whenReady: () {
        final current = FocusManager.instance.primaryFocus;
        return (ModalRoute.isCurrentOf(context) ?? true) &&
            (current == null || current is FocusScopeNode);
      });
    });
  }

  bool _request(_TvCellState? cell) {
    final node = cell?.target;
    if (node == null) return false;
    _waiting = null;
    node.requestFocus();
    return true;
  }

  /// Focus a row at the requested column or its closest enabled neighbour.
  bool go(int row, [int column = 0]) {
    _TvCellState? next;
    for (final cell in _cells) {
      if (cell.row != row || cell.target == null) continue;
      if (next == null ||
          (cell.column - column).abs() < (next.column - column).abs() ||
          ((cell.column - column).abs() == (next.column - column).abs() &&
              cell.column < next.column)) {
        next = cell;
      }
    }
    return _request(next);
  }

  /// The retained page may be scrolled far past its initial row.
  bool enter({bool Function()? whenReady}) {
    _waiting = null;
    if (_request(_last)) return true;
    _TvCellState? first;
    for (final cell in _cells) {
      if (cell.target == null) continue;
      if (first == null || cell.row < first.row ||
          (cell.row == first.row && cell.column < first.column)) {
        first = cell;
      }
    }
    if (_request(first)) return true;
    _waiting = whenReady;
    return false;
  }

  void _move(_TvCellState current, TvDirection direction) {
    final row = current.row, column = current.column;
    if (widget.onMove?.call(this, row, column, direction) == true) return;
    final vertical = direction == TvDirection.up || direction == TvDirection.down;
    final sign = direction == TvDirection.left || direction == TvDirection.up
        ? -1 : 1;
    _TvCellState? next;
    int? bestStep;
    for (final cell in _cells) {
      if (!vertical && cell.row != row) continue;
      final step = sign * (vertical ? cell.row - row : cell.column - column);
      if (step <= 0 || (bestStep != null && step > bestStep)) continue;
      if (cell.target == null) continue;
      if (next == null || step < bestStep! ||
          (cell.column - column).abs() < (next.column - column).abs() ||
          ((cell.column - column).abs() == (next.column - column).abs() &&
              cell.column < next.column)) {
        next = cell;
        bestStep = step;
      }
    }
    if (next == null) {
      if (direction == TvDirection.up) widget.onTop?.call();
      return;
    }
    // Going back up from a short final row restores the original column.
    final previous = _from;
    if (vertical && current == _to && previous != null &&
        previous.row == next.row && previous.target != null) {
      next = previous;
    }
    _from = vertical ? current : null;
    _to = vertical ? next : null;
    _request(next);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Marks exactly one existing focusable control. The boundary is never a
/// separate tab stop. OK and media keys keep their normal button semantics.
class TvCell extends StatefulWidget {
  const TvCell(this.row, this.column, {
    super.key,
    required this.child,
    this.textEntry = false,
  });
  final int row, column;
  final bool textEntry;
  final Widget child;

  @override
  State<TvCell> createState() => _TvCellState();
}

class _TvCellState extends State<TvCell> {
  final region = FocusNode(canRequestFocus: false, skipTraversal: true);
  TvPadState? pad;
  int get row => widget.row;
  int get column => widget.column;
  FocusNode? get target => region.traversalDescendants
      .where((node) => node is! FocusScopeNode)
      .firstOrNull;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final parent = TvPad.of(context);
    if (pad == parent) return;
    pad?._unregister(this);
    pad = parent;
    pad?._register(this);
  }

  @override
  void deactivate() {
    pad?._unregister(this);
    pad = null;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    pad = TvPad.of(context);
    pad?._register(this);
  }

  @override
  void dispose() {
    region.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: region,
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) {
      if (!focused || !mounted) return;
      pad?._remember(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && region.hasFocus) tvReveal(context);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    },
    onKeyEvent: (_, event) {
      final direction = tvDirection(event);
      if (direction == null || pad == null) return KeyEventResult.ignored;
      if (widget.textEntry &&
          (direction == TvDirection.left || direction == TvDirection.right)) {
        return KeyEventResult.ignored;
      }
      pad!._move(this, direction);
      return KeyEventResult.handled;
    },
    child: widget.child,
  );
}
