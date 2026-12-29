import 'package:flutter/material.dart';
import 'music_glass.dart';

enum MusicTab {
  explore(Icons.explore_outlined, 'Explorar', 'Explore'),
  galleries(Icons.photo_library_outlined, 'Galerías', 'Galleries'),
  season(Icons.calendar_month_outlined, 'Temporada actual', 'Current season'),
  favorites(Icons.favorite_outline_rounded, 'Mis favoritos', 'Favorites'),
  artists(Icons.people_outline_rounded, 'Artistas', 'Artists'),
  studios(Icons.movie_outlined, 'Estudios', 'Studios'),
  series(Icons.collections_bookmark_outlined, 'Series', 'Series'),
  playlists(Icons.queue_music_rounded, 'Playlists', 'Playlists');

  const MusicTab(this.icon, this.es, this.en);
  final String es, en;
  final IconData icon;
  String label(bool spanish) => spanish ? es : en;
}

class MusicNavigation extends StatelessWidget {
  const MusicNavigation({
    super.key,
    required this.es,
    required this.selected,
    required this.onSelect,
    required this.search,
    required this.submit,
    required this.enabled,
    required this.accent,
    required this.scrolled,
    required this.top,
  });
  final bool es, enabled, scrolled;
  final MusicTab selected;
  final ValueChanged<MusicTab> onSelect;
  final TextEditingController search;
  final ValueChanged<String> submit;
  final VoidCallback top;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 1120, compact = bounds.maxWidth < 980;
        final gap = bounds.maxWidth >= 1590 ? 9.0 : 5.0;
        final field = SizedBox(
          height: 42,
          child: TextField(
            key: const ValueKey('music-search'),
            controller: search,
            maxLength: 120,
            textInputAction: TextInputAction.search,
            onSubmitted: submit,
            style: const TextStyle(fontSize: 14, color: Colors.white),
            decoration: InputDecoration(
              counterText: '',
              hintText: compact
                  ? (es ? 'Buscar…' : 'Search…')
                  : (es
                        ? 'Canciones, animes, artistas, estudios…'
                        : 'Songs, anime, artists, studios…'),
              hintStyle: const TextStyle(
                fontSize: 13,
                color: Color(0xffadbdca),
              ),
              prefixIcon: IconButton(
                icon: const Icon(Icons.search_rounded, size: 20),
                tooltip: es ? 'Buscar' : 'Search',
                onPressed: () => submit(search.text),
              ),
              suffixIcon: ValueListenableBuilder(
                valueListenable: search,
                builder: (context, value, _) => value.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 16),
                        tooltip: es ? 'Limpiar' : 'Clear',
                        onPressed: () {
                          search.clear();
                          onSelect(selected);
                        },
                      ),
              ),
              contentPadding: const EdgeInsets.symmetric(
                vertical: 10,
                horizontal: 10,
              ),
              isDense: true,
              filled: true,
              fillColor: Colors.white.withValues(alpha: .065),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: const BorderSide(color: Colors.white12),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: BorderSide(color: accent),
              ),
            ),
          ),
        );
        bool allowed(MusicTab tab) =>
            enabled ||
            tab == MusicTab.favorites ||
            tab == MusicTab.playlists ||
            tab == MusicTab.explore;
        final tabs = DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white12)),
          ),
          child: Padding(
            padding: EdgeInsets.zero,
            child: Row(
              children: [
                if (compact)
                  Expanded(
                    child: MenuAnchor(
                      menuChildren: [
                        for (final tab in MusicTab.values)
                          MenuItemButton(
                            onPressed: allowed(tab)
                                ? () => onSelect(tab)
                                : null,
                            leadingIcon: Icon(tab.icon, size: 20),
                            trailingIcon: tab == selected
                                ? const Icon(Icons.check, size: 18)
                                : null,
                            child: Text(tab.label(es)),
                          ),
                      ],
                      builder: (_, menu, child) => Tooltip(
                        message: es ? 'Secciones de música' : 'Music sections',
                        child: InkWell(
                          onTap: () => menu.isOpen ? menu.close() : menu.open(),
                          child: child,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Icon(selected.icon, color: accent, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                selected.label(es),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const Icon(Icons.expand_more, size: 18),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  for (final tab in MusicTab.values) ...[
                    if (tab.index > 0) SizedBox(width: gap),
                    Expanded(
                      flex: switch (tab) {
                        MusicTab.season => 17,
                        MusicTab.favorites => 14,
                        MusicTab.series => 9,
                        MusicTab.studios || MusicTab.playlists => 11,
                        _ => 10,
                      },
                      child: MusicTabEdge(
                        active: tab == selected,
                        accent: accent,
                        child: TextButton(
                          key: ValueKey('music-tab-${tab.name}'),
                          onPressed: allowed(tab) ? () => onSelect(tab) : null,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 10,
                            ),
                            minimumSize: const Size(0, 40),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                            foregroundColor: tab == selected
                                ? accent
                                : Colors.white70,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  tab == MusicTab.favorites && tab == selected
                                      ? Icons.favorite_rounded
                                      : tab.icon,
                                  size: 17,
                                  color: tab == selected ? accent : null,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  tab.label(es),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
              ],
            ),
          ),
        );
        final player = IconButton(
          tooltip: es ? 'Volver al reproductor' : 'Back to player',
          icon: Icon(Icons.vertical_align_top_rounded, color: accent),
          onPressed: top,
        );
        if (wide || compact) {
          return Row(
            children: [
              Expanded(flex: wide ? 7 : 5, child: tabs),
              const SizedBox(width: 16),
              Expanded(flex: wide ? 2 : 6, child: field),
              if (scrolled) player,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            tabs,
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: field),
                if (scrolled) player,
              ],
            ),
          ],
        );
      },
    );
  }
}
