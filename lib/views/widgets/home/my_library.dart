import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/favorite.dart';
import 'dart:async';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/widgets/home/home_section_header.dart';
import 'home_media_poster.dart';
import 'home_collapsed_rows.dart';

class MyLibrary extends StatefulWidget {
  const MyLibrary({super.key, required this.favorites});
  final List<Favorite> favorites;

  @override
  State<MyLibrary> createState() => _MyLibraryState();
}

class _MyLibraryState extends State<MyLibrary>
    with HomeCatalogRowsState<MyLibrary> {
  final _rows = HomeCollapsedRows<Favorite>();
  FavoriteReleases _releases = const FavoriteReleases();
  StreamSubscription<BoxEvent>? _account;
  StreamSubscription<({String package, String url, int? id})>? _links;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    try {
      _account = JiruHubStorage.settings.watch().listen((event) {
        if (mounted && const {
          AniListLibrarySync.libraryKey, AniListLibrarySync.pendingKey,
          AniListLibrarySync.knownKey, SettingKey.aniListToken,
          SettingKey.aniListUserId, SettingKey.enableNSFW,
        }.contains(event.key)) {
          setState(() => refreshRows(force: true));
        }
      });
      _links = DatabaseService.bindingChanges.listen((change) {
        if (mounted && widget.favorites.any((row) =>
            row.package == change.package && row.url == change.url)) {
          _readLinks();
        }
      });
      _readLinks();
    } catch (_) {
      // A local rail can be rendered before storage has been initialized.
    }
  }

  Future<void> _readLinks() async {
    final generation = ++_generation;
    try {
      final next = await FavoriteReleases.load(widget.favorites);
      if (!mounted || generation != _generation) return;
      setState(() {
        _releases = next;
        refreshRows(force: true);
      });
    } catch (_) {
      // Keep the local rows visible if optional metadata is unavailable.
    }
  }

  @override
  void didUpdateWidget(covariant MyLibrary oldWidget) {
    final previous = _rows.items;
    super.didUpdateWidget(oldWidget);
    if (_links != null && !identical(previous, _rows.items)) _readLinks();
  }

  @override
  void dispose() {
    _links?.cancel();
    _account?.cancel();
    super.dispose();
  }

  @override
  void refreshRows({bool force = false}) {
    _rows.update(widget.favorites,
      signature: (f) => (f.id, f.package, f.url, f.type, f.title, f.cover, f.date),
      project: (rows) {
        final sorted = List<Favorite>.of(rows)
          ..sort((a, b) => b.date.compareTo(a.date));
        return _releases.visible(sorted);
      },
      force: force,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _rows.items;
    final pc = Get.find<PaletteController>();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Obx(() => HomeSectionHeader(label: 'home.saved-label'.i18n, title: 'common.library'.i18n,
          accent: pc.palette.value.accent, onMore: () => router.push('/favorites'))),
        const SizedBox(height: 14),
        if (items.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text('home.empty-library'.i18n,
              style: const TextStyle(color: Colors.white60)))
        else
          HomePosterRail(itemCount:items.length,itemBuilder:(context,i){
            final item=items[i];
            final target = _releases.destination(item);
            return HomeMediaPoster(key:ValueKey((item.package,item.url)),
              sourcePackage:item.package,sourceUrl:item.url,
              title:item.title,cover:item.cover,storedArtwork:true,
              onTap: () => DetailPage.open(context,
                  package: target.package, url: target.url));
          }),
    ]);
  }
}
