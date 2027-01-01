import 'package:jiruhub/views/widgets/anilist_retry.dart';
import 'package:jiruhub/edition.dart';
import 'reading_shelf.dart';
import 'package:jiruhub/views/achievements/showcase.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/services/app_resources.dart';
import 'package:jiruhub/views/widgets/shell/empty_section.dart';
import 'package:jiruhub/views/widgets/shell/eri_guide.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';
import 'package:jiruhub/views/pages/search/discover_grid_layout.dart';
import 'dart:async';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:hive/hive.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/pages/tracking/anilist_tracking_page.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/favorite_library.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/extension_item_card.dart';
import 'package:jiruhub/views/widgets/favorite_navigation.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/progress.dart';

class FavoritesPage extends fluent.StatefulWidget {
  const FavoritesPage({super.key, this.type});
  final ExtensionType? type;

  @override
  fluent.State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends fluent.State<FavoritesPage>
    with WidgetsBindingObserver {
  late Future<List<Favorite>> _favorites;
  FavoriteReleases _releases = const FavoriteReleases();
  late final StreamSubscription<({String package, String url, int? id})> _links;
  Map<CatalogSourceKey, int?>? _loadingLinks;
  final _sync = AniListLibrarySync.shared;
  bool _syncing = false, _syncError = false;
  List<int> _rejectedIds = const [];
  int _syncRequest = 0;
  late final _refreshTimer = VisibleRefresh(() {
    if (!_syncing) unawaited(_refreshAniList());
  });
  bool _foreground = appVisible(WidgetsBinding.instance.lifecycleState);

  bool get _showAniList =>
      widget.type == null || widget.type == ExtensionType.bangumi;

  bool _visible = true;
  bool _pendingLoad = false, _pendingSync = false, _pendingForce = false;

  void _resumeWork({bool refresh = false}) {
    if (!_visible || !_foreground) return;
    if (_pendingLoad) {
      _pendingLoad = false;
      setState(_loadFavorites);
    }
    if (_pendingSync || (refresh && !_syncing)) {
      unawaited(_refreshAniList());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);
    _refreshTimer.show(active && _foreground && _showAniList && AniListLibrarySync.connected);
    if (active == _visible) return;
    _visible = active;
    if (active) _resumeWork();
  }

  Future<void> _refreshAniList({bool force = false}) async {
    if (!_visible || !_foreground) {
      _pendingSync = true;
      _pendingForce |= force;
      return;
    }
    force |= _pendingForce;
    _pendingSync = _pendingForce = false;
    final request = ++_syncRequest;
    if (!_showAniList || !AniListLibrarySync.connected) {
      if (mounted && (_syncing || _syncError))
        setState(() => _syncing = _syncError = false);
      return;
    }
    setState(() {
      _syncing = true;
      _syncError = false;
    });
    var failed = false;
    List<int> rejectedIds = const [];
    final token = AniListProvider.anilistToken;
    try {
      final source = _favorites;
      final items = await source;
      if (!mounted ||
          token != AniListProvider.anilistToken ||
          request != _syncRequest)
        return;
      if (!identical(source, _favorites)) {
        unawaited(_refreshAniList(force: force));
        return;
      }
      if (!_visible || !_foreground) {
        _pendingForce |= force;
        _pendingSync = true;
        return;
      }
      await _sync.syncLocalFavorites(
        items
            .where((item) => item.type == ExtensionType.bangumi)
            .map(_aniListId)
            .whereType<int>(),
        force: force,
      );
    } on AniListChangesPending catch (error) {
      failed = true;
      rejectedIds = error.mediaIds;
    } catch (_) {
      failed = true;
    } finally {
      // Early exits also own the spinner until superseded by another request.
      if (mounted && request == _syncRequest) {
        setState(() {
          _syncing = false;
          _syncError = failed && token == AniListProvider.anilistToken;
          _rejectedIds = _syncError ? rejectedIds : const [];
        });
      }
    }
  }

  void _openAniList() {
    if (Platform.isAndroid) {
      Get.to<void>(() => const AniListTrackingPage());
    } else {
      router.push<void>('/settings/anilist');
    }
  }

  Future<void> _openAniListEntry(AniListLibraryEntry entry, List<Favorite> candidates) async {
    if (candidates.isNotEmpty) {
      final token = AniListProvider.anilistToken;
      final owner = AniListProvider.userid;
      final choice = await showDialog<Object>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('anilist.verify-favorite'.i18n),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${entry.title} · AniList #${entry.id}'),
                  const SizedBox(height: 12),
                  Text('anilist.verify-release'.i18n),
                  for (final item in candidates)
                    ListTile(
                      leading: const Icon(Icons.link),
                      title: Text(item.title),
                      subtitle: Text(ExtensionUtils.runtimes[item.package]?.extension.name ?? item.package),
                      onTap: () => Navigator.pop(dialog, item),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text('common.cancel'.i18n)),
            TextButton(onPressed: () => Navigator.pop(dialog, true),
              child: Text('anilist.search-other'.i18n)),
          ],
        ),
      );
      if (!mounted || choice == null || token != AniListProvider.anilistToken ||
          owner != AniListProvider.userid) {
        return;
      }
      if (choice is Favorite) {
        if (_aniListId(choice) != null) return;
        try {
          if (await DatabaseService.linkUnidentifiedFavorite(choice, entry.id)) return;
        } catch (_) {
          // Keep the original favorites if the local change did not commit.
        }
        if (mounted) {
          setState(_loadFavorites);
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(content: Text('settings.save-failed'.i18n)));
        }
        return;
      }
    }
    await SearchPage.openWork(entry.title, type: ExtensionType.bangumi, mediaId: entry.id);
  }

  int? _aniListId(Favorite item) => _releases.release(item);

  String _aniListStatus(AniListLibraryEntry entry) {
    final status = AniListProvider.mediaListStatusToTranslate(
      AniListProvider.stringToMediaListStatus(entry.status),
      AnilistType.anime,
    );
    return entry.progress > 0
        ? 'AniList · $status · ${entry.progress}'
        : 'AniList · $status';
  }

  List<Favorite>? _groupedInput;
  List<LibraryGroup>? _groupedFavorites;
  Map<String, int> _aliases = const {};

  Future<void> _loadAliases(List<Favorite> items, Future<List<Favorite>> query) async {
    bool current() => mounted && identical(_favorites, query);
    final aliases = await LibraryGroup.aliases(items, _releases, current: current);
    if (!current() || aliases.isEmpty && _aliases.isEmpty) return;
    setState(() {
      _aliases = aliases;
      _invalidateGrouping();
    });
  }

  void _invalidateGrouping() {
    _groupedInput = null;
    _groupedFavorites = null;
  }

  void _runtimeChanged() {
    if (mounted) setState(_invalidateGrouping);
  }

  List<LibraryGroup> _grouped(List<Favorite> raw) {
    if (!identical(_groupedInput, raw)) {
      _groupedFavorites = LibraryGroup.build(
        raw, _releases, _showAniList ? _sync.entries : const [], _aliases,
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
    WidgetsBinding.instance.addObserver(this);
    _loadFavorites();
    ExtensionUtils.runtimeChanges.addListener(_runtimeChanged);
    _links = DatabaseService.bindingChanges.listen((change) {
      if (!mounted || !_showAniList) return;
      final source = (package: change.package, url: change.url);
      _loadingLinks?[source] = change.id;
      setState(() {
        _releases = _releases.changed(source, change.id);
        _invalidateGrouping();
      });
    });
    _favoritesChanges = DatabaseService.db.favorites.watchLazy().listen((_) {
      if (!mounted) return;
      if (!_visible || !_foreground) {
        _pendingLoad = _pendingSync = true;
        return;
      }
      setState(_loadFavorites);
    });
    _catalogChanges = JiruHubStorage.settings.watch().listen((event) {
      if (!mounted) return;
      if (event.key == SettingKey.aniListToken) {
        _refreshTimer.show(_visible && _foreground && _showAniList && AniListLibrarySync.connected);
        if (!_visible || !_foreground) {
          _pendingLoad = _pendingSync = true;
          _pendingForce = false;
          return;
        }
        setState(_loadFavorites);
        unawaited(_refreshAniList());
      } else if (event.key == AniListLibrarySync.libraryKey ||
          event.key == AniListLibrarySync.pendingKey ||
          event.key == AniListLibrarySync.knownKey ||
          event.key == SettingKey.enableNSFW ||
          event.key == SettingKey.aniListUserId) {
        setState(_invalidateGrouping);
      } else if (event.key == UnifiedCatalogStore.bindingsKey ||
          event.key == UnifiedCatalogStore.preferencesKey) {
        // Recompute grouping/destinations using the existing query result.
        setState(() {
          if (event.key == UnifiedCatalogStore.bindingsKey) {
            _invalidateGrouping();
          }
        });
      }
    });
    AniListProvider.collectionChanges.addListener(_collectionChanged);
    unawaited(_refreshAniList());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasHidden = !_foreground;
    _foreground = appVisible(state);
    _refreshTimer.show(_foreground && _visible && _showAniList && AniListLibrarySync.connected);
    if (_foreground && wasHidden) _resumeWork(refresh: true);
  }

  void _collectionChanged() {
    if (mounted) unawaited(_refreshAniList(force: true));
  }

  void _loadFavorites() {
    final query = DatabaseService.getFavoritesByType(type: widget.type);
    if (!_showAniList) {
      _loadingLinks = null;
      _releases = const FavoriteReleases();
      _favorites = query;
      return;
    }
    final changes = _loadingLinks = <CatalogSourceKey, int?>{};
    late final Future<List<Favorite>> enriched;
    enriched = query.then((items) async {
      if (!mounted || !identical(_favorites, enriched)) return items;
      var links = await FavoriteReleases.load(items);
      if (mounted && identical(_favorites, enriched)) {
        for (final change in changes.entries) {
          links = links.changed(change.key, change.value);
        }
        _releases = links;
        unawaited(_loadAliases(items, enriched));
        _loadingLinks = null;
        _invalidateGrouping();
      }
      return items;
    });
    _favorites = enriched;
  }

  @override
  void didUpdateWidget(covariant FavoritesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.type != widget.type) {
      _refreshTimer.show(_foreground && _visible && _showAniList && AniListLibrarySync.connected);
      _loadFavorites();
      unawaited(_refreshAniList());
    }
  }

  @override
  void dispose() {
    _refreshTimer.dispose();
    WidgetsBinding.instance.removeObserver(this);
    ExtensionUtils.runtimeChanges.removeListener(_runtimeChanged);
    _favoritesChanges.cancel();
    _links.cancel();
    _catalogChanges.cancel();
    AniListProvider.collectionChanges.removeListener(_collectionChanged);
    super.dispose();
  }

  String _title(BuildContext context) => widget.type == null
      ? 'common.library'.i18n
      : FlutterI18n.translate(
          context,
          'home.favorite-all',
          translationParams: {
            'type': ExtensionUtils.typeToString(widget.type!).toLowerCase(),
          },
        );

  Widget _syncControls(BuildContext context) {
    if (!_showAniList) return const SizedBox.shrink();
    if (!AniListLibrarySync.connected) {
      return TextButton.icon(
        onPressed: _openAniList,
        icon: const Icon(Icons.link),
        label: Text('anilist.connect'.i18n),
      );
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (_syncError && _rejectedIds.isEmpty)
          AniListRetry(
            onRetry: () => _refreshAniList(force: true),
            action: 'anilist.sync-library',
            message: 'anilist.sync-error',
          )
        else ...[
          if (_syncError)
            Text(
              '${'anilist.pending-edits'.i18n} ${_rejectedIds.join(', ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          TextButton.icon(
            onPressed: _syncing ? null : () => _refreshAniList(force: true),
            icon: _syncing
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded),
            label: Text('anilist.sync-library'.i18n),
          ),
        ],
        IconButton(
          onPressed: _openAniList,
          icon: const Icon(Icons.person_outline),
          tooltip: 'anilist.title'.i18n,
        ),
      ],
    );
  }

  Widget _grid({required bool desktop}) => FutureBuilder<List<Favorite>>(
    future: _favorites,
    builder: (context, snapshot) {
      if (snapshot.hasError) return Center(child: Text('${snapshot.error}'));
      final data = snapshot.data;
      if (data == null) return const Center(child: ProgressRing());
      final groups = _grouped(data);
      if (groups.isEmpty) {
        if (_syncing) return const Center(child: ProgressRing());
        return EmptySection(
          icon: Icons.favorite_border_rounded,
          title: 'home.empty-library'.i18n,
          description: 'home.empty-library-hint'.i18n,
          action: FilledButton.icon(
            icon: const Icon(Icons.search_rounded, size: 20),
            label: Text('search.discover'.i18n),
            onPressed: () => openEriPage(context, '/search'),
          ),
        );
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final layout = DiscoverGridLayout.resolve(
            constraints.maxWidth,
            preferredColumns: CatalogDensity.of(context), textScaler: MediaQuery.textScalerOf(context),
          );
          final inset = desktop ? layout.inset : 16.0;
          final captions = groups.any((g) => g.remote != null);
          final textHeight = MediaQuery.textScalerOf(context).scale(15) * 1.35;
          return GridView.builder(
            key: PageStorageKey(('library', widget.type)),
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: layout.columns,
              mainAxisExtent: layout.cardWidth * 1.5 +
                  (desktop ? 10 + textHeight * (captions ? 2 : 1) : 0),
              crossAxisSpacing: layout.horizontalGap,
              mainAxisSpacing: layout.verticalGap,
            ),
            itemCount: groups.length,
            itemBuilder: (context, index) => _libraryCard(groups[index]),
          );
        },
      );
    },
  );

  Widget _libraryCard(LibraryGroup group) {
    final entry = group.remote;
    if (group.sources.isEmpty && entry != null) {
      return GridItemTile(
        key: ValueKey(('remote', entry.id)),
        title: entry.title,
        cover: entry.cover,
        subtitle: _aniListStatus(entry),
        onTap: () => _openAniListEntry(entry, const []),
      );
    }
    final item = group.primary;
    final target = _releases.destination(item);
    final card = ExtensionItemCard(
      key: ValueKey(('local', item.id)),
      title: group.title,
      url: target.url,
      package: target.package,
      onOpen: () => openFavorite(context, item, _releases),
      cover: group.cover,
      update: entry == null ? null : _aniListStatus(entry),
    );
    final unlinked = group.sources.where((f) => _aniListId(f) == null).toList();
    if (group.sources.length == 1 && (entry == null || unlinked.isEmpty)) return card;
    return Stack(fit: StackFit.expand, children: [
      card,
      Positioned(
        top: 6, right: 6,
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (entry != null && unlinked.isNotEmpty)
              IconButton(
                key: ValueKey(('verify', entry.id)),
                tooltip: 'anilist.verify-favorite'.i18n,
                icon: const Icon(Icons.add_link_rounded),
                onPressed: () => _openAniListEntry(entry, unlinked),
              ),
            if (group.sources.length > 1)
              PopupMenuButton<Favorite>(
                tooltip: '${group.sources.length} ${'search.sources'.i18n}',
                icon: const Icon(Icons.layers_outlined),
                onSelected: (source) => openFavorite(context, source, _releases),
                itemBuilder: (_) => [
                  for (final source in group.sources)
                    PopupMenuItem(
                      value: source,
                      child: ListTile(
                        title: Text(ExtensionUtils.runtimes[source.package]?.extension.name ?? source.package),
                        subtitle: Text(source.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                ],
              ),
          ]),
        ),
      ),
    ]);
  }

  Widget _buildAndroid(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (widget.type == null && (size.height >= 480 || size.width >= 640)) {
      return _buildDesktop(context);
    }
    return Scaffold(
      appBar: AppBar(title: Text(_title(context)), actions: [
        if (!isTvEdition && widget.type != ExtensionType.bangumi) const ReadingShelfButton(compact:true),
        if (widget.type == null) const MedalButton(compact: true),
      ]),
      body: Column(
        children: [
          if (_showAniList) _syncControls(context),
          Expanded(child: _grid(desktop: false)),
        ],
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) => Padding(
    padding: DiscoverGridLayout.panelPadding,
    child: LayoutBuilder(builder: (context, box) {
      final inset = DiscoverGridLayout.resolve(box.maxWidth).inset;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 14, inset, 14),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 8,
              children: [
                SectionHeading(_title(context)),
                Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (!isTvEdition && widget.type != ExtensionType.bangumi) ReadingShelfButton(compact: box.maxWidth < 640),
                  if (widget.type == null) MedalButton(compact: box.maxWidth < 640),
                  if (_showAniList) _syncControls(context),
                ]),
              ],
            ),
          ),
          Expanded(child: _grid(desktop: true)),
        ],
      );
    }),
  );

  @override
  Widget build(BuildContext context) => PlatformBuildWidget(
    androidBuilder: _buildAndroid,
    desktopBuilder: _buildDesktop,
  );
}
