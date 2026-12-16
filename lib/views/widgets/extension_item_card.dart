import 'package:flutter/material.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

class ExtensionItemCard extends StatelessWidget {
  const ExtensionItemCard({
    super.key,
    required this.title,
    required this.url,
    required this.package,
    this.cover,
    this.update,
    this.headers,
    this.canOpen,
    this.onOpen,
    this.thumbnail = false,
    this.catalogHint,
  });
  final String title;
  final String? cover;
  final String? update;
  final String url;
  final String package;
  final Map<String, String>? headers;
  final bool Function()? canOpen;
  final VoidCallback? onOpen;
  final bool thumbnail;
  final SearchCatalogHint? catalogHint;

  void _open(BuildContext context) {
    if (canOpen?.call() == false) return;
    if (onOpen case final callback?) {
      callback();
      return;
    }
    DetailPage.open(context, package: package, url: url, hint: catalogHint);
  }

  Widget _card(BuildContext context) => GridItemTile(
    title: title, cover: cover, subtitle: update, headers: headers,
    thumbnail: thumbnail, onTap: () => _open(context),
  );

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: (context) => Hero(
        tag: DiscoverNavigation.detailTag(package, url), child: _card(context),
      ),
      desktopBuilder: _card,
    );
  }
}
