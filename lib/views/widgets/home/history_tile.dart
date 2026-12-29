import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/history_shelf.dart';
import 'package:jiruhub/views/pages/search/discover_motion.dart';
import 'home_media_poster.dart';

class HistoryTile extends StatefulWidget {
  const HistoryTile({
    super.key, required this.entry, required this.accent,
    required this.onResume, required this.onChange,
  });
  final HistoryEntry entry;
  final Color accent;
  final VoidCallback onResume;
  final ValueChanged<bool> onChange;

  @override
  State<HistoryTile> createState() => _HistoryTileState();
}

enum _Action { resume, complete, remove }

class _HistoryTileState extends State<HistoryTile> {
  bool _hover = false, _focus = false, _pressed = false;

  String _label(_Action action, bool es) => switch (action) {
    _Action.resume => es ? 'Reanudar' : 'Resume',
    _Action.complete => widget.entry.video
        ? (es ? 'Marcar como visto' : 'Mark as watched')
        : (es ? 'Marcar como leído' : 'Mark as read'),
    _Action.remove => es ? 'Eliminar del historial' : 'Remove from history',
  };

  IconData _icon(_Action action) => switch (action) {
    _Action.resume => widget.entry.video
        ? Icons.play_arrow_rounded : Icons.menu_book_rounded,
    _Action.complete => Icons.check_circle_outline_rounded,
    _Action.remove => Icons.delete_outline_rounded,
  };

  List<_Action> get _actions => [
    _Action.resume,
    if (!widget.entry.finished && widget.entry.hasTotal) _Action.complete,
    _Action.remove,
  ];

  void _act(_Action action) {
    if (action == _Action.resume) {
      widget.onResume();
    } else {
      widget.onChange(action == _Action.remove);
    }
  }

  Future<void> _menu() async {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final entry = widget.entry;
    final action = await showModalBottomSheet<_Action>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => SafeArea(child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(entry.title, maxLines: 2,
              overflow: TextOverflow.ellipsis), subtitle: Text(entry.episodeLabel(es))),
          for (final action in _actions)
            ListTile(leading: Icon(_icon(action)), title: Text(_label(action, es)),
                onTap: () => Navigator.pop(sheet, action)),
        ]),
      )),
    );
    if (mounted && action != null && widget.entry == entry) _act(action);
  }

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final entry = widget.entry, h = entry.history;
    final active = _hover || _focus;
    final duration = DiscoverMotion.duration(context, DiscoverMotion.control);
    final accent = widget.accent;
    final label = entry.progressLabel(es);
    final episode = entry.episodeLabel(es);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (focused) => setState(() => _focus = focused),
        child: AnimatedScale(
          scale: duration == Duration.zero ? 1 : _pressed ? .978 : active ? 1.012 : 1,
          duration: _pressed ? DiscoverMotion.duration(context, DiscoverMotion.press) : duration,
          curve: DiscoverMotion.curve,
          child: AnimatedContainer(
            duration: duration,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xff1a1e29),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: active ? accent : Colors.white24, width: 1.5),
            ),
            child: Stack(fit: StackFit.expand, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: RepaintBoundary(
                  child: HomeMediaPoster(
                    title: entry.title, cover: entry.cover,
                    sourcePackage: h.package, sourceUrl: h.url,
                    storedArtwork: true, onTap: widget.onResume,
                    thumbnailFallback: DecoratedBox(
                      decoration: BoxDecoration(gradient: LinearGradient(
                        colors: [accent.withValues(alpha: .28), const Color(0xff232639)])),
                      child: Icon(entry.video ? Icons.movie_outlined : Icons.auto_stories,
                        color: Colors.white38, size: 44)),
                  ),
                )),
                Padding(
                  padding: const EdgeInsets.fromLTRB(13, 9, 13, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(entry.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16,
                          height: 1.2, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(episode, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.25)),
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.25)),
                    const SizedBox(height: 7),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: SizedBox(height: 5, width: double.infinity,
                        child: ColoredBox(color: Colors.white12,
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: entry.fraction ?? 0,
                            child: DecoratedBox(decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [
                                const Color(0xffbb99ff), accent, const Color(0xff58e5a6),
                              ]))),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ]),
              Material(
                type: MaterialType.transparency,
                child: Semantics(
                  button: true, label: _label(_Action.resume, es),
                  child: InkWell(
                    onTap: widget.onResume,
                    onLongPress: _menu,
                    onSecondaryTap: _menu,
                    onHighlightChanged: (value) => setState(() => _pressed = value),
                    splashColor: accent.withValues(alpha: .23),
                  ),
                ),
              ),
              Positioned(top: 9, left: 9, child: IgnorePointer(child: CircleAvatar(
                radius: 18, backgroundColor: Colors.black.withValues(alpha: .75),
                child: Icon(_icon(_Action.resume), color: Colors.white, size: 23),
              ))),
              Positioned(top: 7, right: 7, child: IgnorePointer(
                ignoring: !active,
                child: AnimatedOpacity(
                  duration: duration, opacity: active ? 1 : 0,
                  child: Material(
                    color: const Color(0xdd11131e),
                    borderRadius: BorderRadius.circular(22),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      for (final action in _actions.skip(1))
                        IconButton(
                          tooltip: _label(action, es),
                          icon: Icon(_icon(action), color: Colors.white, size: 21),
                          onPressed: () => _act(action),
                        ),
                    ]),
                  ),
                ),
              )),
            ]),
          ),
        ),
      ),
    );
  }
}
