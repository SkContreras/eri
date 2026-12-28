import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

import 'profile_glass.dart';

class ProfileFavorites extends StatefulWidget {
  const ProfileFavorites({
    super.key,
    required this.es,
    required this.titles,
    this.edit,
  });
  final bool es;
  final List<String> titles;
  final VoidCallback? edit;

  @override
  State<ProfileFavorites> createState() => _ProfileFavoritesState();
}

class _ProfileFavoritesState extends State<ProfileFavorites> {
  // The public card contains only titles. Never query a provider with a
  // visitor's list or interpret a user-supplied title as a thumbnail URL.
  late final Future<Map<String, String>> _art = _covers();

  Future<Map<String, String>> _covers() async {
    if (widget.edit == null || widget.titles.isEmpty) return const {};
    try {
      final local = await DatabaseService.getFavoritesByType(
        type: ExtensionType.bangumi,
        limit: 80,
      );
      return {
        for (final row in local.reversed)
          if (PublicCoverRequest.url(row.cover) case final url?)
            row.title.trim(): url,
      };
    } catch (_) {
      return const {};
    }
  }

  Widget _tile(int index, String title, String? cover, double width) {
    final accent = SameeriPalette.forTitle(title).accent;
    final fallback = Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: .30),
            accent.withValues(alpha: .08),
          ],
        ),
      ),
      child: Text(
        (index + 1).toString().padLeft(2, '0'),
        style: TextStyle(
          color: accent,
          fontWeight: FontWeight.w800,
          fontSize: 15,
        ),
      ),
    );
    return SizedBox(
      width: width,
      child: GlassTile(
        padding: const EdgeInsets.all(8),
        radius: 13,
        onTap: () =>
            Navigator.pop(context, EriLink(EriDestination.anime, title)),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 36,
                height: 46,
                child: cover == null
                    ? fallback
                    : DiscoverThumbnail(url: cover, errorFallback: fallback),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Tooltip(
                message: title,
                excludeFromSemantics: true,
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: Colors.white54,
              size: 18,
            ),
          ],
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
          FutureBuilder<Map<String, String>>(
            future: _art,
            builder: (context, state) => LayoutBuilder(
              builder: (context, box) {
                final width = box.maxWidth;
                final n =
                    (width /
                            (192 *
                                MediaQuery.textScalerOf(context).scale(14) /
                                14))
                        .floor()
                        .clamp(1, 4);
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (i, title) in widget.titles.indexed)
                      _tile(
                        i,
                        title,
                        state.data?[title],
                        (width - (n - 1) * 8) / n,
                      ),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }
}
