import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/episode_context.dart';

/// Display ordinals never replace source indices when choosing or marking.
class EpisodeShelf extends StatefulWidget {
  const EpisodeShelf({
    super.key,
    required this.info,
    required this.index,
    required this.watched,
    required this.choose,
    required this.mark,
    required this.es,
  });
  final EpisodeContext info;
  final int index;
  final Set<int> watched;
  final ValueChanged<int> choose, mark;
  final bool es;

  @override
  State<EpisodeShelf> createState() => _EpisodeShelfState();
}

class _EpisodeShelfState extends State<EpisodeShelf> {
  final _scroll = ScrollController();
  int _columns = 0;
  static const _row = 53.0;
  late List<int> _order = _sort();

  List<int> _sort() {
    final info = widget.info;
    final list = List.generate(info.episodes.length, (i) => i);
    if (list.every((i) => info.numberAt(i) != null) &&
        info.keys.values.map((k) => k.releaseId).toSet().length <= 1) {
      list.sort((a, b) => info.numberAt(a)!.compareTo(info.numberAt(b)!));
    }
    return list;
  }

  @override
  void didUpdateWidget(EpisodeShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.info != widget.info) _order = _sort();
    if (oldWidget.info != widget.info || oldWidget.index != widget.index) {
      _reveal();
    }
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _columns == 0) return;
      final top = (_order.indexOf(widget.index) ~/ _columns) * _row;
      final position = _scroll.position;
      if (top < position.pixels ||
          top + _row > position.pixels + position.viewportDimension) {
        _scroll.jumpTo(
          (top - _row).clamp(0.0, position.maxScrollExtent).toDouble(),
        );
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info, es = widget.es;
    final primary = Theme.of(context).colorScheme.primary;
    final n = info.numberAt(widget.index);
    final count = _order.length;
    final seen = widget.watched.length;
    final label = es ? 'Episodio' : 'Episode';
    return Material(
      color: const Color(0xff18232e),
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Color(0x30bfdbeb)),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.playlist_play_rounded, color: primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    es ? 'Episodios' : 'Episodes',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '$seen / $count',
                  style: TextStyle(color: primary, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 9),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                minHeight: 3,
                value: count == 0 ? 0 : seen / count,
                semanticsLabel: es ? 'Episodios vistos' : 'Watched episodes',
                color: primary,
                backgroundColor: Colors.white12,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              es ? 'Estás viendo' : 'Now playing',
              style: const TextStyle(color: Color(0xffa9bbc7), fontSize: 12),
            ),
            Text(
              n == null
                  ? (info.hideSpoilers
                        ? label
                        : info.episodes[widget.index].name)
                  : '$label $n',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 20),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 14),
            Expanded(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final columns = math.max(
                    1,
                    ((bounds.maxWidth + 8) / 55).floor(),
                  );
                  if (_columns != columns) {
                    _columns = columns;
                    _reveal();
                  }
                  return Scrollbar(
                    controller: _scroll,
                    child: GridView.builder(
                      controller: _scroll,
                      itemCount: count,
                      padding: EdgeInsets.zero,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisExtent: _row - 8,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                      ),
                      itemBuilder: (context, offset) {
                        final i = _order[offset], ep = info.episodes[i];
                        final active = i == widget.index;
                        final complete = widget.watched.contains(i);
                        final number = info.numberAt(i);
                        final name = number != null
                            ? '$label $number'
                            : info.hideSpoilers
                            ? label
                            : ep.name;
                        final title = info.hideSpoilers && !complete
                            ? ''
                            : (ep.title ?? info.metadata[i]?.title)?.trim() ??
                                  '';
                        final description = [
                          name,
                          if (title.isNotEmpty) title,
                          if (complete) es ? 'Visto' : 'Watched',
                        ].join(' · ');
                        final foreground = active
                            ? const Color(0xff08232a)
                            : complete
                            ? primary
                            : const Color(0xffe2ebf2);
                        return Semantics(
                          selected: active,
                          label: description,
                          button: true,
                          child: Tooltip(
                            message: description,
                            child: Material(
                              clipBehavior: Clip.antiAlias,
                              color: active
                                  ? primary
                                  : complete
                                  ? primary.withValues(alpha: .10)
                                  : Colors.white.withValues(alpha: .07),
                              borderRadius: BorderRadius.circular(10),
                              child: InkWell(
                                key: ValueKey('episode-index-$i'),
                                onTap: () => widget.choose(i),
                                onLongPress: () => widget.mark(i),
                                child: Stack(
                                  children: [
                                    Center(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            number?.toString() ??
                                                (info.hideSpoilers
                                                    ? '·'
                                                    : ep.name),
                                            maxLines: 1,
                                            style: TextStyle(
                                              color: foreground,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (complete)
                                      Positioned(
                                        top: 2,
                                        right: 2,
                                        child: Icon(
                                          Icons.check_rounded,
                                          size: 13,
                                          color: foreground,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
