import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/banner_catalog.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

import 'profile_banner_gallery.dart';
import 'profile_glass.dart';

class ProfileFavorites extends StatefulWidget {
  const ProfileFavorites({
    super.key,
    required this.es,
    required this.titles,
    required this.releases,
    required this.catalog,
    this.edit,
  });
  final bool es;
  final List<String> titles;
  final Map<String, int> releases;
  final BannerCatalog catalog;
  final VoidCallback? edit;

  @override
  State<ProfileFavorites> createState() => _ProfileFavoritesState();
}

class _ProfileFavoritesState extends State<ProfileFavorites> {
  late StreamSubscription<bool> _changes;
  CancelToken? _request;
  Map<String, LibraryAnime> _local = {};
  Map<int, Uri> _posters = {};

  @override
  void initState() {
    super.initState();
    _subscribe();
    _load();
  }

  void _subscribe() {
    _changes = widget.catalog.permissions.listen((_) {
      if (mounted) {
        setState(() => _posters = {});
        _load();
      }
    });
  }

  @override
  void didUpdateWidget(ProfileFavorites oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.catalog != oldWidget.catalog) {
      _changes.cancel();
      _subscribe();
    }
    if (!listEquals(widget.titles, oldWidget.titles) ||
        !mapEquals(widget.releases, oldWidget.releases) ||
        (widget.edit == null) != (oldWidget.edit == null) ||
        widget.catalog != oldWidget.catalog) {
      _local = {};
      _posters = {};
      _load();
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    _changes.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    _request?.cancel();
    if (widget.titles.isEmpty) return;
    final cancel = _request = CancelToken();
    bool active() => mounted && !cancel.isCancelled;
    // Never resolve an untrusted title to a source URL or send it to a
    // catalog on profile open. Only the owner sees local artwork.
    if (widget.edit != null) {
      try {
        final rows = await widget.catalog.library();
        if (!active()) return;
        final matches = <String, LibraryAnime>{};
        for (final title in widget.titles) {
          final id = widget.releases[title];
          final matching = rows.where(
            (row) => id == null
                ? row.title.toLowerCase() == title.toLowerCase()
                : row.releaseId == id,
          );
          if (matching.isEmpty) continue;
          if (id == null &&
              matching.map((r) => r.releaseId).toSet().length != 1) {
            continue;
          }
          matches[title] = matching.first;
        }
        setState(() => _local = matches);
      } catch (_) {
        // An uninitialized library should not prevent a public card loading.
      }
    }
    if (!active() || !widget.catalog.enabled) return;
    final ids = <int>{
      for (final title in widget.titles)
        if ((widget.releases[title] ?? _local[title]?.releaseId) case final id?)
          id,
    };
    if (ids.isEmpty) return;
    try {
      final rows = await widget.catalog.byId(ids, cancel);
      if (!active() || !widget.catalog.enabled) return;
      setState(
        () => _posters = {
          for (final row in rows)
            if (ids.contains(row.id) && row.card != null) row.id: row.card!,
        },
      );
    } catch (_) {
      // Retain working deep links and local images offline.
    }
  }

  Future<void> _open(String title) async {
    final local = _local[title];
    final id = widget.releases[title];
    if (local != null) {
      Navigator.pop(context, LocalFavoriteLink(local));
      return;
    }
    if (id != null) {
      Navigator.pop(context, EriLink(EriDestination.anime, title, animeId: id));
      return;
    }
    // Only legacy, unlinked titles need a user choice. Never guess a season.
    if (widget.catalog.enabled) {
      final match = await pickFavoriteAnime(
        context,
        widget.catalog,
        es: widget.es,
        title: title,
      );
      if (mounted && match != null) {
        Navigator.pop(
          context,
          EriLink(EriDestination.anime, match.title, animeId: match.id),
        );
      }
    } else {
      Navigator.pop(context, EriLink(EriDestination.anime, title));
    }
  }

  Widget _poster(int index, String title, double width) {
    final local = _local[title];
    final id = widget.releases[title] ?? local?.releaseId;
    final cover = _posters[id];
    final accent = SameeriPalette.forTitle(title).accent;
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent.withValues(alpha: .45), profileInk],
        ),
      ),
      child: Align(
        alignment: const Alignment(0, -.32),
        child: Icon(Icons.local_movies_outlined, size: 36, color: accent),
      ),
    );
    final thumbnail = cover?.toString() ?? local?.cover;
    final scale = MediaQuery.textScalerOf(context).scale(13);
    final height =
        (width * 1.37).clamp(120, 177) + math.max(0.0, scale - 13) * 2;
    final radius = BorderRadius.circular(13);
    return SizedBox(
      width: width,
      height: height,
      child: Tooltip(
        message: widget.es ? 'Abrir ficha de $title' : 'Open $title details',
        child: Semantics(
          button: true,
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (thumbnail == null)
                  fallback
                else if (cover?.scheme == 'asset')
                  Image.asset(
                    cover!.path,
                    fit: BoxFit.cover,
                    errorBuilder: (_, error, stack) => fallback,
                  )
                else
                  DiscoverThumbnail(
                    url: thumbnail,
                    portraitCover: true,
                    errorFallback: fallback,
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x50050814),
                        Colors.transparent,
                        Color(0x65050814),
                        Color(0xfa060710),
                      ],
                      stops: [0, .34, .57, 1],
                    ),
                    borderRadius: radius,
                    border: Border.all(color: Colors.white24),
                  ),
                ),
                Positioned(
                  top: 7,
                  left: 7,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      color: const Color(0xc1100e1e),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      child: ExcludeSemantics(
                        child: Text(
                          '${index + 1}'.padLeft(2, '0'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: ValueKey('profile-favorite-$index'),
                    borderRadius: radius,
                    onTap: () => _open(title),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(9, 0, 8, 10),
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            shadows: [
                              Shadow(color: Colors.black87, blurRadius: 8),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final es = widget.es;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProfileHeading(
          Icons.favorite_border_rounded,
          es ? 'Animes favoritos' : 'Favorite anime',
          count: widget.titles.length,
          trailing: widget.edit == null
              ? null
              : IconButton(
                  tooltip: es ? 'Editar favoritos' : 'Edit favorites',
                  onPressed: widget.edit,
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  visualDensity: VisualDensity.compact,
                ),
        ),
        if (widget.titles.isEmpty)
          GlassTile(
            onTap: widget.edit,
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Icon(
                  Icons.add_rounded,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    es
                        ? 'Elige hasta ocho animes favoritos.'
                        : 'Choose up to eight favorite anime.',
                    style: const TextStyle(color: profileMuted),
                  ),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
              final width = box.maxWidth;
              final fit = (width / (106 * scale)).floor().clamp(1, 5);
              final count = widget.titles.length;
              final columns = fit > 2 && count == fit + 1
                  ? (count / 2).ceil()
                  : fit;
              final tileWidth = math.min(
                178.0,
                (width - (columns - 1) * 9) / columns,
              );
              return Wrap(
                spacing: 9,
                runSpacing: 9,
                children: [
                  for (final (i, title) in widget.titles.indexed)
                    _poster(i, title, tileWidth),
                ],
              );
            },
          ),
      ],
    );
  }
}
