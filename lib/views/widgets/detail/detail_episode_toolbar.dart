import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/episode_progress.dart';
import 'package:jiruhub/utils/i18n.dart';

enum EpisodeFilter {
  all,
  pending,
  started,
  watched;

  bool includes(EpisodeProgress? progress) => switch (this) {
    all => true,
    pending => progress?.completed != true,
    started => progress != null && !progress.completed && progress.position > 0,
    watched => progress?.completed == true,
  };
}

/// Keep the thumbnail inside the control as well as in the open menu.
class EpisodeSeasonSelector extends StatelessWidget {
  const EpisodeSeasonSelector({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 208, minHeight: 38),
    alignment: Alignment.center,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: _decoration(context),
    child: DropdownButtonHideUnderline(child: child),
  );
}

BoxDecoration _decoration(BuildContext context, {bool selected = false}) {
  final accent = Theme.of(context).colorScheme.primary;
  return BoxDecoration(
    borderRadius: BorderRadius.circular(9),
    color: selected ? accent.withValues(alpha: .12) : const Color(0x0FFFFFFF),
    border: Border.all(
      color: selected ? accent.withValues(alpha: .55) : const Color(0x26FFFFFF),
    ),
  );
}

/// A single control bar for source-specific and unified seasons. Filtering
/// only affects the visible rows, never the playback queue or resume point.
class DetailEpisodeToolbar extends StatelessWidget {
  const DetailEpisodeToolbar({
    super.key,
    required this.count,
    required this.summary,
    required this.controls,
    required this.descending,
    required this.onOrder,
    required this.listMode,
    required this.onListMode,
    required this.onOptions,
    required this.filter,
    required this.onFilter,
    this.loading = false,
    this.onRetry,
    this.options,
  });

  final int count;
  final String summary;
  final List<Widget> controls;
  final bool loading, descending, listMode;
  final VoidCallback? onRetry;
  final VoidCallback onOptions;
  final ValueChanged<bool> onOrder;
  final ValueChanged<bool>? onListMode;
  final EpisodeFilter filter;
  final ValueChanged<EpisodeFilter> onFilter;
  final Widget? options;

  Widget _button(
    BuildContext context,
    IconData icon,
    String title, {
    bool selected = false,
    bool arrow = false,
    bool flip = false,
  }) => Container(
    decoration: _decoration(context, selected: selected),
    constraints: const BoxConstraints(minHeight: 38),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Transform.flip(flipY: flip, child: Icon(icon, size: 18)),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        if (arrow) ...[
          const SizedBox(width: 6),
          const Icon(Icons.keyboard_arrow_down, size: 16),
        ],
      ],
    ),
  );

  Widget _layout(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: _decoration(context),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final list in [false, true])
              IconButton(
                key: ValueKey(list ? 'detail-list' : 'detail-grid'),
                tooltip: (list ? 'detail.view-list' : 'detail.view-grid').i18n,
                isSelected: listMode == list,
                onPressed: () {
                  if (listMode != list) onListMode!(list);
                },
                style: IconButton.styleFrom(
                  minimumSize: const Size(34, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                  backgroundColor: listMode == list
                      ? accent.withValues(alpha: .17)
                      : Colors.transparent,
                  foregroundColor: listMode == list ? accent : Colors.white70,
                ),
                icon: Icon(
                  list ? Icons.view_list_rounded : Icons.grid_view_rounded,
                  size: 18,
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = filter != EpisodeFilter.all;
    final heading = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                'video.episodes'.i18n,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 21,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '($count)',
              style: const TextStyle(color: Colors.white70, fontSize: 15),
            ),
          ],
        ),
        if (summary.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            summary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFBBC6CF), fontSize: 12),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >= 870 &&
              MediaQuery.textScalerOf(context).scale(14) < 19;
          final actions = Wrap(
            alignment: wide ? WrapAlignment.end : WrapAlignment.start,
            spacing: 9,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ...controls,
              PopupMenuButton<bool>(
                key: const ValueKey('detail-episode-order'),
                tooltip: (descending ? 'detail.descending' : 'detail.ascending')
                    .i18n,
                position: PopupMenuPosition.under,
                onSelected: onOrder,
                itemBuilder: (_) => [
                  for (final reverse in [false, true])
                    CheckedPopupMenuItem(
                      key: ValueKey(
                        reverse ? 'order-descending' : 'order-ascending',
                      ),
                      value: reverse,
                      checked: reverse == descending,
                      child: Text(
                        (reverse ? 'detail.descending' : 'detail.ascending')
                            .i18n,
                      ),
                    ),
                ],
                child: _button(
                  context,
                  Icons.sort_rounded,
                  'detail.order'.i18n,
                  arrow: true,
                  flip: !descending,
                ),
              ),
              Semantics(
                button: true,
                expanded: options != null,
                child: InkWell(
                  key: const ValueKey('detail-episode-options'),
                  onTap: onOptions,
                  borderRadius: BorderRadius.circular(9),
                  child: _button(
                    context,
                    Icons.filter_list_rounded,
                    (filtered
                            ? 'detail.filter-${filter.name}'
                            : 'detail.episode-options')
                        .i18n,
                    selected: options != null || filtered,
                  ),
                ),
              ),
              if (onListMode != null) _layout(context),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (wide)
                Row(
                  children: [
                    SizedBox(width: 225, child: heading),
                    const SizedBox(width: 12),
                    Expanded(child: actions),
                  ],
                )
              else ...[
                heading,
                const SizedBox(height: 12),
                actions,
              ],
              if (loading)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (onRetry != null)
                TextButton(
                  onPressed: onRetry,
                  child: Text('search.retry'.i18n),
                ),
              if (options != null) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final choice in EpisodeFilter.values)
                      ChoiceChip(
                        key: ValueKey('filter-${choice.name}'),
                        label: Text('detail.filter-${choice.name}'.i18n),
                        selected: filter == choice,
                        onSelected: (_) => onFilter(choice),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                options!,
              ],
              if (filtered && count == 0)
                TextButton.icon(
                  onPressed: () => onFilter(EpisodeFilter.all),
                  icon: const Icon(Icons.filter_alt_off_outlined),
                  label: Text('detail.clear-episode-filter'.i18n),
                ),
            ],
          );
        },
      ),
    );
  }
}
