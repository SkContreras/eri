import 'package:jiruhub/views/tv/tv_sections.dart';
import 'package:jiruhub/views/tv/tv_catalog.dart';
import 'package:jiruhub/views/tv/tv_navigation.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/widgets/music/music_workspace.dart';
import 'package:jiruhub/views/community/social_bar.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/widgets/shell/mobile_frame.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/views/widgets/shell/desktop_toolbar.dart';
import 'package:jiruhub/views/widgets/shell/eri_guide.dart';
import 'package:jiruhub/views/pages/downloads_page.dart';
import 'package:jiruhub/views/pages/identify_anime_page.dart';
import 'dart:async';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';
import 'package:jiruhub/views/widgets/shell/window_geometry.dart';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:jiruhub/views/pages/extension/extension_page.dart';
import 'package:jiruhub/views/pages/extension/extension_repo_page.dart';
import 'package:jiruhub/views/pages/favorites_page.dart';
import 'package:jiruhub/views/pages/home_page.dart';
import 'package:jiruhub/views/pages/music_library_page.dart';
import 'package:jiruhub/views/pages/news_page.dart';
import 'package:jiruhub/views/widgets/home/initial_setup.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/pages/settings/settings_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:window_manager/window_manager.dart';

class DesktopMainPage extends StatefulWidget {
  const DesktopMainPage({
    super.key,
    required this.child,
    required this.shellContext,
    required this.state,
  });

  final Widget child;
  final BuildContext? shellContext;
  final GoRouterState state;

  @override
  State<DesktopMainPage> createState() => _DesktopMainPageState();
}

class _DesktopMainPageState extends State<DesktopMainPage> with WindowListener {
  late MainController c;
  final _social = GlobalKey<SocialBarState>();
  final _searchFocus = FocusNode();
  bool? _railPreference;
  bool get _canExpand => MediaQuery.sizeOf(context).width >= 1024;
  bool get _expanded =>
      _canExpand &&
      (_railPreference ??
          (MediaQuery.sizeOf(context).width >= 1180 &&
              desktopTabs.contains(widget.state.uri.path)));
  void _help() => showEriGuide(_social.currentContext ?? context);

  @override
  void initState() {
    DesktopRoom.shared.enabled = true;
    c = Get.put(MainController());
    if (JiruHubStorage.getSetting(SettingKey.autoCheckUpdate) == true) {
      ApplicationUtils.checkUpdate(context);
    }
    windowManager.addListener(this);
    super.initState();
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    DesktopRoom.shared.enabled = false;
    windowManager.removeListener(this);
    _geometry.dispose();
    super.dispose();
  }

  void _go(int i) {
    if (widget.state.uri.toString() == desktopTabs[i] && !router.canPop()) {
      return;
    }
    c.changeTab(i);
    router.go(desktopTabs[i]);
  }

  @override
  Widget build(BuildContext context) {
    final palette = Get.find<PaletteController>();
    final base = Theme.of(context);
    return EriGuideHost(
      openRoom: () => _social.currentState?.openRoom(),
      child: EriShortcuts(
        searchFocus: _searchFocus,
        onGuide: _help,
        onDiscover: () => _go(1),
        child: Material(
          type: MaterialType.transparency,
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white),
            child: Column(
              children: [
                Obx(
                  () => Theme(
                    data: palette.chrome.materialTheme(base),
                    child: _titleBar(context),
                  ),
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Obx(() {
                        // Always subscribe before selecting the route-derived value.
                        final fallback = c.selectedTab.value;
                        final routeIndex = desktopTabs.indexOf(
                          widget.state.uri.path,
                        );
                        return DesktopSideRail(
                          selected: routeIndex >= 0 ? routeIndex : fallback,
                          onSelect: _go,
                          expanded: _expanded,
                        );
                      }),
                      Expanded(
                        child: MusicWorkspace(
                          libraryVisible: musicLibraryVisible(router),
                          openLibrary: () => _go(desktopTabs.indexOf('/music')),
                          child: widget.child,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _titleBar(BuildContext context) => DesktopToolbar(
    actions: Obx(
      () => Row(mainAxisSize: MainAxisSize.min, children: [...c.actions]),
    ),
    social: SocialBar(key: _social),
    caption: const WindowCaption(
      brightness: Brightness.dark,
      backgroundColor: Colors.transparent,
    ),
    searchFocus: _searchFocus,
    onGuide: _help,
    expanded: _expanded,
    toggleRail: _canExpand
        ? () => setState(() => _railPreference = !_expanded)
        : null,
    onSearch: (query) =>
        openEriPage(context, DiscoverNavigation.searchLocation(query)),
    onBack:
        router.routerDelegate.currentConfiguration.matches.any(
          (match) => match is ImperativeRouteMatch,
        )
        ? () {
            if (router.canPop()) context.pop();
          }
        : null,
  );

  final _geometry = WindowGeometry(
    read: () => windowManager.getBounds(),
    write: (size, position) async {
      final box = JiruHubStorage.settings;
      final changes = <String, String>{
        if (size != null && box.get(SettingKey.windowSize) != size)
          SettingKey.windowSize: size,
        if (position != null && box.get(SettingKey.windowPosition) != position)
          SettingKey.windowPosition: position,
      };
      if (changes.isNotEmpty) await box.putAll(changes);
    },
  );

  @override
  void onWindowResize() {
    _geometry.schedule(size: true);
  }

  @override
  void onWindowMove() {
    _geometry.schedule(position: true);
  }

  @override
  void onWindowClose() {
    unawaited(_geometry.flush());
  }
}

class DesktopSideRail extends StatelessWidget {
  const DesktopSideRail({
    super.key,
    required this.selected,
    required this.onSelect,
    this.expanded = false,
    this.mobile = false,
  });
  final int selected;
  final ValueChanged<int> onSelect;
  final bool expanded;
  final bool mobile;

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PaletteController>();
    final es = eriSpanish(context);
    String t(String a, String b) => es ? a : b;
    String label(String key, String a, String b) {
      final translated = key.i18n;
      return translated == key ? t(a, b) : translated;
    }

    return Container(
      width: expanded ? 204 : 72,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x57201d2c), Color(0x92080710)],
        ),
        border: Border(right: BorderSide(color: Color(0x30ffffff))),
      ),
      child: RepaintBoundary(
        child: Obx(() {
          final accent = pc.chrome.accentSoft;
          Widget item(
            IconData icon,
            int index,
            String text, {
            String? tooltip,
          }) {
            final destination = mobile
                ? mobileDestinations.indexOf(desktopTabs[index])
                : index;
            if (destination < 0) return const SizedBox.shrink();
            final active = selected == destination || (!mobile && index == 9 && selected == 10);
            final foreground = active
                ? Color.lerp(accent, Colors.white, .18)!
                : const Color(0xffd7d7e4);
            return Semantics(
              selected: active,
              button: true,
              child: Tooltip(
                message: tooltip ?? text,
                excludeFromSemantics: true,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: expanded ? 12 : 11,
                    vertical: mobile ? 2 : 4,
                  ),
                  child: Material(
                    color: active
                        ? accent.withValues(alpha: .14)
                        : Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                      side: active
                          ? BorderSide(color: accent.withValues(alpha: .32))
                          : BorderSide.none,
                    ),
                    child: InkWell(
                      onTap: () {
                        if (mobile) Scaffold.maybeOf(context)?.closeDrawer();
                        onSelect(destination);
                      },
                      borderRadius: BorderRadius.circular(13),
                      child: SizedBox(
                        height: mobile ? 46 : 42,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (expanded) const SizedBox(width: 14),
                            Icon(
                              icon,
                              size: 21,
                              color: foreground,
                              semanticLabel: expanded ? null : text,
                            ),
                            if (expanded) ...[
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  text,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: foreground,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              if (active)
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: accent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              const SizedBox(width: 13),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          Widget group(String text) => expanded
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(25, 14, 8, 6),
                  child: Text(
                    text.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xffc0c0d3),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5,
                    ),
                  ),
                )
              : const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Divider(height: 16, color: Colors.white12),
                );
          return LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              primary: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (expanded)
                          group(t('Explorar', 'Explore'))
                        else
                          const SizedBox(height: 12),
                        item(
                          Icons.home_outlined,
                          0,
                          label('common.home', 'Inicio', 'Home'),
                        ),
                        item(
                          Icons.search_rounded,
                          1,
                          label('search.discover', 'Descubrir', 'Discover'),
                        ),
                        item(
                          Icons.image_search_rounded,
                          6,
                          t('Identificar', 'Identify'),
                          tooltip: t('Identificar anime', 'Identify anime'),
                        ),
                        item(
                          Icons.newspaper_outlined,
                          9,
                          t('Comunidad', 'Community'),
                          tooltip: t(
                            'Comunidad y noticias',
                            'Community and news',
                          ),
                        ),
                        group(t('Mi espacio', 'My space')),
                        item(
                          Icons.favorite_outline_rounded,
                          7,
                          label(
                            'common.library',
                            'Mi biblioteca',
                            'My library',
                          ),
                        ),
                        item(
                          Icons.library_music_outlined,
                          8,
                          t('Música', 'Music'),
                          tooltip: label(
                            'music.library',
                            'Biblioteca de música',
                            'Music library',
                          ),
                        ),
                        item(
                          Icons.download_outlined,
                          5,
                          t('Descargas', 'Downloads'),
                        ),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        group(t('Herramientas', 'Tools')),
                        item(
                          Icons.grid_view_rounded,
                          2,
                          label(
                            'common.extension',
                            'Extensiones',
                            'Extensions',
                          ),
                        ),
                        if (!isStoreEdition)
                          item(
                            Icons.inventory_2_outlined,
                            3,
                            t('Repositorio', 'Repository'),
                            tooltip: label(
                              'common.extension-repo',
                              'Repositorio de extensiones',
                              'Extension repository',
                            ),
                          ),
                        item(
                          Icons.settings_outlined,
                          4,
                          label('common.settings', 'Ajustes', 'Settings'),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class AndroidMainPage extends fluent.StatefulWidget {
  const AndroidMainPage({super.key});

  @override
  fluent.State<AndroidMainPage> createState() => _AndroidMainPageState();
}

class _AndroidMainPageState extends fluent.State<AndroidMainPage> {
  late MainController c;

  final _mobileSocial = GlobalKey<SocialBarState>();

  void _browseRoom(PartyDestination? target) {
    if (!mounted) return;
    final room = DesktopRoom.shared;
    final old = room.mobileDetail;
    room.mobileDetail = null;
    if (old != null && old.isActive) old.navigator?.removeRoute(old);
    if (target == null) {
      c.changeTab(0);
      return;
    }
    final location = DiscoverNavigation.detailLocation(target.package, target.detail);
    if (location == null) return;
    Navigator.of(context).push<void>(MaterialPageRoute(
      settings: RouteSettings(name: location),
      builder: (_) => DetailPage(package: target.package, url: target.detail, tag: location),
    ));
  }

  @override
  void dispose() {
    if (!isTvEdition && DesktopRoom.shared.mobileBrowse == _browseRoom) {
      DesktopRoom.shared
        ..mobileBrowse = null
        ..mobileDetail = null
        ..enabled = false;
    }
    super.dispose();
  }

  final pages = const [
    HomePage(),
    SearchPage(),
    ExtensionPage(),
    SettingsPage(),
    DownloadsPage(),
    IdentifyAnimePage(),
    FavoritesPage(),
    MusicLibraryPage(),
    NewsPage(),
    ExtensionRepoPage(),
  ];

  @override
  void initState() {
    c = Get.put(MainController());
    if (!isTvEdition) {
      DesktopRoom.shared
        ..enabled = true
        ..mobileBrowse = _browseRoom;
    }
    if (!isTvEdition && !SetupHome.pending && JiruHubStorage.getSetting(SettingKey.autoCheckUpdate) == true) {
      ApplicationUtils.checkUpdate(context);
    }
    super.initState();
  }

  Widget _body() {
    final index = c.selectedTab.value;
    if (isTvEdition) {
      final section = switch (index) {
        1 => const TvCatalog(),
        2 => const TvSources(),
        3 => const TvSettings(),
        6 => const TvLibrary(),
        _ => const HomePage(),
      };
      // Reload favorites on each visit. Only keep the two frequently used tabs.
      return RetainedTabs(index: index, retain: const {0, 1}, child: section);
    }
    final search = c.mobileSearch.value;
    final page = index == 1 && search != null
        ? SearchPage(initialQuery: search.query, initialType: search.type,
            initialMediaId: search.id, searchRevision: search.revision)
        : pages[index];
    return RetainedTabs(index: index, retain: const {0, 1, 6}, child: page);
  }

  @override
  Widget build(BuildContext context) {
    if (isTvEdition) {
      return Obx(() => TvShell(index: c.selectedTab.value, onSelect: c.changeTab, child: _body()));
    }
    return SetupHome(home: EriGuideHost(
      openRoom: () => _mobileSocial.currentState?.openRoom(),
      child: Builder(builder: (shell) => Obx(() {
      final index = c.selectedTab.value;
      return EriMobileFrame(
        social: SocialBar(key: _mobileSocial, mobile: true),
        selected: index,
        onSelect: c.changeTab,
        onSearch: c.searchMobile,
        onGuide: () => showEriGuide(shell),
        onAdd: () => chooseFirstSource(context),
        rail: (expanded) => DesktopSideRail(
          selected: index,
          onSelect: c.changeTab,
          expanded: expanded,
          mobile: true,
        ),
        child: _body(),
      );
    }))));
  }
}
