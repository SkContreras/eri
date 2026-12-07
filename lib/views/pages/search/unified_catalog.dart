import 'dart:ui' show Brightness;
import 'package:fluent_ui/fluent_ui.dart' as ui;
import 'package:flutter/widgets.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/widgets/cover.dart';

typedef _Match = ({Extension source, ExtensionListItem item});

String _normalize(String title) =>
    title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

class UnifiedCatalog extends StatelessWidget {
  const UnifiedCatalog({super.key, required this.sources, required this.query});

  final List<SearchResult> sources;
  final String query;

  List<List<_Match>> _titles() {
    // Interleave by position so every source can appear in the first row.
    final grouped = <(ExtensionType, String, bool), List<_Match>>{};
    final count = sources.fold<int>(0, (max, source) {
      final length = source.result?.length ?? 0;
      return length > max ? length : max;
    });
    for (var i = 0; i < count; i++) {
      for (final source in sources) {
        final items = source.result;
        if (items == null || i >= items.length) continue;
        final item = items[i];
        final ext = source.runitme.extension;
        final key = (ext.type, _normalize(item.title), ext.nsfw);
        final group = grouped.putIfAbsent(key, () => []);
        if (!group.any(
            (m) => m.source.package == ext.package && m.item.url == item.url)) {
          group.add((source: ext, item: item));
        }
      }
    }
    final text = _normalize(query);
    if (text.isEmpty) return grouped.values.toList();
    int rank(String title) => title == text
        ? 0
        : title.startsWith(text)
            ? 1
            : 2;
    final entries = grouped.entries.toList()
      ..sort((a, b) {
        final order = rank(a.key.$2).compareTo(rank(b.key.$2));
        return order == 0 ? a.key.$2.compareTo(b.key.$2) : order;
      });
    return entries.map((entry) => entry.value).toList();
  }

  Future<void> _open(BuildContext context, List<_Match> group) async {
    final match = group.length == 1
        ? group.first
        : await ui.showDialog<_Match>(
            context: context,
            barrierDismissible: true,
            builder: (_) => _SourcePicker(group),
          );
    if (match == null || !context.mounted) return;
    router.push(Uri(path: '/detail', queryParameters: {
      'package': match.source.package,
      'url': match.item.url,
    }).toString());
  }

  @override
  Widget build(BuildContext context) {
    final titles = _titles();
    final failed = sources
        .where((s) => s.error != null)
        .map((s) => s.runitme.extension.name);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (failed.isNotEmpty)
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text("${'search.unavailable'.i18n}: ${failed.join(', ')}")),
      Expanded(
          child: titles.isEmpty
              ? Center(
                  child: sources.any((s) => !s.completed)
                      ? const ui.ProgressRing()
                      : Text('common.no-result'.i18n))
              : GridView.builder(
                  padding: const EdgeInsets.all(16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisExtent: 275,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 16,
                  ),
                  itemCount: titles.length,
                  itemBuilder: (context, index) {
                    final group = titles[index];
                    final first = group.first;
                    final providers = group.map((m) => m.source.name).toSet();
                    return GridItemTile(
                      title: first.item.title,
                      cover: first.item.cover,
                      headers: first.item.headers,
                      subtitle: providers.length == 1
                          ? first.source.name
                          : "${providers.length} ${'search.sources'.i18n}",
                      onTap: () => _open(context, group),
                    );
                  },
                )),
    ]);
  }
}

class _SourcePicker extends StatelessWidget {
  const _SourcePicker(this.group);
  final List<_Match> group;

  @override
  Widget build(BuildContext context) {
    final first = group.first.item;
    final dark = ui.FluentTheme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xfff4f3fa) : const Color(0xff262333);
    final muted = dark ? const Color(0xffc1bed0) : const Color(0xff605b71);
    final accent = dark ? const Color(0xffcfc2ff) : const Color(0xff625299);
    final surface = dark ? const Color(0xff25242c) : const Color(0xfffaf9fd);
    final line = dark ? const Color(0xff484550) : const Color(0xffdcd8e5);
    return Center(
        child: Padding(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 424),
        child: Semantics(
            namesRoute: true,
            label: first.title,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: line),
                boxShadow: const [
                  BoxShadow(
                      color: Color(0x36000000),
                      blurRadius: 32,
                      offset: Offset(0, 12))
                ],
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (first.cover?.isNotEmpty == true) ...[
                              ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 64,
                                    height: 88,
                                    child: Cover(
                                        alt: first.title,
                                        url: first.cover,
                                        headers: first.headers),
                                  )),
                              const SizedBox(width: 14),
                            ],
                            Expanded(
                                child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 76),
                              child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(first.title,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 22,
                                          height: 1.12,
                                          fontWeight: FontWeight.w600,
                                          color: ink))),
                            )),
                            ui.Tooltip(
                                message: 'common.close'.i18n,
                                child: ui.IconButton(
                                    icon: Icon(ui.FluentIcons.chrome_close,
                                        size: 14, color: muted),
                                    onPressed: () => Navigator.pop(context))),
                          ]),
                      const SizedBox(height: 20),
                      Text('search.available'.i18n,
                          style: TextStyle(
                              color: muted,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      for (final entry in group)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: ui.Button(
                            onPressed: () => Navigator.pop(context, entry),
                            style: ui.ButtonStyle(
                              padding: WidgetStateProperty.all(
                                  const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 9)),
                              shape: WidgetStateProperty.all(RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(9))),
                              backgroundColor:
                                  WidgetStateProperty.resolveWith((states) {
                                if (states.contains(WidgetState.pressed))
                                  return accent.withOpacity(.22);
                                if (states.contains(WidgetState.hovered) ||
                                    states.contains(WidgetState.focused))
                                  return accent.withOpacity(.14);
                                return dark
                                    ? const Color(0xff302f38)
                                    : const Color(0xffefedf4);
                              }),
                            ),
                            child: Row(children: [
                              Container(
                                  width: 30,
                                  height: 30,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                      color: accent.withOpacity(.14),
                                      borderRadius: BorderRadius.circular(8)),
                                  child: Text(
                                      entry.source.name.characters.first
                                          .toUpperCase(),
                                      style: TextStyle(
                                          color: accent,
                                          fontWeight: FontWeight.w700))),
                              const SizedBox(width: 12),
                              Expanded(
                                  child: Text(entry.source.name,
                                      style: TextStyle(
                                          fontSize: 15,
                                          color: ink,
                                          fontWeight: FontWeight.w500))),
                              Icon(ui.FluentIcons.chevron_right,
                                  size: 12, color: muted),
                            ]),
                          ),
                        ),
                    ]),
              ),
            )),
      ),
    ));
  }
}
