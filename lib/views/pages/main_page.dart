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
    c = Get.put(MainController());
    if (JiruHubStorage.getSetting(SettingKey.autoCheckUpdate) == true) {
      ApplicationUtils.checkUpdate(context);
    }
    windowManager.addListener(this);
    super.initState();
  }

  @override
  void dispose() {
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
    // The shell inherits the single NeonBackground from the app builder.
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white),
        child: Column(
          children: [
            _titleBar(context),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Obx(() {
                    // Always subscribe before selecting the route-derived value.
                    final fallback = c.selectedTab.value;
                    final routeIndex = desktopTabs.indexOf(widget.state.uri.path);
                    return _SideRail(
                      selected: routeIndex >= 0 ? routeIndex : fallback,
                      onSelect: _go,
                    );
                  }),
                  Expanded(child: widget.child),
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
            const SizedBox(width: 12),
            IconButton(
              tooltip: Localizations.of<MaterialLocalizations>(context, MaterialLocalizations)?.backButtonTooltip ?? 'Atrás',
              color: Colors.white,
              icon: const Icon(Icons.arrow_back_rounded, size: 22),
              onPressed: () {
                if (router.canPop()) context.pop();
              },
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: DragToMoveArea(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'サメeri',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.5,
                    ),
                  ),
                ),
              ),
            ),
            Obx(() => Row(children: [...c.actions])),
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

class _SideRail extends StatelessWidget {
  const _SideRail({required this.selected, required this.onSelect});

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
            final p = pc.palette.value;
            Widget item(IconData icon, int i, String label) => _RailButton(
                  icon: icon,
                  label: label,
                  active: selected == i,
                  accent: p.accent,
                  onTap: () => onSelect(i),
                );
            return DecoratedBox(
              decoration: BoxDecoration(
                color: p.surface.withOpacity(.82),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Colors.white.withOpacity(.08)),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxHeight < 340;
                  return Column(
                    children: [
                      if (!compact) ...[
                        const SizedBox(height: 14),
                        const Icon(Icons.menu_rounded,
                            size: 22, color: Colors.white70),
                        const SizedBox(height: 18),
                      ],
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              item(Icons.home_outlined, 0, 'common.home'.i18n),
                              item(Icons.favorite_outline_rounded, 7, 'common.library'.i18n),
                              item(Icons.library_music_outlined, 8, 'music.library'.i18n),
                              item(Icons.search_rounded, 1, 'common.search'.i18n),
                              item(Icons.image_search_rounded, 6, sceneText(context,'Identificar anime','Identify anime')),
                              item(Icons.download_outlined, 5, downloadsText(context,'Descargas','Downloads')),
                              item(Icons.grid_view_rounded, 2, 'common.extension'.i18n),
                            ],
                          ),
                        ),
                      ),
                      Container(
                        height: 1,
                        width: 28,
                        color: Colors.white.withOpacity(.12),
                      ),
                      const SizedBox(height: 8),
                      item(Icons.inventory_2_outlined, 3, 'common.extension-repo'.i18n),
                      item(Icons.settings_outlined, 4, 'common.settings'.i18n),
                      const SizedBox(height: 10),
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
                      BoxShadow(color: accent.withOpacity(.8), blurRadius: 10),
                    ],
                  ),
                ),
              ),
            Semantics(
              selected: active,
              child: Tooltip(
                message: label,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: active ? accent.withOpacity(.16) : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: active ? accent.withOpacity(.55) : Colors.transparent,
                    ),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: onTap,
                      child: Icon(icon, size: 22,
                          color: active ? Colors.white : Colors.white70),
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
    if (JiruHubStorage.getSetting(SettingKey.autoCheckUpdate) == true) {
      ApplicationUtils.checkUpdate(context);
    }
    super.initState();
  }

  Widget _body() {
    final index = c.selectedTab.value;
    return RetainedTabs(index: index, retain: const {0, 1, 6}, child: pages[index]);
  }

  @override
  Widget build(BuildContext context) {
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
