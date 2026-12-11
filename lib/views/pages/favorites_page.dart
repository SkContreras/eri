import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/extension_item_card.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/progress.dart';

class FavoritesPage extends fluent.StatefulWidget {
  const FavoritesPage({super.key, this.type});
  final ExtensionType? type;

  @override
  fluent.State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends fluent.State<FavoritesPage> {
  late Future<List<Favorite>> _favorites;
  List<Favorite>? _groupedInput;
  List<Favorite>? _groupedFavorites;

  void _invalidateGrouping() {
    _groupedInput = null;
    _groupedFavorites = null;
  }

  void _runtimeChanged() {
    if (mounted) setState(_invalidateGrouping);
  }

  List<Favorite> _grouped(List<Favorite> raw) {
    if (!identical(_groupedInput, raw)) {
      _groupedFavorites = UnifiedCatalogStore.collapse(
        raw,
        type: (f) => f.type,
        source: (f) => (package: f.package, url: f.url),
      );
      _groupedInput = raw;
    }
    return _groupedFavorites!;
  }
  late final StreamSubscription<void> _favoritesChanges;
  late final StreamSubscription<BoxEvent> _catalogChanges;

  @override
  void initState() {
    super.initState();
    _loadFavorites();
    ExtensionUtils.runtimeChanges.addListener(_runtimeChanged);
    _favoritesChanges = DatabaseService.db.favorites.watchLazy().listen((_) {
      if (mounted) setState(_loadFavorites);
    });
    _catalogChanges = JiruHubStorage.settings.watch().listen((event) {
      if (mounted &&
          (event.key == UnifiedCatalogStore.bindingsKey ||
              event.key == UnifiedCatalogStore.preferencesKey)) {
        // Recompute grouping/destinations using the existing query result.
        setState(() {
          if (event.key == UnifiedCatalogStore.bindingsKey) {
            _invalidateGrouping();
          }
        });
      }
    });
  }

  void _loadFavorites() {
    _favorites = DatabaseService.getFavoritesByType(type: widget.type);
  }

  @override
  void didUpdateWidget(covariant FavoritesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.type != widget.type) _loadFavorites();
  }

  @override
  void dispose() {
    ExtensionUtils.runtimeChanges.removeListener(_runtimeChanged);
    _favoritesChanges.cancel();
    _catalogChanges.cancel();
    super.dispose();
  }

  Widget _buildAndroid(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.type == null
              ? 'Mi biblioteca'
              : FlutterI18n.translate(
                  context,
                  "home.favorite-all",
                  translationParams: {
                    "type": ExtensionUtils.typeToString(widget.type!)
                        .toLowerCase(),
                  },
                ),
        ),
      ),
      body: FutureBuilder(
        future: _favorites,
        builder: ((context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text("${snapshot.error}"));
          }

          if (!snapshot.hasData) {
            return const SizedBox(
              height: 300,
              child: Center(child: ProgressRing()),
            );
          }
          final data = _grouped(snapshot.data!);

          if (data.isEmpty) {
            return Center(child: Text("common.no-result".i18n));
          }
          return LayoutBuilder(
            builder: (context, constraints) => GridView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: (constraints.maxWidth ~/ 120)
                    .clamp(1, 100)
                    .toInt(),
                childAspectRatio: 0.7,
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
              ),
              itemCount: data.length,
              itemBuilder: (context, index) {
                final item = data[index];
                final target = UnifiedCatalogStore.playableDestination(
                  item.package,
                  item.url,
                );
                return ExtensionItemCard(
                  title: item.title,
                  url: target.url,
                  package: target.package,
                  cover: item.cover,
                );
              },
            ),
          );
        }),
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                flex: 2,
                child: Text(
                  widget.type == null
                      ? 'Mi biblioteca'
                      : FlutterI18n.translate(
                          context,
                          "home.favorite-all",
                          translationParams: {
                            "type": ExtensionUtils.typeToString(widget.type!)
                                .toLowerCase(),
                          },
                        ),
                  style: fluent.FluentTheme.of(context).typography.subtitle,
                ),
              ),
              const Spacer(),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: FutureBuilder(
              future: _favorites,
              builder: ((context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text(snapshot.error.toString()));
                }

                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final data = _grouped(snapshot.data!);

                return LayoutBuilder(
                  builder: ((context, constraints) => GridView.builder(
                    padding: const EdgeInsets.only(right: 8, bottom: 8, top: 8),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: (constraints.maxWidth ~/ 160)
                          .clamp(1, 100)
                          .toInt(),
                      childAspectRatio: 0.6,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                    ),
                    itemCount: data.length,
                    itemBuilder: (context, index) {
                      final item = data[index];
                      final target = UnifiedCatalogStore.playableDestination(
                        item.package,
                        item.url,
                      );
                      return ExtensionItemCard(
                        title: item.title,
                        url: target.url,
                        package: target.package,
                        cover: item.cover,
                      );
                    },
                  )),
                );
              }),
            ),
          ),
        ],
      ),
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
