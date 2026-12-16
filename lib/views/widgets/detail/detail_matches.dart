import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/views/widgets/cover.dart';

class DetailMatches extends StatelessWidget {
  const DetailMatches({
    super.key,
    required this.anime,
    required this.tmdb,
    required this.selectAnime,
    required this.selectTmdb,
    this.waiting = false,
    this.scene,
  });
  final List<OfficialInstallment> anime;
  final List<TmdbChoice> tmdb;
  final ValueChanged<int> selectAnime;
  final ValueChanged<TmdbChoice> selectTmdb;
  final bool waiting;
  final VoidCallback? scene;

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final source = anime.isNotEmpty ? 'AniList' : 'TMDB';
    final choices = anime.isNotEmpty || tmdb.isNotEmpty;
    if (!choices && scene == null && !waiting) return const SizedBox.shrink();
    Widget option(
      String name,
      String? date,
      String format,
      String? url,
      int id,
      VoidCallback onTap,
    ) {
      final year = date != null && date.length >= 4 ? date.substring(0, 4) : '';
      return ListTile(
        key: ValueKey('choose-$source-$id'),
        contentPadding: EdgeInsets.zero,
        leading: SizedBox(
          width: 36,
          height: 52,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Cover(url: url, headers: null, alt: name, noText: true),
          ),
        ),
        title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text([if (year.isNotEmpty) year, format, '#$id'].join(' · ')),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      );
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (waiting)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Icon(Icons.schedule, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        es
                            ? 'AniList limitó las consultas. Volveremos a comprobar las temporadas automáticamente.'
                            : 'AniList is limiting requests. Seasons will be checked again automatically.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            if (choices)
              Text(
                es
                    ? '¿Es alguno de estos títulos de $source?'
                    : 'Which $source title matches?',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            for (final row in anime.take(3))
              option(
                row.title,
                row.date,
                row.format,
                row.cover,
                row.id,
                () => selectAnime(row.id),
              ),
            if (anime.isEmpty)
              for (final row in tmdb.take(3))
                option(
                  row.title,
                  row.date,
                  row.type == 'tv'
                      ? 'TV'
                      : es
                      ? 'Película'
                      : 'Movie',
                  row.poster == null
                      ? null
                      : TmdbApi.getImageUrl(row.poster!, size: 'w154'),
                  row.id,
                  () => selectTmdb(row),
                ),
            if (scene != null)
              TextButton.icon(
                onPressed: scene,
                icon: const Icon(Icons.image_search),
                label: Text(
                  es ? 'Identificar con una escena' : 'Identify from a scene',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
