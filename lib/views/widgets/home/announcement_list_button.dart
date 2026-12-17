import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/anime_announcement.dart';
import 'package:jiruhub/data/services/announcement_list.dart';
import 'package:jiruhub/data/services/home_catalog_presentation.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/cover.dart';

/// Lives only in the announced rail. Reuse Home's visibility and refresh
/// cadence instead of polling when the app is in the background.
class AnnouncementListButton extends StatefulWidget {
  const AnnouncementListButton({
    super.key,
    required this.catalog,
    required this.loading,
    required this.onOpen,
  });
  final HomeCatalogData catalog;
  final bool loading;
  final ValueChanged<Map<dynamic, dynamic>> onOpen;

  @override
  State<AnnouncementListButton> createState() => _AnnouncementListButtonState();
}

class _AnnouncementListButtonState extends State<AnnouncementListButton> {
  final _list = AnnouncementList(JiruHubStorage.settings);
  late final _changes = _list.box.listenable(keys: [AnnouncementList.key]);

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  @override
  void didUpdateWidget(AnnouncementListButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading != widget.loading ||
        !identical(oldWidget.catalog.announced, widget.catalog.announced)) {
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    if (widget.loading || widget.catalog.stale) return;
    // Hive's notifications must not rebuild the heading during build.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || widget.loading || widget.catalog.stale || !AnimeDiscovery.enabled) return;
    final data = widget.catalog;
    try {
      await _list.check([...data.announced, ...data.recent, ...data.trending]);
    } catch (_) {
      // Leave unread reminders intact and retry with the next catalog refresh.
    }
  }

  bool get _es =>
      (_list.box.get(SettingKey.language) ?? Localizations.localeOf(context).languageCode) == 'es';
  String t(String es, String en) => _es ? es : en;

  String _subtitle(Map<dynamic, dynamic> row) {
    final day = announcementDateLabel(row, _es);
    if (row['status'] == 'CANCELLED') return t('Se canceló el estreno', 'Premiere cancelled');
    if (AnnouncementList.released(row)) return t('Ya se estrenó', 'Now released');
    return switch (row['notice']) {
      'date' => t('Fecha de estreno · $day', 'Premiere date · $day'),
      'episodes' => t(
        '${row['episodes']} episodios confirmados',
        '${row['episodes']} episodes confirmed',
      ),
      _ => day ?? t('Fecha por confirmar', 'Date to be confirmed'),
    };
  }

  Future<void> _open() async {
    final selected = await showDialog<Map<dynamic, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('Mi lista y avisos', 'My list and reminders')),
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        content: SizedBox(
          width: 460,
          child: ValueListenableBuilder(
            valueListenable: _changes,
            builder: (context, _, child) {
              final rows = _list.entries.values.toList().reversed.toList();
              return ListView.builder(
                shrinkWrap: true,
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final row = rows[i];
                  final title = HomeCatalogPresentation.title(row, _es ? 'es' : 'en');
                  final image = row['coverImage'];
                  final unread = row['notice'] != null;
                  return ListTile(
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: SizedBox(
                        width: 38,
                        height: 54,
                        child: Cover(
                          alt: title,
                          headers: null,
                          thumbnail: true,
                          noText: true,
                          url: image is Map && image['large'] is String
                              ? image['large'] as String
                              : null,
                        ),
                      ),
                    ),
                    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      _subtitle(row),
                      style: unread
                          ? TextStyle(color: Theme.of(context).colorScheme.primary)
                          : null,
                    ),
                    trailing: Badge(
                      isLabelVisible: unread,
                      child: Icon(
                        row['reminder'] == true
                            ? Icons.notifications_active_outlined
                            : Icons.bookmark_outline,
                      ),
                    ),
                    onTap: () => Navigator.pop(ctx, row),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('Cerrar', 'Close'))),
        ],
      ),
    );
    if (selected != null && mounted) widget.onOpen(selected);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _changes,
    builder: (context, _, child) {
      final rows = _list.entries.values;
      if (rows.isEmpty) return const SizedBox.shrink();
      final unread = rows.where((row) => row['notice'] != null).length;
      return TextButton.icon(
        onPressed: _open,
        icon: Icon(
          unread > 0 ? Icons.notifications_active_outlined : Icons.bookmarks_outlined,
          size: 18,
        ),
        label: Text(
          unread > 0
              ? t('Avisos ($unread)', 'Updates ($unread)')
              : t('Mi lista (${rows.length})', 'My list (${rows.length})'),
        ),
      );
    },
  );
}
