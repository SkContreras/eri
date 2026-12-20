import 'package:flutter/material.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/i18n.dart';

import 'catalog_results.dart';
import 'discover_glass_theme.dart';

/// The draft stays inside the dialog. Only Apply can restart the catalog.
typedef CatalogFilters = ({
  ExtensionType? type,
  String? tag,
  int? year,
  CatalogOrder order,
});

const CatalogFilters defaultCatalogFilters = (
  type: null,
  tag: null,
  year: null,
  order: CatalogOrder.relevance,
);

const _types = <ExtensionType?, (String, IconData)>{
  null: ('search.all', Icons.grid_view_rounded),
  ExtensionType.bangumi: ('extension-type.video', Icons.movie_outlined),
  ExtensionType.manga: ('extension-type.comic', Icons.auto_stories_outlined),
  ExtensionType.fikushon: ('extension-type.novel', Icons.menu_book_rounded),
};

String contentTypeLabel(ExtensionType? type) => _types[type]!.$1.i18n;

class DiscoverFilterPanel extends StatefulWidget {
  const DiscoverFilterPanel({
    super.key,
    required this.initial,
    required this.tags,
    required this.years,
  });

  final CatalogFilters initial;
  final Map<String, String> tags;
  final Iterable<int> years;

  @override
  State<DiscoverFilterPanel> createState() => _DiscoverFilterPanelState();
}

class _DiscoverFilterPanelState extends State<DiscoverFilterPanel> {
  late ExtensionType? type = widget.initial.type;
  late String? tag = widget.initial.tag;
  late int? year = widget.initial.year;
  late CatalogOrder order = widget.initial.order;

  CatalogFilters get draft => (type: type, tag: tag, year: year, order: order);

  void _clear() {
    setState(() {
      type = null;
      tag = null;
      year = null;
      order = CatalogOrder.relevance;
    });
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(
        color: DiscoverGlassTheme.muted,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _typesControl(double width, double scale) {
    final scheme = Theme.of(context).colorScheme;
    final columns = width >= 430 * scale
        ? 4
        : width >= 210 * scale
        ? 2
        : 1;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final entry in _types.entries)
          SizedBox(
            width: (width - 6 * (columns - 1)) / columns,
            child: Semantics(
              selected: entry.key == type,
              inMutuallyExclusiveGroup: true,
              child: TextButton(
                key: ValueKey('discover-type-${entry.key?.name ?? 'all'}'),
                onPressed: () => setState(() => type = entry.key),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 10,
                  ),
                  backgroundColor: entry.key == type
                      ? scheme.primary.withValues(alpha: .17)
                      : Colors.white.withValues(alpha: .045),
                  foregroundColor: entry.key == type
                      ? scheme.primary
                      : Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                    side: BorderSide(
                      color: entry.key == type
                          ? scheme.primary.withValues(alpha: .70)
                          : Colors.white12,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(entry.value.$2, size: 18),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        contentTypeLabel(entry.key),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _menu<T extends Object>({
    required String label,
    required T selected,
    required Map<T, String> options,
    required ValueChanged<T> change,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(label),
        PopupMenuButton<T>(
          tooltip: label,
          position: PopupMenuPosition.under,
          initialValue: selected,
          onSelected: change,
          color: scheme.surfaceContainer,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Colors.white12),
          ),
          itemBuilder: (_) => [
            for (final option in options.entries)
              CheckedPopupMenuItem<T>(
                value: option.key,
                checked: option.key == selected,
                child: Text(
                  option.value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
          ],
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              color: Colors.black.withValues(alpha: .17),
              border: Border.all(color: Colors.white24),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    options[selected] ?? selected.toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: DiscoverGlassTheme.muted,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final tags = widget.tags.keys.toList()..sort();
    final years = widget.years.toList()..sort((a, b) => b.compareTo(a));
    final category = _menu<String>(
      label: 'search.tag'.i18n,
      selected: tag ?? '',
      options: {
        '': 'search.any'.i18n,
        if (tag != null && !widget.tags.containsKey(tag)) tag!: tag!,
        for (final key in tags) key: widget.tags[key]!,
      },
      change: (value) => setState(() => tag = value.isEmpty ? null : value),
    );
    final releaseYear = _menu<int>(
      label: 'search.year'.i18n,
      selected: year ?? 0,
      options: {
        0: 'search.any'.i18n,
        if (year != null) year!: '$year',
        for (final value in years) value: '$value',
      },
      change: (value) => setState(() => year = value == 0 ? null : value),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      constraints: const BoxConstraints(maxWidth: 554),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: scheme.primary.withValues(alpha: .28)),
      ),
      backgroundColor: scheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [scheme.primary.withValues(alpha: .07), Colors.transparent],
          ),
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(
            MediaQuery.sizeOf(context).width < 480 ? 16 : 24,
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow = box.maxWidth < 360 * scale;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.tune_rounded, color: scheme.primary, size: 23),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'search.filter'.i18n,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'common.close'.i18n,
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: DiscoverGlassTheme.muted,
                          size: 21,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _label('search.content-type'.i18n),
                  _typesControl(box.maxWidth, scale),
                  const SizedBox(height: 20),
                  if (narrow) ...[
                    category,
                    const SizedBox(height: 16),
                    releaseYear,
                  ] else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(flex: 3, child: category),
                        const SizedBox(width: 14),
                        Expanded(flex: 2, child: releaseYear),
                      ],
                    ),
                  const SizedBox(height: 16),
                  _menu<CatalogOrder>(
                    label: 'search.sort'.i18n,
                    selected: order,
                    options: {
                      for (final value in CatalogOrder.values)
                        value: 'search.${value.name}'.i18n,
                    },
                    change: (value) => setState(() => order = value),
                  ),
                  const Divider(height: 38, color: Colors.white12),
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    overflowAlignment: OverflowBarAlignment.end,
                    overflowSpacing: 8,
                    children: [
                      TextButton(
                        onPressed: draft == defaultCatalogFilters
                            ? null
                            : _clear,
                        child: Text('search.reset'.i18n),
                      ),
                      FilledButton(
                        key: const ValueKey('discover-apply'),
                        onPressed: () => Navigator.pop(context, draft),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(136, 44),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text('search.apply'.i18n),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
