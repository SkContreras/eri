import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/anime_share.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/widgets/detail/official_streams.dart';

/// Shared by messages, biographies and links opened by the desktop.
Future<void> openSharedAnime(
  BuildContext context,
  EriLink link, {
  required bool es,
}) async {
  if (link.animeId == null || link.kind != EriDestination.anime) return;
  final target = await showDialog<ScenePlaybackDestination>(
    context: context,
    builder: (_) => _ResolvingAnime(link: link, es: es),
  );
  if (target == null || !context.mounted) return;
  final direct =
      link.episode != null &&
      target.canAutoPlay &&
      target.intent.episode == link.episode.toString();
  await DetailPage.open(
    context,
    package: target.package,
    url: target.url,
    hint: direct ? null : target.hint,
    scene: direct ? target.intent : null,
  );
}

class _ResolvingAnime extends StatefulWidget {
  const _ResolvingAnime({required this.link, required this.es});
  final EriLink link;
  final bool es;
  @override
  State<_ResolvingAnime> createState() => _ResolvingAnimeState();
}

class _ResolvingAnimeState extends State<_ResolvingAnime> {
  final token = DiscoverCancellation();
  late final info = SharedAnime.load(widget.link, widget.es);
  bool searching = true;
  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  @override
  void dispose() {
    token.cancel('Closed');
    super.dispose();
  }

  Future<void> _resolve() async {
    bool active() =>
        mounted &&
        !token.cancelled &&
        ModalRoute.of(context)?.isCurrent == true;
    // Resolve only via installed sources, never via a URL supplied in chat.
    await WidgetsBinding.instance.endOfFrame;
    if (!active()) return;
    final link = widget.link;
    try {
      final item = await info;
      if (!active()) return;
      final target = await AnimeScenePlayback.resolve(
        SceneMatch(
          anilistId: link.animeId!,
          title: item.title,
          romaji: item.title,
          synonyms: item.release?.aliases ?? const [],
          episode: link.episode?.toString(),
          from: 0,
          to: 0,
          similarity: 1,
        ),
        current: active,
        cancellation: token,
      );
      if (!mounted || !active()) return;
      if (target != null) {
        Navigator.pop(context, target);
        return;
      }
    } catch (_) {
      /* Keep the public details available. */
    }
    if (mounted) setState(() => searching = false);
  }

  @override
  Widget build(BuildContext context) {
    final es = widget.es;
    return AlertDialog(
      scrollable: true,
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SharedAnimeCard(link: widget.link, es: es, load: info),
            const SizedBox(height: 12),
            if (searching) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(es ? 'Abriendo ficha…' : 'Opening details…'),
            ] else ...[
              Text(
                es
                    ? 'No se encontró una fuente compatible entre tus extensiones.'
                    : 'No matching source in your installed extensions.',
              ),
              FutureBuilder<SharedAnime>(
                future: info,
                builder: (_, snapshot) => Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: OfficialStreams(
                    links: snapshot.data?.release?.streams ?? const [],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(es ? 'Cerrar' : 'Close'),
        ),
        if (!searching)
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(context);
              unawaited(
                SearchPage.openWork(
                  widget.link.value,
                  type: ExtensionType.bangumi,
                  mediaId: widget.link.animeId,
                ),
              );
            },
            icon: const Icon(Icons.search),
            label: Text(es ? 'Buscar fuentes' : 'Search sources'),
          ),
      ],
    );
  }
}

class SharedAnimeCard extends StatefulWidget {
  const SharedAnimeCard({
    super.key,
    required this.link,
    required this.es,
    this.open,
    this.mine = false,
    this.load,
    this.inBio = false,
  });
  final EriLink link;
  final bool es, mine, inBio;
  final VoidCallback? open;
  final Future<SharedAnime>? load;
  @override
  State<SharedAnimeCard> createState() => _SharedAnimeCardState();
}

class _SharedAnimeCardState extends State<SharedAnimeCard> {
  late Future<SharedAnime> info =
      widget.load ?? SharedAnime.load(widget.link, widget.es);
  @override
  void didUpdateWidget(SharedAnimeCard old) {
    super.didUpdateWidget(old);
    if (old.link.topic != widget.link.topic ||
        old.link.value != widget.link.value ||
        old.es != widget.es ||
        old.load != widget.load) {
      info = widget.load ?? SharedAnime.load(widget.link, widget.es);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final es = widget.es;
    final fg = colors.onSurface;
    final accent = colors.primary;
    return FutureBuilder<SharedAnime>(
      // Scrolling a conversation may recycle this element for another anime.
      // Never show the preceding card's cover while the new link resolves.
      key: ValueKey((widget.link.topic, widget.link.value, widget.es)),
      future: info,
      builder: (context, state) {
        final item = state.data ?? SharedAnime(widget.link.value);
        final label = widget.inBio
            ? (es ? 'Recomendación' : 'Recommendation')
            : widget.mine
            ? (es ? 'Compartiste un anime' : 'You shared an anime')
            : (es ? 'Te compartió un anime' : 'Shared an anime with you');
        final title = widget.link.episode == null
            ? (es ? 'Ver anime' : 'Watch anime')
            : (es ? 'Ver episodio' : 'Watch episode');
        return Material(
          color: colors.surfaceContainerHigh,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: accent.withValues(alpha: .25)),
          ),
          child: InkWell(
            onTap: widget.open,
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: LayoutBuilder(
                builder: (context, box) {
                  final tight =
                      box.maxWidth < 250 ||
                      MediaQuery.textScalerOf(context).scale(14) > 21;
                  final posterWidth = (box.maxWidth * .29).clamp(62.0, 119.0);
                  final placeholder = Center(
                    child: Icon(Icons.movie_outlined, size: 31, color: accent),
                  );
                  final poster = ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: posterWidth,
                      height: posterWidth * 1.47,
                      child: ColoredBox(
                        color: colors.surfaceContainerHighest,
                        child: item.cover == null
                            ? placeholder
                            : Image.network(
                                item.cover!,
                                cacheWidth: 260,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => placeholder,
                              ),
                      ),
                    ),
                  );
                  final name = Text(
                    item.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: 18,
                      height: 1.15,
                      fontWeight: FontWeight.w800,
                    ),
                  );
                  final body = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!tight) name,
                      if (item.metadata.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(
                            item.metadata.join(' · '),
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (item.overview.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            item.overview,
                            style: TextStyle(
                              color: fg,
                              height: 1.32,
                              fontSize: 13,
                            ),
                            maxLines: widget.open == null ? null : 5,
                            overflow: widget.open == null
                                ? null
                                : TextOverflow.ellipsis,
                          ),
                        ),
                      if (widget.open != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 9),
                          child: FilledButton.tonalIcon(
                            onPressed: widget.open,
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 18,
                            ),
                            label: Text(title),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              visualDensity: VisualDensity.compact,
                              foregroundColor: accent,
                              backgroundColor: accent.withValues(alpha: .13),
                            ),
                          ),
                        ),
                    ],
                  );
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.open != null) ...[
                        Row(
                          children: [
                            Icon(
                              Icons.movie_creation_outlined,
                              color: accent,
                              size: 15,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                label,
                                style: TextStyle(
                                  color: accent,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 11),
                      ],
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          poster,
                          const SizedBox(width: 12),
                          Expanded(child: tight ? name : body),
                        ],
                      ),
                      if (tight) ...[const SizedBox(height: 8), body],
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
