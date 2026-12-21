import 'package:jiruhub/views/tv/tv_sections.dart';
import 'package:jiruhub/views/tv/tv_catalog.dart';
import 'package:jiruhub/views/tv/tv_navigation.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/widgets/music/music_workspace.dart';
import 'package:jiruhub/views/community/social_bar.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/views/widgets/shell/eri_wordmark.dart';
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
import 'package:jiruhub/views/pages/favorites_page.dart';
import 'package:jiruhub/views/pages/home_page.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/pages/settings/settings_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/layout.dart';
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

  @override
  void initState() {
    DesktopRoom.shared.enabled=true;
    c = Get.put(MainController());
    if (JiruHubStorage.getSetting(SettingKey.autoCheckUpdate) == true) {
      ApplicationUtils.checkUpdate(context);
    }
    windowManager.addListener(this);
    super.initState();
  }

  @override
  void dispose() {
    DesktopRoom.shared.enabled=false;
    windowManager.removeListener(this);
    _geometry.dispose();
    super.dispose();
  }

  void _go(int i) {
    if (widget.state.uri.toString() == desktopTabs[i] && !router.canPop()) return;
    c.changeTab(i);
    router.go(desktopTabs[i]);
  }

  @override
  Widget build(BuildContext context) {
    final palette = Get.find<PaletteController>();
    final base = Theme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: Column(
          children: [
            Obx(() => Theme(
              data: palette.chrome.materialTheme(base),
              child: _titleBar(context),
            )),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Obx(() {
                    // Always subscribe before selecting the route-derived value.
                    final fallback = c.selectedTab.value;
                    final routeIndex = desktopTabs.indexOf(widget.state.uri.path);
                    return DesktopSideRail(
                      selected: routeIndex >= 0 ? routeIndex : fallback,
                      onSelect: _go,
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
    );
  }

  Widget _titleBar(BuildContext context) => SizedBox(
        height: 56,
        child: Row(
          children: [
            const SizedBox(width: 18),
            if (router.routerDelegate.currentConfiguration.matches
                .any((match) => match is ImperativeRouteMatch)) ...[
              IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back_rounded, size: 22),
                onPressed: () { if (router.canPop()) context.pop(); },
              ),
              const SizedBox(width: 8),
            ],
            const Expanded(
              child: DragToMoveArea(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: EriWordmark(),
                ),
              ),
            ),
            Obx(() => Row(children: [...c.actions])),
            const SocialBar(),
            const SizedBox(
              width: 138,
              height: 56,
              child: WindowCaption(
                brightness: Brightness.dark,
                backgroundColor: Colors.transparent,
              ),
            ),
          ],
        ),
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
  const DesktopSideRail({super.key, required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PaletteController>();
    return Container(
      width: 64,
      margin: const EdgeInsets.fromLTRB(10, 4, 0, 12),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: RepaintBoundary(
          child: Obx(() {
            final p = pc.chrome;
            Widget item(IconData icon, int i, String label) => _RailButton(
                  icon: icon,
                  label: label,
                  active: selected == i,
                  accent: p.accent,
                  onTap: () => onSelect(i),
                );
            return DecoratedBox(
              decoration: BoxDecoration(
                color: p.surface.withValues(alpha: .82),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white.withValues(alpha: .08)),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final destinations = Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      item(Icons.home_outlined, 0, 'common.home'.i18n),
                      item(Icons.favorite_outline_rounded, 7, 'common.library'.i18n),
                      item(Icons.library_music_outlined, 8, 'music.library'.i18n),
                      item(Icons.search_rounded, 1, 'search.discover'.i18n),
                      item(Icons.newspaper_outlined, 9, sceneText(context, 'Comunidad y noticias', 'Community and news')),
                      item(Icons.image_search_rounded, 6, sceneText(context,'Identificar anime','Identify anime')),
                      item(Icons.download_outlined, 5, downloadsText(context,'Descargas','Downloads')),
                    ],
                  );
                  final tools = Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(height: 1, width: 28,
                          color: Colors.white.withValues(alpha: .12)),
                      const SizedBox(height: 8),
                      item(Icons.grid_view_rounded, 2, 'common.extension'.i18n),
                      if (!isStoreEdition) item(Icons.inventory_2_outlined, 3, 'common.extension-repo'.i18n),
                      item(Icons.settings_outlined, 4, 'common.settings'.i18n),
                      const SizedBox(height: 10),
                    ],
                  );
                  // Keep every option reachable in short floating windows.
                  if (constraints.maxHeight < 240) {
                    return SingleChildScrollView(
                      primary: false,
                      child: Column(children: [destinations, tools]),
                    );
                  }
                  return Column(
                    children: [
                      SizedBox(height: constraints.maxHeight < 485 ? 4 : 10),
                      Expanded(child: SingleChildScrollView(
                        primary: false, child: destinations,
                      )),
                      tools,
                    ],
                  );
                },
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 64,
        height: 50,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (active)
              Positioned(
                left: 0,
                child: Container(
                  width: 3,
                  height: 26,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(3),
                    boxShadow: [
                      BoxShadow(color: accent.withValues(alpha: .8), blurRadius: 10),
                    ],
                  ),
                ),
              ),
            Semantics(
              selected: active,
              child: Tooltip(
                message: label,
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: active ? accent.withValues(alpha: .16) : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: active ? accent.withValues(alpha: .55) : Colors.transparent,
                    ),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: onTap,
                      child: Icon(icon, size: 22,
                          color: active ? Colors.white : const Color(0xFFC2C6D7)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

class AndroidMainPage extends fluent.StatefulWidget {
  const AndroidMainPage({super.key});

  @override
  fluent.State<AndroidMainPage> createState() => _AndroidMainPageState();
}

class _AndroidMainPageState extends fluent.State<AndroidMainPage> {
  late MainController c;

  final pages = const [
    HomePage(),
    SearchPage(),
    ExtensionPage(),
    SettingsPage(),
    DownloadsPage(),
    IdentifyAnimePage(),
    FavoritesPage(),
  ];

  @override
  void initState() {
    c = Get.put(MainController());
    if (!isTvEdition && JiruHubStorage.getSetting(SettingKey.autoCheckUpdate) == true) {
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
    return RetainedTabs(index: index, retain: const {0, 1, 6}, child: pages[index]);
  }

  @override
  Widget build(BuildContext context) {
    if (isTvEdition) {
      return Obx(() => TvShell(index: c.selectedTab.value, onSelect: c.changeTab, child: _body()));
    }
    List<_Destination> destinations = <_Destination>[
      _Destination(Icons.home_outlined, Icons.home, 'common.home'.i18n),
      _Destination(Icons.search_outlined, Icons.search, 'common.search'.i18n),
      _Destination(
          Icons.extension_outlined, Icons.extension, 'common.extension'.i18n),
      _Destination(
          Icons.settings_outlined, Icons.settings, 'common.settings'.i18n),
      _Destination(Icons.download_outlined, Icons.download, downloadsText(context,'Descargas','Downloads')),
      _Destination(Icons.image_search_outlined, Icons.image_search, sceneText(context,'Identificar anime','Identify anime')),
      _Destination(Icons.favorite_outline_rounded, Icons.favorite_rounded, 'common.library'.i18n),
    ];
    return Obx(
      () => Scaffold(
        body: LayoutUtils.isTablet
            ? Row(
                children: [
                  NavigationRail(
                    groupAlignment: 0,
                    labelType: NavigationRailLabelType.all,
                    destinations: destinations
                        .map((e) => NavigationRailDestination(
                              icon: Icon(e.icon),
                              selectedIcon: Icon(e.selectedIcon),
                              label: Text(e.label),
                            ))
                        .toList(),
                    selectedIndex: c.selectedTab.value,
                    onDestinationSelected: c.changeTab,
                  ),
                  Expanded(child: _body())
                ],
              )
            : _body(),
        bottomNavigationBar: LayoutUtils.isTablet
            ? null
            : NavigationBar(
                destinations: destinations
                    .map((e) => NavigationDestination(
                          icon: Icon(e.icon),
                          selectedIcon: Icon(e.selectedIcon),
                          label: e.label,
                        ))
                    .toList(),
                labelBehavior:
                    NavigationDestinationLabelBehavior.onlyShowSelected,
                selectedIndex: c.selectedTab.value,
                onDestinationSelected: c.changeTab,
              ),
      ),
    );
  }
}

class _Destination {
  const _Destination(this.icon, this.selectedIcon, this.label);
  final IconData selectedIcon;
  final IconData icon;
  final String label;
}
