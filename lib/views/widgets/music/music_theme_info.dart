import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/music_catalog.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/detail/music_artwork_thumbnail.dart';
import 'music_share.dart';
import 'music_track_card.dart';

class MusicThemeInfo extends StatelessWidget {
  const MusicThemeInfo({
    super.key,
    required this.theme,
    required this.es,
    required this.accent,
    required this.open,
    required this.browse,
    required this.search,
    required this.season,
    required this.enabled,
    required this.openAnime,
    this.busy = false,
    this.duration,
    this.source,
  });
  final AnimeTheme theme;
  final bool es, enabled, busy;
  final Color accent;
  final ValueChanged<String> open, search;
  final ValueChanged<MusicEntity> browse;
  final ValueChanged<MusicSeason> season;
  final ValueChanged<int?> openAnime;
  final String? duration, source;
  String t(String a, String b) => es ? a : b;

  static const _secondary = Color(0xffb1c2cf);
  static const _text = TextStyle(
    fontSize: 14,
    height: 1.4,
    fontWeight: FontWeight.w600,
    color: Colors.white,
    fontFamilyFallback: ['Noto Sans CJK JP', 'Noto Sans JP', 'Yu Gothic UI'],
  );

  Widget _section(IconData icon, String label, List<Widget> values) => Padding(
    padding: const EdgeInsets.only(top: 17),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: _secondary, size: 16),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  color: _secondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        Wrap(spacing: 7, runSpacing: 7, children: values),
      ],
    ),
  );

  Widget _link(
    String value,
    VoidCallback onTap, {
    String? secondary,
    bool work = false,
  }) => Material(
    borderRadius: BorderRadius.circular(11),
    color: Colors.white.withValues(alpha: .045),
    child: InkWell(
      borderRadius: BorderRadius.circular(11),
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          mainAxisSize: work ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Flexible(
              fit: work ? FlexFit.tight : FlexFit.loose,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    maxLines: work ? 3 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: _text,
                  ),
                  if (secondary != null && secondary.trim().isNotEmpty)
                    Text(
                      secondary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text.copyWith(
                        color: _secondary,
                        fontWeight: FontWeight.w400,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            if (enabled) ...[
              const SizedBox(width: 10),
              Icon(Icons.chevron_right_rounded, color: accent, size: 18),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _external(IconData icon, String label, String url) => TextButton.icon(
    onPressed: () => open(url),
    icon: Icon(icon, size: 17),
    label: Text(label, maxLines: 2),
    style: TextButton.styleFrom(
      foregroundColor: accent,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    ),
  );

  Widget _header() {
    final kind = switch (theme.type) {
      'OP' => 'Opening',
      'ED' => 'Ending',
      'IN' => t('Canción insertada', 'Insert song'),
      _ => null,
    };
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: .18),
            accent.withValues(alpha: .035),
          ],
        ),
        border: Border.all(color: accent.withValues(alpha: .17)),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 62,
            child: MusicArtworkThumbnail(
              theme: theme,
              accent: accent,
              allowNetwork: enabled,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    theme.slug,
                    if (kind != null) kind,
                    if (duration != null) duration,
                  ].join('  ·  '),
                  style: TextStyle(
                    color: accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  theme.title,
                  style: _text.copyWith(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _destinations() {
    final episode = theme.specificEpisode;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('music-anime-detail'),
                onPressed: busy ? null : () => openAnime(null),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: const Color(0xff0c1721),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
                icon: const Icon(Icons.movie_outlined, size: 17),
                label: Text(t('Ficha del anime', 'Anime details')),
              ),
              MusicShareButton(track: theme, es: es),
              if (episode != null)
                OutlinedButton.icon(
                  key: const ValueKey('music-anime-episode'),
                  onPressed: busy ? null : () => openAnime(episode),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: accent,
                    side: BorderSide(color: accent.withValues(alpha: .55)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    t('Ver episodio $episode', 'Watch episode $episode'),
                  ),
                ),
            ],
          ),
          if (busy) ...[
            const SizedBox(height: 9),
            LinearProgressIndicator(minHeight: 2, color: accent),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = theme.displayAnimeTitle;
    final work = theme.anime;
    final year = theme.animeYear, part = theme.season;
    return ListView(
      key: const ValueKey('music-track-details'),
      padding: const EdgeInsets.fromLTRB(17, 16, 17, 18),
      children: [
        _header(),
        if (title != null) ...[
          _section(
            Icons.library_music_outlined,
            t('Más temas de este anime', 'More themes from this anime'),
            [
              _link(
                title,
                () => work == null ? search(title) : browse(work),
                work: true,
              ),
            ],
          ),
          if (enabled) _destinations(),
        ],
        if (theme.artists.isNotEmpty || theme.artistLinks.isNotEmpty)
          _section(Icons.mic_none_rounded, t('Artista', 'Artist'), [
            for (final link in theme.artistLinks)
              _link(link.name, () => browse(link), secondary: link.subtitle),
            for (final name in theme.artists)
              if (!theme.artistLinks.any((e) => e.name == name))
                _link(name, () => search(name)),
          ]),
        for (final group in [theme.studios, theme.series])
          if (group.isNotEmpty)
            _section(
              group.first.type == MusicEntityType.studio
                  ? Icons.movie_outlined
                  : Icons.collections_bookmark_outlined,
              musicLinkLabel(group.first.type, es),
              [for (final link in group) _link(link.name, () => browse(link))],
            ),
        if (year != null && part != null)
          _section(Icons.calendar_month_outlined, t('Temporada', 'Season'), [
            _link(
              '${musicSeasonName(part, es)} $year',
              () => season((year: year, season: part)),
            ),
          ])
        else if (year != null)
          _section(Icons.calendar_month_outlined, 'music.anime-year'.i18n, [
            Text('$year'),
          ]),
        if (theme.episodes != null || source != null)
          Padding(
            padding: const EdgeInsets.only(top: 17),
            child: Text(
              [
                if (theme.episodes != null)
                  '${'detail.music-episodes'.i18n} ${theme.episodes}',
                if (source != null) source!,
              ].join('   ·   '),
              style: const TextStyle(
                fontSize: 13,
                color: _secondary,
                height: 1.4,
              ),
            ),
          ),
        const Divider(color: Colors.white12, height: 30),
        Wrap(
          spacing: 5,
          runSpacing: 3,
          children: [
            if (AnimeTheme.trustedMediaUri(theme.pageUrl) case final url?)
              _external(Icons.open_in_new, 'AnimeThemes.moe', url.toString()),
            _external(
              Icons.smart_display_outlined,
              'music.youtube-search'.i18n,
              theme.youtubeSearchUrl,
            ),
            _external(
              Icons.graphic_eq,
              theme.spotifyResourceUrl == null
                  ? 'music.spotify-search'.i18n
                  : 'Spotify',
              theme.spotifyUrl,
            ),
          ],
        ),
      ],
    );
  }
}
