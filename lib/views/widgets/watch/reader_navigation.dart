import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/watch/comic_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/manga_setting.dart';
import 'package:jiruhub/services/reader/reader_union.dart';

Widget readerGlass(Widget child) => ClipRRect(
  borderRadius: BorderRadius.circular(17),
  child: BackdropFilter(
    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xda20212d),
        border: Border.all(color: Colors.white24),
        borderRadius: BorderRadius.circular(17),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    ),
  ),
);

Future<int?> pickChapter(
  BuildContext context,
  List<ExtensionEpisode> rows,
  int active,
) {
  String query = '';
  return showDialog<int>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Ir al capítulo'),
      content: SizedBox(
        width: 400,
        height: 420,
        child: StatefulBuilder(
          builder: (context, update) {
            final matches = [
              for (var i = 0; i < rows.length; i++)
                if (rows[i].name.toLowerCase().contains(query)) i,
            ];
            if (query.isNotEmpty) {
              final exact = matches.indexWhere(
                (i) => chapterNumber(rows[i]) == double.tryParse(query),
              );
              if (exact > 0) matches.insert(0, matches.removeAt(exact));
            }
            return Column(
              children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Número o título',
                  ),
                  onSubmitted: (_) {
                    if (matches.isNotEmpty)
                      Navigator.pop(context, matches.first);
                  },
                  onChanged: (s) => update(
                    () => query = s.toLowerCase().trim().replaceAll(',', '.'),
                  ),
                ),
                Expanded(
                  child: matches.isEmpty
                      ? const Center(child: Text('Sin coincidencias'))
                      : ListView.builder(
                          itemCount: matches.length,
                          itemBuilder: (context, k) {
                            final i = matches[k],
                                owner = ReaderPlan.owners[rows[i]];
                            return ListTile(
                              selected: i == active,
                              title: Text(rows[i].name),
                              subtitle: owner == null ? null : Text(owner.name),
                              onTap: () => Navigator.pop(context, i),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}

class ReaderNavigation extends StatelessWidget {
  const ReaderNavigation(
    this.c, {
    super.key,
    this.onChapters,
    required this.narrow,
  });
  final VoidCallback? onChapters;
  final bool narrow;
  final ComicController c;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: SafeArea(
      top: false,
      child: Obx(() {
        final index = c.index.value,
            count = c.watchData.value?.urls.length ?? 0;
        final page = c.currentPage.value.clamp(0, count > 0 ? count - 1 : 0);
        final mode = c.readType.value;
        final row = c.playList[index];
        final owner = ReaderPlan.owners[row]?.name;

        final chapters = Row(
          children: [
            IconButton(
              tooltip: 'Capítulo anterior',
              onPressed: index > 0 ? () => c.index.value-- : null,
              icon: const Icon(Icons.skip_previous_rounded),
            ),
            Expanded(
              child: Tooltip(
                message: 'Capítulos',
                child: TextButton(
                  onPressed:
                      onChapters ??
                      () async {
                        final next = await pickChapter(
                          context,
                          c.playList,
                          index,
                        );
                        if (next != null && !c.isClosed) c.index.value = next;
                      },
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xffedc7ff),
                  ),
                  child: Text(
                    '${[row.name, if (owner != null) owner].join("  ·  ")}   ▾',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Capítulo siguiente',
              onPressed: index + 1 < c.playList.length
                  ? () => c.index.value++
                  : null,
              icon: const Icon(Icons.skip_next_rounded),
            ),
            MenuAnchor(
              consumeOutsideTap: true,
              style: const MenuStyle(
                backgroundColor: WidgetStatePropertyAll(Colors.transparent),
                surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
                elevation: WidgetStatePropertyAll(0),
                padding: WidgetStatePropertyAll(EdgeInsets.zero),
              ),
              menuChildren: [
                readerGlass(
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final entry in const {
                          MangaReadMode.standard: 'Páginas →',
                          MangaReadMode.rightToLeft: 'Páginas ←',
                          MangaReadMode.webTonn: 'Scroll vertical',
                        }.entries)
                          Semantics(
                            selected: entry.key == mode,
                            child: SizedBox(
                              width: 184,
                              child: MenuItemButton(
                                style: ButtonStyle(
                                  shape: WidgetStatePropertyAll(
                                    RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                  ),
                                  foregroundColor: const WidgetStatePropertyAll(
                                    Colors.white,
                                  ),
                                  backgroundColor: WidgetStatePropertyAll(
                                    entry.key == mode
                                        ? const Color(0x35e3a8f8)
                                        : Colors.transparent,
                                  ),
                                ),
                                leadingIcon: Icon(
                                  entry.key == mode
                                      ? Icons.check_rounded
                                      : null,
                                  color: const Color(0xffedc7ff),
                                  size: 20,
                                ),
                                onPressed: () => c.setReadType(entry.key),
                                child: Text(entry.value),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              builder: (_, menu, _) => Tooltip(
                message: 'Modo de lectura',
                child: TextButton(
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size(44, 40),
                  ),
                  child: narrow
                      ? const Icon(Icons.auto_stories_outlined)
                      : Text(
                          mode == MangaReadMode.webTonn
                              ? 'Scroll ▾'
                              : mode == MangaReadMode.standard
                              ? 'Páginas → ▾'
                              : 'Páginas ← ▾',
                        ),
                ),
              ),
            ),
          ],
        );
        final pages = Row(
          children: [
            IconButton(
              tooltip: 'Página anterior',
              onPressed: page > 0 ? () => c.jumpPage(page - 1) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Slider(
                activeColor: const Color(0xffe3a8f8),
                inactiveColor: Colors.white24,
                value: page.toDouble(),
                max: count > 1 ? count - 1.0 : 1.0,
                onChanged: count > 1 ? (v) => c.jumpPage(v.round()) : null,
              ),
            ),
            Text(
              count == 0 ? '—' : '${page + 1} / $count',
              style: const TextStyle(color: Colors.white),
            ),
            IconButton(
              tooltip: 'Página siguiente',
              onPressed: page + 1 < count ? () => c.jumpPage(page + 1) : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        );
        return IconTheme(
          data: const IconThemeData(color: Colors.white),
          child: narrow
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [chapters, pages],
                )
              : Row(
                  children: [
                    Expanded(child: chapters),
                    Expanded(child: pages),
                  ],
                ),
        );
      }),
    ),
  );
}
