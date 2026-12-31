import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/providers/aniskip_provider.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/data/services/recommendation_diagnostics.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

enum SetupStep { catalog, sources, playback, extras, summary }

class SetupPreferences extends StatelessWidget {
  const SetupPreferences({
    super.key,
    required this.step,
    required this.es,
    required this.busy,
    required this.save,
  });
  final SetupStep step;
  final bool es, busy;
  final void Function(Future<void> Function()) save;

  String t(String a, String b) => es ? a : b;

  @override
  Widget build(BuildContext context) {
    final box = JiruHubStorage.settings;
    final skip = box.get(SettingKey.aniSkip) != false;
    final previews = box.get(SettingKey.homeYouTubePreview) == true;
    Widget option(
      String key,
      String title,
      String explanation, {
      bool? value,
      Future<void> Function(bool)? apply,
      bool enabled = true,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xff21263c),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          key: ValueKey('setup-$key'),
          isThreeLine: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 7,
          ),
          title: Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Text(
              title,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: enabled ? Colors.white : Colors.white60,
                fontSize: 16,
              ),
            ),
          ),
          subtitle: Text(
            explanation,
            style: TextStyle(
              fontSize: 13,
              height: 1.38,
              color: enabled ? const Color(0xffc4cbe1) : Colors.white54,
            ),
          ),
          value: enabled && (value ?? box.get(key) == true),
          onChanged: !enabled || busy
              ? null
              : (v) => save(
                  () => apply?.call(v) ?? JiruHubStorage.setSetting(key, v),
                ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: switch (step) {
        SetupStep.catalog => [
          option(
            SettingKey.homeOnlineDiscovery,
            t('Catálogo y recomendaciones', 'Catalog and recommendations'),
            t(
              'Verás estrenos, tendencias y «Para ti». AniList puede recibir hasta 20 títulos de tu historial y biblioteca, sus identificadores y hasta 3 géneros o etiquetas. Tus notas y tu progreso se quedan en el equipo.',
              'See new releases, trends and For You. AniList may receive up to 20 titles from your history and library, their IDs and up to 3 genres or tags. Ratings and progress stay on this device.',
            ),
            apply: (v) async {
              await AnimeDiscovery.setEnabled(v);
              if (!v) {
                HeroTmdbArtwork.clear();
                RecommendationDiagnostics.clear();
              }
            },
          ),
          option(
            SettingKey.homeMetadata,
            t('Reunir episodios y fuentes', 'Group episodes and sources'),
            t(
              'Compara temporadas y reúne las fuentes de una misma serie. Eri consulta títulos e identificadores en AniList, Jikan, Kitsu y Ani.zip. Si vinculaste TMDB, también puede consultarlo.',
              'Match seasons and group sources for the same series. Eri looks up titles and IDs with AniList, Jikan, Kitsu and Ani.zip. It can also use TMDB if linked.',
            ),
            apply: (v) async {
              await AnimeDiscovery.setMetadataEnabled(v);
              if (!v) HeroTmdbArtwork.clear();
            },
          ),
          option(
            SettingKey.discoverOnlineMetadata,
            t('Buscar con AniList', 'Search with AniList'),
            t(
              'Añade resultados a Descubrir. AniList recibe los términos de búsqueda, los filtros y los títulos que consultas.',
              'Add results to Discover. AniList receives your search terms, filters and the titles you look up.',
            ),
          ),
        ],
        SetupStep.playback => [
          option(
            SettingKey.aniSkip,
            t(
              'Detectar introducciones y créditos',
              'Detect intros and credits',
            ),
            t(
              'AniSkip localiza esos momentos cuando hay datos disponibles. Recibe el ID de MyAnimeList, el número del episodio y su duración.',
              'AniSkip finds these scenes when timestamps are available. It receives the MyAnimeList ID, episode number and running time.',
            ),
            value: skip,
            apply: (v) async {
              await JiruHubStorage.setSetting(SettingKey.aniSkip, v);
              if (!v) AniSkipProvider.shared.clear();
            },
          ),
          option(
            SettingKey.introAutoSkip,
            t('Saltar la introducción', 'Skip the intro'),
            t(
              'Tienes cinco segundos para cancelar. Si lo desactivas, puedes saltarla con un botón.',
              'You have five seconds to cancel. Turn this off to use the skip button instead.',
            ),
            value: box.get(SettingKey.introAutoSkip) != false,
            enabled: skip,
          ),
          option(
            SettingKey.creditsAutoNext,
            t('Pasar al siguiente episodio', 'Play the next episode'),
            t(
              'Al empezar los créditos, Eri espera cinco segundos y continúa. Puedes cancelar la cuenta atrás para ver el final.',
              'When the credits start, Eri waits five seconds before continuing. Cancel the countdown to watch the ending.',
            ),
            value: box.get(SettingKey.creditsAutoNext) != false,
            enabled: skip,
          ),
          if (!skip)
            Text(
              t(
                'Activa la detección para usar los saltos automáticos.',
                'Enable detection to use automatic skipping.',
              ),
            ),
        ],
        SetupStep.extras => [
          option(
            SettingKey.animeThemesEnabled,
            'AnimeThemes',
            t(
              'Busca openings y endings en Música, incluso sin cuenta. AnimeThemes recibe búsquedas e identificadores y carga portadas y fragmentos. Si lo desactivas, la música se detiene y se borra su caché.',
              'Find openings and endings in Music, even without an account. AnimeThemes receives searches and IDs and loads covers and clips. Disabling stops music and clears its cache.',
            ),
            value: AnimeThemesProvider.enabled,
            apply: AnimeThemesProvider.setEnabled,
          ),
          option(
            SettingKey.homeYouTubePreview,
            t('Avances de YouTube', 'YouTube previews'),
            t(
              'Permite conectar con YouTube para ver avances en Inicio y en las fichas. Pueden reproducirse automáticamente según tu perfil de rendimiento.',
              'Allow YouTube to show trailers on Home and detail pages. They may autoplay depending on your performance settings.',
            ),
          ),
          option(
            SettingKey.homeTrailerAudio,
            t('Sonido en los avances', 'Trailer sound'),
            t(
              'Desactívalo para ver avances en silencio. El volumen de los episodios se mantiene.',
              'Turn off for silent previews. Episode volume stays the same.',
            ),
            value: JiruHubStorage.trailerAudio.soundEnabled,
            enabled: previews,
            apply: JiruHubStorage.setTrailerSound,
          ),
        ],
        _ => const <Widget>[],
      },
    );
  }
}
