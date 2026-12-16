import 'package:flutter/material.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/views/widgets/detail/music_artwork_thumbnail.dart';

class MusicHeart extends StatelessWidget {
  const MusicHeart({
    super.key,
    required this.saved,
    required this.toggle,
    required this.es,
    this.size = 20,
  });
  final bool saved, es;
  final VoidCallback toggle;
  final double size;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: saved
        ? (es ? 'Quitar de favoritos' : 'Remove from favorites')
        : (es ? 'Añadir a favoritos' : 'Add to favorites'),
    icon: Icon(
      saved ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      size: size,
      color: saved ? const Color(0xffff526d) : const Color(0xffcbdae3),
    ),
    onPressed: toggle,
  );
}

/// Reused by the gallery and the horizontal suggestions rail. The action
/// menu remains accessible to keyboard and touch users without hovering.
class MusicTrackCard extends StatelessWidget {
  const MusicTrackCard({
    super.key,
    required this.track,
    required this.accent,
    required this.enabled,
    required this.es,
    required this.saved,
    required this.play,
    required this.favorite,
    required this.queue,
    required this.addToList,
    required this.showDetails,
    this.active = false,
    this.compact = false,
    this.remove,
    this.up,
    this.down,
  });
  final AnimeTheme track;
  final Color accent;
  final bool enabled, es, saved, active, compact;
  final VoidCallback play, favorite, queue, addToList, showDetails;
  final VoidCallback? remove, up, down;

  @override
  Widget build(BuildContext context) {
    final title = track.title;
    final artist = track.artists.join(', ');
    final name = track.displayAnimeTitle;
    String t(String a, String b) => es ? a : b;
    final menu = PopupMenuButton<String>(
      tooltip: t('Opciones del tema', 'Track options'),
      icon: const Icon(Icons.more_horiz_rounded, size: 19),
      onSelected: (value) {
        switch (value) {
          case 'info':
            showDetails();
          case 'add':
            queue();
          case 'list':
            addToList();
          case 'remove':
            remove?.call();
          case 'up':
            up?.call();
          case 'down':
            down?.call();
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'info',
          child: Text(t('Información del tema', 'Track information')),
        ),
        PopupMenuItem(
          value: 'add',
          child: Text(t('Añadir a la cola', 'Add to queue')),
        ),
        PopupMenuItem(
          value: 'list',
          child: Text(t('Añadir a una lista', 'Add to playlist')),
        ),
        if (up != null)
          PopupMenuItem(
            value: 'up',
            child: Text(t('Subir en la lista', 'Move up')),
          ),
        if (down != null)
          PopupMenuItem(
            value: 'down',
            child: Text(t('Bajar en la lista', 'Move down')),
          ),
        if (remove != null)
          PopupMenuItem(
            value: 'remove',
            child: Text(t('Quitar de esta lista', 'Remove from this list')),
          ),
      ],
    );
    final text = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            color: active ? accent : Colors.white,
            fontSize: 15,
            height: 1.25,
            fontWeight: FontWeight.w700,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 3),
        Text(
          artist.isEmpty ? track.slug : artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xffccdbe7),
            fontSize: 13,
            height: 1.3,
          ),
        ),
        if (name != null) ...[
          const SizedBox(height: 2),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xff9fb4c4),
              fontSize: 12,
              height: 1.3,
            ),
          ),
        ],
      ],
    );
    final heart = MusicHeart(saved: saved, toggle: favorite, es: es);
    final cover = MusicArtworkThumbnail(
      theme: track,
      accent: accent,
      allowNetwork: enabled,
    );
    return Material(
      shape: RoundedRectangleBorder(
        side: BorderSide(color: active ? accent : const Color(0x28b8cedc)),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      color: active
          ? Color.lerp(const Color(0xff142430), accent, .12)
          : const Color(0xe0182531),
      child: InkWell(
        onTap: play,
        hoverColor: accent.withValues(alpha: .08),
        child: Tooltip(
          message: [
            title,
            artist,
            if (name != null) name,
            track.slug,
          ].where((s) => s.isNotEmpty).join(' · '),
          waitDuration: const Duration(milliseconds: 650),
          child: compact
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(9, 7, 0, 7),
                  child: Row(
                    children: [
                      SizedBox(width: 88, height: 70, child: cover),
                      const SizedBox(width: 10),
                      Expanded(child: text),
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox.square(dimension: 35, child: heart),
                          SizedBox.square(dimension: 35, child: menu),
                        ],
                      ),
                    ],
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          cover,
                          Positioned(
                            top: 9,
                            left: 9,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xdc0b141e),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                child: Text(
                                  track.slug,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Material(
                              color: const Color(0xb30b141e),
                              shape: const CircleBorder(),
                              child: SizedBox.square(
                                dimension: 35,
                                child: menu,
                              ),
                            ),
                          ),
                          if (active)
                            Center(
                              child: CircleAvatar(
                                backgroundColor: accent,
                                child: const Icon(
                                  Icons.graphic_eq_rounded,
                                  color: Color(0xff0d2530),
                                ),
                              ),
                            ),
                          if (!active)
                            const Positioned(
                              right: 9,
                              bottom: 9,
                              child: Icon(
                                Icons.play_circle_fill_rounded,
                                color: Colors.white,
                                size: 27,
                                shadows: [
                                  Shadow(blurRadius: 5, color: Colors.black87),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 9, 4, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: text),
                          heart,
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

IconData musicLinkIcon(MusicEntityType type) => switch (type) {
  MusicEntityType.artist => Icons.mic_external_on_outlined,
  MusicEntityType.studio => Icons.movie_creation_outlined,
  MusicEntityType.series => Icons.collections_bookmark_outlined,
  MusicEntityType.anime => Icons.live_tv_outlined,
  MusicEntityType.playlist => Icons.queue_music_rounded,
};

String musicLinkLabel(MusicEntityType type, bool es) => switch (type) {
  MusicEntityType.artist => es ? 'Artista' : 'Artist',
  MusicEntityType.studio => es ? 'Estudio' : 'Studio',
  MusicEntityType.series => es ? 'Serie' : 'Series',
  MusicEntityType.anime => 'Anime',
  MusicEntityType.playlist => es ? 'Lista pública' : 'Public playlist',
};

class MusicLinkCard extends StatelessWidget {
  const MusicLinkCard({
    super.key,
    required this.link,
    required this.accent,
    required this.es,
    required this.onTap,
  });
  final MusicEntity link;
  final Color accent;
  final bool es;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xef1b2a36),
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: accent.withValues(alpha: .13),
              child: Icon(musicLinkIcon(link.type), color: accent, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    musicLinkLabel(link.type, es),
                    style: TextStyle(color: accent, fontSize: 12),
                  ),
                  Text(
                    link.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (link.subtitle != null)
                    Text(
                      link.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: Colors.white54,
            ),
          ],
        ),
      ),
    ),
  );
}
