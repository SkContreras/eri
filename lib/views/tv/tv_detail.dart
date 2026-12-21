import 'package:flutter/material.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

import 'tv_menu.dart';
import 'tv_navigation.dart';

/// A bounded, independent episode list keeps focus stable even on long series.
class TvDetail extends StatefulWidget {
  const TvDetail({
    super.key,
    required this.loading,
    required this.detail,
    required this.source,
    required this.saved,
    required this.groupIndex,
    this.lastGroup,
    this.lastIndex,
    required this.retry,
    required this.save,
    required this.selectGroup,
    required this.play,
  });
  final bool loading, saved;
  final String source;
  final ExtensionDetail? detail;
  final int groupIndex;
  final int? lastGroup, lastIndex;
  final VoidCallback retry, save;
  final ValueChanged<int> selectGroup;
  final void Function(int group, int index) play;

  @override
  State<TvDetail> createState() => _TvDetailState();
}

class _TvDetailState extends State<TvDetail> {
  bool reverse = false;

  int actionRow = -3, listRow = 1, listColumn = 1, episodeRow = 1;

  // Negative rows belong to the title card. The episode toolbar is row 0.
  // The two columns never leak into each other on vertical movement.
  bool move(TvPadState pad, int row, int column, TvDirection direction) {
    if (row < 0) {
      if (direction == TvDirection.right) {
        actionRow = row;
        if (!pad.go(listRow, listColumn)) {
          if (!pad.go(1)) pad.go(0);
        }
        return true;
      }
      return direction == TvDirection.down && row == -1;
    }
    if (direction == TvDirection.left && column == 1) {
      listRow = row;
      listColumn = column;
      if (!pad.go(actionRow)) pad.go(-3);
      return true;
    }
    if (row > 0 && direction == TvDirection.right) {
      episodeRow = row;
      return pad.go(0, 1);
    }
    if (row == 1 && direction == TvDirection.up) {
      episodeRow = 1;
      pad.go(0, 1);
      return true;
    }
    if (row == 0 && direction == TvDirection.down && pad.go(episodeRow)) {
      return true;
    }
    return row == 0 && direction == TvDirection.up;
  }

  String groupName(ExtensionEpisodeGroup group, int index) =>
      group.title.trim().isEmpty ? 'Grupo ${index + 1}' : group.title;

  Future<void> chooseGroup(
    List<ExtensionEpisodeGroup> groups,
    List<int> usable,
    int current,
  ) async {
    final result = await showDialog<int>(
      context: context,
      builder: (dialog) => TvMenuDialog(
        child: TvMenu(
          title: 'Grupo de episodios',
          count: usable.length,
          initialIndex: usable.indexOf(current),
          onClose: () => Navigator.pop(dialog),
          itemBuilder: (_, i) {
            final group = usable[i];
            return TvMenuItem(
              label: groupName(groups[group], group),
              selected: group == current,
              onTap: () => Navigator.pop(dialog, group),
            );
          },
        ),
      ),
    );
    if (!mounted || result == null || result == current) return;
    listRow = episodeRow = 1;
    actionRow = -3;
    widget.selectGroup(result);
  }

  Widget back({int row = -3, int column = 0, bool autofocus = false}) => TvButton(
    row: row,
    column: column,
    autofocus: autofocus,
    onTap: () => Navigator.maybePop(context),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.arrow_back_rounded),
        SizedBox(width: 8),
        Text('Volver'),
      ],
    ),
  );

  Widget info(ExtensionDetail data, int? group, int? resume) {
    final image = TickerMode.valuesOf(context).enabled
        ? PublicCoverRequest.url(data.cover)
        : null;
    final desc = data.desc?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            back(),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                widget.source,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: tvAccent,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: .72,
                child: image == null
                    ? const _Placeholder()
                    : Image.network(
                        image,
                        headers: PublicCoverRequest.headers(
                          image,
                          data.headers,
                        ),
                        cacheWidth: 300,
                        filterQuality: FilterQuality.low,
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => const _Placeholder(),
                      ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          data.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 23,
            height: 1.12,
            fontWeight: FontWeight.bold,
          ),
        ),
        if (desc != null &&
            desc.isNotEmpty &&
            MediaQuery.sizeOf(context).height >= 470) ...[
          const SizedBox(height: 7),
          Text(
            desc,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(height: 1.25, color: Color(0xffded8fc)),
          ),
        ],
        const SizedBox(height: 14),
        if (group != null && resume != null) ...[
          TvButton(
            row: -2,
            onTap: () => widget.play(group, resume),
            child: Row(
              children: [
                const Icon(Icons.play_arrow_rounded),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Continuar · ${data.episodes![group].urls[resume].name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        TvButton(
          row: -1,
          onTap: widget.save,
          selected: widget.saved,
          child: Row(
            children: [
              Icon(
                widget.saved
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_border_rounded,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  widget.saved
                      ? 'Quitar de mi biblioteca'
                      : 'Guardar en mi biblioteca',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget problem(String label, {required bool full}) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.live_tv_rounded, size: 42, color: tvAccent),
        const SizedBox(height: 14),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18),
        ),
        const SizedBox(height: 18),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TvButton(
              row: full ? 0 : 1,
              column: full ? 0 : 1,
              autofocus: true,
              onTap: widget.retry,
              child: const Text('Reintentar'),
            ),
            if (full) ...[
              const SizedBox(width: 10),
              back(row: 0, column: 1),
            ],
          ],
        ),
      ],
    ),
  );

  Widget content(ExtensionDetail data) {
    final groups = data.episodes ?? const <ExtensionEpisodeGroup>[];
    final usable = [
      for (final (index, group) in groups.indexed)
        if (group.urls.isNotEmpty) index,
    ];
    final group = usable.contains(widget.groupIndex)
        ? widget.groupIndex
        : usable.firstOrNull;
    final episodes = group == null
        ? const <ExtensionEpisode>[]
        : groups[group].urls;
    final last = widget.lastIndex;
    final resume =
        group != null &&
            group == widget.lastGroup &&
            last != null &&
            last >= 0 &&
            last < episodes.length
        ? last
        : null;
    return Row(
      children: [
        Expanded(flex: 4, child: info(data, group, resume)),
        const SizedBox(width: 36),
        Expanded(
          flex: 6,
          child: group == null
              ? problem(
                  'Esta fuente no tiene episodios disponibles.',
                  full: false,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            episodes.length == 1 ? '1 episodio' : '${episodes.length} episodios',
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                        ),
                        Text(
                          usable.length > 1 ? '← Ficha    → Grupo y orden' : '← Ficha    → Orden',
                          style: const TextStyle(fontSize: 14, color: tvAccent),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        if (usable.length > 1) ...[
                          Expanded(
                            child: TvButton(
                              row: 0,
                              column: 1,
                              onTap: () => chooseGroup(groups, usable, group),
                              child: Row(
                                children: [
                                  const Icon(Icons.video_library_outlined),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Text(
                                      groupName(groups[group], group),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const Icon(Icons.unfold_more_rounded),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        TvButton(
                          row: 0,
                          column: usable.length > 1 ? 2 : 1,
                          label: 'Invertir orden',
                          onTap: () {
                            listRow = episodeRow = 1;
                            setState(() => reverse = !reverse);
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(reverse ? Icons.arrow_downward : Icons.arrow_upward),
                              const SizedBox(width: 7),
                              Text(reverse ? 'Descendente' : 'Ascendente'),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.builder(
                        key: ValueKey((group, reverse)),
                        itemCount: episodes.length,
                        itemExtent: 59,
                        cacheExtent: 170,
                        padding: const EdgeInsets.all(4),
                        itemBuilder: (context, row) {
                          final i = reverse ? episodes.length - row - 1 : row;
                          final name = episodes[i].name.trim();
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: TvButton(
                              row: row + 1,
                              column: 1,
                              autofocus: row == 0,
                              selected: i == resume,
                              onTap: () => widget.play(group, i),
                              child: Row(
                                children: [
                                  Icon(
                                    i == resume
                                        ? Icons.history_rounded
                                        : Icons.play_circle_outline_rounded,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      name.isEmpty ? 'Episodio ${i + 1}' : name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: tvCanvas,
    body: SafeArea(
      minimum: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      child: widget.loading
          ? Stack(
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: back(autofocus: true),
                ),
                const Center(child: CircularProgressIndicator(color: tvAccent)),
              ],
            )
          : widget.detail == null
          ? TvPad(
              child: problem(
                'La fuente no respondió. Inténtalo de nuevo o elige otra.',
                full: true,
              ),
            )
          : TvPad(
              onMove: move,
              child: content(widget.detail!),
            ),
    ),
  );
}

class _Placeholder extends StatelessWidget {
  const _Placeholder();
  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: tvSurface,
    child: Center(child: Icon(Icons.movie_outlined, size: 38, color: tvAccent)),
  );
}
