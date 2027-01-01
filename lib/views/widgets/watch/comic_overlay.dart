import 'dart:io';
import 'package:flutter/material.dart';

import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';
import 'package:jiruhub/controllers/watch/comic_controller.dart';
import 'package:jiruhub/models/manga_setting.dart';
import 'package:jiruhub/services/reader/reader_union.dart';
import 'package:jiruhub/utils/router.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'reading_actions.dart';
import 'reader_navigation.dart';

class ComicOverlay extends StatefulWidget {
  const ComicOverlay(this.reader, this.content, {super.key});
  final ComicController reader;
  final Widget content;
  @override
  State<ComicOverlay> createState() => _ComicOverlayState();
}

class _ComicOverlayState extends State<ComicOverlay> {
  ComicController get c => widget.reader;
  bool visible = false, panel = false;
  String query = '';
  int? pointer;
  Offset? origin;
  Duration start = Duration.zero;
  final scroll = ScrollController();
  final search = TextEditingController();
  final focus = FocusNode();
  @override
  void dispose() {
    scroll.dispose();
    search.dispose();
    focus.dispose();
    super.dispose();
  }

  void toggle() {
    if (visible) focus.unfocus();
    setState(() {
      visible = !visible;
      panel = false;
    });
  }

  void chapters() {
    if (MediaQuery.sizeOf(context).height <= 380) {
      pickChapter(context, c.playList, c.index.value).then((i) {
        if (mounted && i != null) select(i);
      });
      return;
    }
    if (panel) focus.unfocus();
    setState(() {
      panel = !panel;
      query = '';
      search.clear();
    });
    if (panel)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients)
          scroll.jumpTo(
            (c.index.value * 62.0 - 64).clamp(
              0.0,
              scroll.position.maxScrollExtent,
            ),
          );
      });
  }

  void select(int i) {
    if (i < 0 || i >= c.playList.length) return;
    c.index.value = i;
    if (visible) toggle();
  }

  Widget action(IconData icon, String label, VoidCallback tap) => IconButton(
    tooltip: label,
    icon: Icon(icon, size: 21, color: Colors.white),
    onPressed: tap,
  );
  Widget header(bool small) {
    final ep = c.playList[c.index.value];
    final name = ReaderPlan.owners[ep]?.name;
    return readerGlass(
      SizedBox(
        height: 62,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              action(Icons.arrow_back_rounded, 'Volver', () {
                if (c.offline) {
                  Navigator.of(context).pop();
                } else {
                  RouterUtils.pop();
                }
              }),
              if (!small && c.cover != null)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: SizedBox(
                      width: 31,
                      height: 44,
                      child: Cover(
                        alt: c.title,
                        url: c.cover,
                        headers: null,
                        thumbnail: true,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      c.title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      [ep.name, if (name != null) name].join('  ·  '),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              action(
                Icons.bookmarks_outlined,
                'Descargas y progreso',
                () => showDialog<void>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => ReadingActions(c),
                ),
              ),
              if (Platform.isWindows ||
                  Platform.isLinux ||
                  Platform.isMacOS) ...[
                if (!small) ...[
                  action(
                    Icons.fullscreen_rounded,
                    'Alternar pantalla completa',
                    () async => windowManager.setFullScreen(
                      !await windowManager.isFullScreen(),
                    ),
                  ),
                  action(
                    Icons.remove_rounded,
                    'Minimizar',
                    windowManager.minimize,
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget chapterPanel() {
    final index = c.index.value;
    final rows = c.playList;
    final matches = [
      for (int i = 0; i < rows.length; i++)
        if (rows[i].name.toLowerCase().contains(query) ||
            (rows[i].title ?? '').toLowerCase().contains(query))
          i,
    ];
    final number = double.tryParse(query.replaceAll(',', '.'));
    if (number != null) {
      final exact = matches.indexWhere((i) => chapterNumber(rows[i]) == number);
      if (exact > 0) matches.insert(0, matches.removeAt(exact));
    }
    return readerGlass(
      Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Capítulos',
                    style: TextStyle(
                      fontSize: 16,
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Text(
                  '${rows.length}',
                  style: const TextStyle(color: Colors.white70),
                ),
                action(Icons.close, 'Cerrar lista', chapters),
              ],
            ),
            TextField(
              controller: search,
              focusNode: focus,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: Colors.white10,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                hintText: 'Buscar número o título',
                hintStyle: const TextStyle(color: Colors.white60, fontSize: 13),
                prefixIcon: const Icon(Icons.search, color: Colors.white70),
              ),
              onChanged: (s) {
                setState(() => query = s.trim().toLowerCase());
                if (scroll.hasClients) scroll.jumpTo(0);
              },
              onSubmitted: (_) {
                if (matches.isNotEmpty) select(matches.first);
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: matches.isEmpty
                  ? const Center(
                      child: Text(
                        'Sin coincidencias',
                        style: TextStyle(color: Colors.white70),
                      ),
                    )
                  : ListView.builder(
                      controller: scroll,
                      itemExtent: 62,
                      itemCount: matches.length,
                      itemBuilder: (context, k) {
                        final i = matches[k],
                            row = rows[i],
                            active = i == index;
                        final subtitle =
                            row.title ?? ReaderPlan.owners[row]?.name;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Material(
                            color: active
                                ? const Color(0x558961b4)
                                : Colors.white10,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                              side: BorderSide(
                                color: active
                                    ? const Color(0xffecafff)
                                    : Colors.white12,
                              ),
                            ),
                            child: InkWell(
                              onTap: () => select(i),
                              borderRadius: BorderRadius.circular(11),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            row.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (subtitle != null)
                                            Text(
                                              subtitle,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white60,
                                                fontSize: 12,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if (active)
                                      const Icon(
                                        Icons.check_circle_rounded,
                                        color: Color(0xffecafff),
                                        size: 18,
                                      ),
                                  ],
                                ),
                              ),
                            ),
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

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final small = box.maxWidth < 720;
      final inset = small ? 6.0 : 14.0;
      return Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              if (pointer != null || e.buttons != 1) {
                origin = null;
                return;
              }
              pointer = e.pointer;
              origin = e.localPosition;
              start = e.timeStamp;
            },
            onPointerCancel: (_) {
              pointer = null;
              origin = null;
            },
            onPointerMove: (e) {
              if (origin != null && (e.localPosition - origin!).distance > 9) {
                origin = null;
                if (visible) toggle();
              }
            },
            onPointerSignal: (_) {
              if (visible) toggle();
            },
            onPointerUp: (e) {
              if (e.pointer != pointer) return;
              pointer = null;
              if (origin == null || (e.timeStamp - start).inMilliseconds > 400)
                return;
              origin = null;
              final x = e.localPosition.dx / box.maxWidth;
              if (visible || x >= .3 && x <= .7 || c.error.value.isNotEmpty) {
                toggle();
                return;
              }
              final next =
                  (x > .7) != (c.readType.value == MangaReadMode.rightToLeft);
              if (next) {
                c.nextPage();
              } else {
                c.previousPage();
              }
            },
            child: widget.content,
          ),
          if (visible)
            SafeArea(
              child: Stack(
                children: [
                  Positioned(
                    top: inset,
                    left: inset,
                    right: inset,
                    child: Obx(() => header(small)),
                  ),
                  Positioned(
                    bottom: inset,
                    left: inset,
                    right: inset,
                    child: readerGlass(
                      ReaderNavigation(c, onChapters: chapters, narrow: small),
                    ),
                  ),
                  if (panel && box.maxHeight > 380)
                    Positioned(
                      left: inset,
                      top: inset + 72,
                      bottom: inset + (small ? 112 : 64),
                      width: small ? box.maxWidth - 2 * inset : 300,
                      child: Obx(chapterPanel),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
