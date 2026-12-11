import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

class ExtensionItemCard extends StatefulWidget {
  const ExtensionItemCard({
    super.key,
    required this.title,
    required this.url,
    required this.package,
    this.cover,
    this.update,
    this.headers,
    this.canOpen,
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
  final bool thumbnail;
  final SearchCatalogHint? catalogHint;

  @override
  State<ExtensionItemCard> createState() => _ExtensionItemCardState();
}

class _ExtensionItemCardState extends State<ExtensionItemCard> {
  bool _opening = false;
  String get _tag => DiscoverNavigation.detailTag(widget.package, widget.url);
  bool get _canOpen => !_opening && (widget.canOpen?.call() ?? true) &&
      DiscoverNavigation.valid(widget.package) && DiscoverNavigation.valid(widget.url);
  Widget _buildAndroid(BuildContext context) {
    return Hero(
      tag: _tag,
      child: GridItemTile(
        title: widget.title,
        cover: widget.cover,
        subtitle: widget.update,
        headers: widget.headers,
        thumbnail: widget.thumbnail,
        onTap: () async {
          if (!_canOpen) return;
          _opening = true;
          try {
            await Get.to<void>(DetailPage(url: widget.url, package: widget.package,
              tag: _tag, searchCatalogHint: widget.catalogHint));
          } finally {
            _opening = false;
          }
        },
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return GridItemTile(
      title: widget.title,
      cover: widget.cover,
      subtitle: widget.update,
      headers: widget.headers,
        thumbnail: widget.thumbnail,
      onTap: () async {
        if (!_canOpen) return;
        final location = DiscoverNavigation.detailLocation(widget.package, widget.url);
        if (location == null) return;
        _opening = true;
        try {
          await router.push<void>(location, extra: widget.catalogHint);
        } finally {
          _opening = false;
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
