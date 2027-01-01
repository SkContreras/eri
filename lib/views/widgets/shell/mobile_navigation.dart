import 'package:flutter/material.dart';
import 'eri_guide.dart';

/// The controller still uses the original page indices. On phones
/// reserve a full tap target for each destination and label every tab.
class EriMobileNavigation extends StatelessWidget {
  const EriMobileNavigation({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onGuide,
  });
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onGuide;

  static const _primary = [0, 1, 6];

  Future<void> _more(BuildContext context) async {
    final es = eriSpanish(context);
    final choice = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (dialog) {
        Widget action(int index, IconData icon, String label) => ListTile(
          leading: Icon(icon),
          title: Text(label),
          selected: selected == index,
          onTap: () => Navigator.pop(dialog, index),
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                action(
                  7,
                  Icons.library_music_outlined,
                  es ? 'Música' : 'Music',
                ),
                action(
                  8,
                  Icons.newspaper_outlined,
                  es ? 'Comunidad y noticias' : 'Community and news',
                ),
                action(
                  4,
                  Icons.download_outlined,
                  es ? 'Descargas' : 'Downloads',
                ),
                action(
                  5,
                  Icons.image_search_outlined,
                  es ? 'Identificar anime' : 'Identify anime',
                ),
                action(
                  2,
                  Icons.extension_outlined,
                  es ? 'Extensiones' : 'Extensions',
                ),
                action(3, Icons.settings_outlined, es ? 'Ajustes' : 'Settings'),
                const Divider(),
                action(
                  -1,
                  Icons.auto_stories_outlined,
                  es ? 'Guía de Eri' : 'Eri guide',
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!context.mounted || choice == null) return;
    if (choice == -1) {
      onGuide();
    } else {
      onSelect(choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    final es = eriSpanish(context);
    final index = _primary.indexOf(selected);
    return NavigationBar(
      height: 68,
      selectedIndex: index < 0 ? _primary.length : index,
      onDestinationSelected: (i) {
        if (i == _primary.length) {
          final shell = Scaffold.maybeOf(context);
          if (shell != null && shell.hasDrawer) {
            shell.openDrawer();
          } else {
            _more(context);
          }
        } else {
          onSelect(_primary[i]);
        }
      },
      destinations: [
        NavigationDestination(
          icon: const Icon(Icons.home_outlined),
          selectedIcon: const Icon(Icons.home),
          label: es ? 'Inicio' : 'Home',
        ),
        NavigationDestination(
          icon: const Icon(Icons.search_rounded),
          label: es ? 'Buscar' : 'Search',
        ),
        NavigationDestination(
          icon: const Icon(Icons.favorite_outline_rounded),
          selectedIcon: const Icon(Icons.favorite_rounded),
          label: es ? 'Biblioteca' : 'Library',
        ),
        NavigationDestination(
          icon: Icon(Scaffold.maybeOf(context)?.hasDrawer == true ? Icons.menu_rounded : Icons.grid_view_rounded),
          label: Scaffold.maybeOf(context)?.hasDrawer == true ? (es ? 'Menú' : 'Menu') : (es ? 'Más' : 'More'),
        ),
      ],
    );
  }
}
