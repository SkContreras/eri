import 'package:flutter/material.dart';
import 'tv_navigation.dart';

/// Shared by side panels and choice dialogs. Left always exits the list,
/// even when the highlighted episode is hundreds of rows from the top.
class TvMenu extends StatefulWidget {
  const TvMenu({
    super.key,
    required this.title,
    required this.count,
    required this.itemBuilder,
    required this.onClose,
    this.initialIndex = 0,
    this.subtitle,
    this.busy = false,
    this.onRight,
  });

  final String title;
  final String? subtitle;
  final int count, initialIndex;
  final bool busy;
  final IndexedWidgetBuilder itemBuilder;
  final VoidCallback onClose;
  final ValueChanged<int>? onRight;

  @override
  State<TvMenu> createState() => _TvMenuState();
}

class _TvMenuState extends State<TvMenu> {
  static const extent = 57.0;
  final pad = GlobalKey<TvPadState>();
  late final start = widget.count == 0
      ? -1 : widget.initialIndex.clamp(0, widget.count - 1).toInt();
  late final scroll = ScrollController(
    initialScrollOffset: start > 1 ? (start - 1) * extent : 0.0,
    keepScrollOffset: false,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true)) return;
      final target = pad.currentState;
      if (target != null && !target.go(start)) target.enter();
    });
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TvPad(
    key: pad,
    onMove: (_, row, column, direction) {
      if (direction == TvDirection.left) {
        widget.onClose();
        return true;
      }
      if (direction == TvDirection.right && row >= 0 &&
          row < widget.count && widget.onRight != null) {
        widget.onRight!(row);
        return true;
      }
      return false;
    },
    child: Material(
      color: const Color(0xff191a2a),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                TvButton(
                  row: -1,
                  onTap: widget.onClose,
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.arrow_back_rounded),
                      SizedBox(width: 5),
                      Text('Volver'),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            if (widget.subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  widget.subtitle!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xffd3cdeb), fontSize: 14),
                ),
              ),
            SizedBox(
              height: 10,
              child: widget.busy
                  ? const Align(
                      alignment: Alignment.bottomCenter,
                      child: LinearProgressIndicator(minHeight: 2, color: tvAccent),
                    )
                  : null,
            ),
            Expanded(
              child: ListView.builder(
                controller: scroll,
                itemCount: widget.count,
                itemExtent: extent,
                cacheExtent: extent * 2,
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 3),
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: TvCell(i, 0, child: widget.itemBuilder(context, i)),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class TvMenuItem extends StatelessWidget {
  const TvMenuItem({
    super.key,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.icon,
  });
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => TvButton(
    label: label,
    onTap: onTap,
    selected: selected,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Row(
      children: [
        if (selected || icon != null) ...[
          Icon(selected ? Icons.check_circle_rounded : icon),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  );
}

class TvMenuDialog extends StatelessWidget {
  const TvMenuDialog({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(width: 440, height: 386, child: child),
  );
}
