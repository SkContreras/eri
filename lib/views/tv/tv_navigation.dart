import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/views/widgets/shell/eri_wordmark.dart';

import 'tv_pad.dart';

export 'tv_pad.dart';

const tvCanvas = Color(0xff10111c);
const tvAccent = Color(0xffc7b9ff);
const tvSurface = Color(0xff25263a);

bool tvSelect(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.select ||
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.gameButtonA;

/// Paint on top of the Navigator so focus remains visible on standard Eri
/// controls, including list tiles, sheets and dialogs on other routes.
class TvFocusFrame extends StatefulWidget {
  const TvFocusFrame({super.key, required this.child});
  final Widget child;
  @override
  State<TvFocusFrame> createState() => _TvFocusFrameState();
}

class _TvFocusFrameState extends State<TvFocusFrame> {
  final _outline = ValueNotifier<Rect?>(null);
  final _frame = GlobalKey();
  bool _pending = false;
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_update);
    _update();
  }

  void _update() {
    if (_pending || !mounted) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!mounted) return;
      final current = FocusManager.instance.primaryFocus;
      final outer = _frame.currentContext?.findRenderObject();
      final item = current?.context?.findRenderObject();
      Rect? rect;
      if (current is! FocusScopeNode &&
          item is RenderBox &&
          outer is RenderBox &&
          item.attached &&
          outer.attached &&
          item.hasSize &&
          outer.hasSize &&
          item.size.width > 0 &&
          item.size.height > 0 &&
          item.size.height < outer.size.height * .90) {
        final pos = outer.globalToLocal(item.localToGlobal(Offset.zero));
        final candidate = (pos & item.size)
            .inflate(2)
            .intersect((Offset.zero & outer.size).deflate(2));
        if (candidate.isFinite && !candidate.isEmpty) rect = candidate;
      }
      _outline.value = rect;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_update);
    _outline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (_) {
          _update();
          return false;
        },
        child: Stack(
          key: _frame,
          fit: StackFit.expand,
          children: [
            widget.child,
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(painter: _TvOutline(_outline)),
              ),
            ),
          ],
        ),
      );
}

class _TvOutline extends CustomPainter {
  _TvOutline(this.rect) : super(repaint: rect);
  final ValueNotifier<Rect?> rect;
  @override
  void paint(Canvas canvas, Size size) {
    final area = rect.value;
    if (area == null) return;
    final border = RRect.fromRectAndRadius(area, const Radius.circular(11));
    canvas.drawRRect(
      border,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = const Color(0xa8000000),
    );
    canvas.drawRRect(
      border,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..color = const Color(0xfff6f1ff),
    );
  }

  @override
  bool shouldRepaint(_TvOutline old) => old.rect != rect;
}

/// A button with one focus target, shared by clicks and remote events.
class TvButton extends StatefulWidget {
  const TvButton({
    super.key,
    required this.onTap,
    required this.child,
    this.node,
    this.row,
    this.column = 0,
    this.selected = false,
    this.autofocus = false,
    this.label,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
  });
  final VoidCallback onTap;
  final Widget child;
  final FocusNode? node;
  final int? row;
  final int column;
  final bool selected, autofocus;
  final String? label;
  final EdgeInsetsGeometry padding;
  @override
  State<TvButton> createState() => _TvButtonState();
}

class _TvButtonState extends State<TvButton> {
  bool focused = false;
  @override
  Widget build(BuildContext context) {
    final fill = focused
        ? tvAccent
        : (widget.selected ? const Color(0xff443768) : tvSurface);
    final fg = focused ? tvCanvas : Colors.white;
    final button = Semantics(
      button: true,
      label: widget.label,
      selected: widget.selected,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          focusNode: widget.node,
          autofocus: widget.autofocus,
          focusColor: Colors.transparent,
          onTap: widget.onTap,
          onFocusChange: (v) {
            if (mounted) setState(() => focused = v);
          },
          child: Padding(
            padding: widget.padding,
            child: IconTheme.merge(
              data: IconThemeData(color: fg, size: 19),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  color: fg,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
    final row = widget.row;
    return row == null ? button : TvCell(row, widget.column, child: button);
  }
}

/// Keep an exit reachable before a video surface or a catalog is available.
class TvNotice extends StatelessWidget {
  const TvNotice({
    super.key,
    required this.message,
    this.retry,
    this.servers,
  });
  final String message;
  final VoidCallback? retry, servers;

  @override
  Widget build(BuildContext context) => Material(
    color: tvCanvas,
    child: TvPad(
      key: ValueKey(retry == null),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (retry == null) ...[
                const CircularProgressIndicator(color: tvAccent),
                const SizedBox(height: 14),
              ],
              Text(
                message,
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, color: Colors.white),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TvButton(
                    row: 0,
                    autofocus: retry == null,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: const Text('Volver'),
                  ),
                  if (retry != null) ...[
                    const SizedBox(width: 10),
                    TvButton(
                      row: 0,
                      column: 1,
                      autofocus: true,
                      onTap: retry!,
                      child: const Text('Reintentar'),
                    ),
                  ],
                  if (servers != null) ...[
                    const SizedBox(width: 10),
                    TvButton(
                      row: 0,
                      column: 2,
                      onTap: servers!,
                      child: const Text('Servidores'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class TvShell extends StatefulWidget {
  const TvShell({
    super.key,
    required this.index,
    required this.onSelect,
    required this.child,
  });
  final int index;
  final ValueChanged<int> onSelect;
  final Widget child;
  static void open(BuildContext context, int index) {
    context.findAncestorStateOfType<_TvShellState>()?.select(index);
  }

  static const destinations = <({int index, IconData icon, String label})>[
    (index: 0, icon: Icons.home_rounded, label: 'Inicio'),
    (index: 1, icon: Icons.search_rounded, label: 'Buscar'),
    (index: 6, icon: Icons.bookmarks_rounded, label: 'Biblioteca'),
    (index: 2, icon: Icons.video_library_rounded, label: 'Fuentes'),
    (index: 3, icon: Icons.settings_rounded, label: 'Ajustes'),
  ];
  @override
  State<TvShell> createState() => _TvShellState();
}

class _TvShellState extends State<TvShell> {
  late final tabs = {
    for (final d in TvShell.destinations)
      d.index: FocusNode(debugLabel: 'TV ${d.label}'),
  };
  final pad = GlobalKey<TvPadState>();
  final content = FocusScopeNode(debugLabel: 'Contenido de Eri');
  bool onBar = true;
  @override
  void dispose() {
    for (final node in tabs.values) {
      node.dispose();
    }
    content.dispose();
    super.dispose();
  }

  void select(int i) {
    tabs[i]?.requestFocus();
    widget.onSelect(i);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      bool active() => mounted && widget.index == i &&
          (ModalRoute.isCurrentOf(context) ?? true);
      if (!active()) return;
      if (pad.currentState?.enter(
            whenReady: () => active() && tabs[i]!.hasFocus,
          ) == true) return;
      // Also support standalone buttons in a custom shell section.
      final candidate = content.traversalDescendants.where((node) =>
          node.context?.findAncestorWidgetOfExactType<TvButton>() != null
      ).firstOrNull;
      candidate?.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  KeyEventResult handle(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.escape) {
      if (!onBar) {
        tabs[widget.index]!.requestFocus();
        return KeyEventResult.handled;
      }
      if (widget.index != 0) {
        widget.onSelect(0);
        tabs[0]!.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final selected = tabs.values.toList().indexWhere((e) => e.hasFocus);
    if (selected < 0) {
      if (content.hasPrimaryFocus && tvDirection(event) != null) {
        if (key == LogicalKeyboardKey.arrowUp ||
            pad.currentState?.enter() != true) {
          tabs[widget.index]?.requestFocus();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final next = (selected + (key == LogicalKeyboardKey.arrowLeft ? -1 : 1))
          .clamp(0, tabs.length - 1);
      tabs.values.elementAt(next).requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || tvSelect(key)) {
      if (event is KeyDownEvent) select(tabs.keys.elementAt(selected));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: onBar && widget.index == 0,
    onPopInvokedWithResult: (popped, result) {
      if (popped) return;
      if (!onBar) {
        tabs[widget.index]!.requestFocus();
      } else {
        widget.onSelect(0);
        tabs[0]!.requestFocus();
      }
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: handle,
      child: Scaffold(
        backgroundColor: tvCanvas,
        body: SafeArea(
          child: Column(
            children: [
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (v) {
                  if (mounted && onBar != v) setState(() => onBar = v);
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 13, 24, 11),
                  child: Row(
                    children: [
                      const EriWordmark(),
                      const SizedBox(width: 29),
                      Expanded(
                        child: FittedBox(
                          alignment: Alignment.centerLeft,
                          fit: BoxFit.scaleDown,
                          child: Row(
                            children: [
                              for (final d in TvShell.destinations)
                                Padding(
                                  padding: const EdgeInsets.only(right: 7),
                                  child: TvButton(
                                    node: tabs[d.index],
                                    key: ValueKey('tv-tab-${d.index}'),
                                    autofocus: d.index == 0,
                                    selected: d.index == widget.index,
                                    onTap: () => select(d.index),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(d.icon),
                                        const SizedBox(width: 5),
                                        Text(d.label),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: FocusScope(
                  node: content,
                  child: TvPad(
                    key: pad,
                    page: widget.index,
                    onTop: () => tabs[widget.index]?.requestFocus(),
                    onMove: (map, row, column, direction) {
                      // A short route back from a deeply scrolled grid.
                      if (direction != TvDirection.left || column != 0 ||
                          row < 2) return false;
                      if (widget.index == 1 && map.go(0)) return true;
                      tabs[widget.index]?.requestFocus();
                      return true;
                    },
                    child: widget.child,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
