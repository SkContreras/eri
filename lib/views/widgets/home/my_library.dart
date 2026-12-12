import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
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

  @override
  void refreshRows({bool force = false}) {
    _rows.update(widget.favorites,
      signature: (f) => (f.id, f.package, f.url, f.type, f.title, f.cover, f.date),
      project: (rows) {
        final sorted = List<Favorite>.of(rows)
          ..sort((a, b) => b.date.compareTo(a.date));
        return UnifiedCatalogStore.collapse(sorted,
          type: (f) => f.type, source: (f) => (package: f.package, url: f.url));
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
            final target=UnifiedCatalogStore.playableDestination(item.package,item.url);
            return HomeMediaPoster(key:ValueKey((item.package,item.url)),
              sourcePackage:item.package,sourceUrl:item.url,
              title:item.title,cover:item.cover,storedArtwork:true,
              onTap: () => DetailPage.open(context,
                  package: target.package, url: target.url));
          }),
    ]);
  }
}
