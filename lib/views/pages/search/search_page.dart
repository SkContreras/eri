import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/router/router.dart';
import 'extension_searcher_page.dart';
import 'unified_catalog.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initialQuery});
  final String? initialQuery;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final SearchPageController c;
  late final TextEditingController _query;

  @override
  void initState() {
    super.initState();
    c = Get.put(SearchPageController());
    _query = TextEditingController(text: widget.initialQuery ?? c.search.value);
    if (widget.initialQuery != null) c.search.value = _query.text;
    c.isPageOpen = true;
    if (c.needRefresh) c.getRuntime(type: c.cuurentExtensionType.value);
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialQuery != oldWidget.initialQuery && widget.initialQuery != null) {
      _query.text = widget.initialQuery!;
      c.search.value = _query.text;
    }
  }

  @override
  void dispose() {
    _query.dispose();
    c.pause();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = Obx(() => UnifiedCatalog(
      sources: c.searchResultList.toList(),
      query: c.search.value,
      type: c.cuurentExtensionType.value,
      controller: _query,
      cachedMedia: AnimeDiscovery.cachedCatalogMedia,
      onSearch: (value) => c.search.value = value.trim(),
      onType: (type) => c.getRuntime(type: type),
      onMore: c.loadMore,
      onRetry: c.retryFailed,
      canOpenSource: c.canOpenSource,
      accessChanges: c.accessChanges,
      onSource: (package) {
        if (!c.canOpenSource(package)) return;
        if (Platform.isAndroid) {
          Get.to<void>(ExtensionSearcherPage(package: package, keyWord: c.search.value));
        } else {
          router.push(Uri(path: '/search_extension', queryParameters: {
            'package': package, 'keyWord': c.search.value,
          }).toString());
        }
      },
    ));
    return Platform.isAndroid ? Scaffold(body: SafeArea(child: catalog)) : catalog;
  }
}
