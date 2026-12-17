import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/utils/anime_synopsis.dart';
import 'package:jiruhub/utils/catalog_labels.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

typedef AnnouncementRole = ({String name, String? actor, String? image});

/// AniList can confirm just a year, or a month without a day. Never turn
/// these partial dates into a January 1 premiere or send a premature alert.
DateTime? announcementDate(Map<dynamic, dynamic> media) {
  final start = media['startDate'];
  if (start is! Map) return null;
  final year = start['year'], month = start['month'], day = start['day'];
  if (year is! int ||
      year < 1900 ||
      year > 9999 ||
      month is! int ||
      month < 1 ||
      month > 12 ||
      day is! int ||
      day < 1 ||
      day > 31) {
    return null;
  }
  final date = DateTime(year, month, day);
  return date.month == month ? date : null;
}

String? announcementDateLabel(Map<dynamic, dynamic> media, bool spanish) {
  final start = media['startDate'];
  if (start is! Map) return null;
  final year = start['year'], month = start['month'];
  if (year is! int || year < 1900 || year > 9999 || month is! int || month < 1 || month > 12) {
    return null;
  }
  const es = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  const en = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final name = (spanish ? es : en)[month - 1];
  final day = announcementDate(media)?.day;
  if (day == null) return '$name $year';
  return spanish ? '$day $name $year' : '$name $day, $year';
}

class AnimeAnnouncement {
  AnimeAnnouncement(
    this.item,
    this.media, {
    required this.spanish,
    this.localizedSynopsis,
    this.youtubeImages = false,
  });
  final bool youtubeImages;
  final Featured item;
  final Map<dynamic, dynamic> media;
  final bool spanish;
  final String? localizedSynopsis;

  String t(String es, String en) => spanish ? es : en;
  String get pending => t('Por confirmar', 'To be confirmed');

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
  static Map<dynamic, dynamic> _map(Object? value) => value is Map ? value : const {};
  static Iterable<Map<dynamic, dynamic>> _rows(Object? value) =>
      value is List ? value.whereType<Map<dynamic, dynamic>>() : const [];
  static String? _name(Map<dynamic, dynamic> row) => _text(_map(row['name'])['full']);

  String get title => _text(_map(media['title'])['romaji']) ?? item.title;
  String? get alternateTitle {
    final titles = _map(media['title']);
    final synonyms = media['synonyms'];
    return [
          if (spanish) titles['spanish'],
          titles['english'],
          item.title,
          if (synonyms is List)
            ...synonyms.whereType<String>().where((s) => RegExp(r'^[A-Za-z0-9]').hasMatch(s)),
          titles['native'],
        ]
        .map(_text)
        .whereType<String>()
        .where((s) => s.toLowerCase() != title.toLowerCase())
        .firstOrNull;
  }

  String? get poster =>
      PublicCoverRequest.url(_text(_map(media['coverImage'])['extraLarge'])) ??
      PublicCoverRequest.url(_text(_map(media['coverImage'])['large'])) ??
      PublicCoverRequest.url(item.cover);
  String? get banner =>
      PublicCoverRequest.url(_text(media['bannerImage'])) ?? PublicCoverRequest.url(item.backdrop);
  TrailerAsset? get trailer =>
      TrailerAsset.youtube(AnimeDiscovery.trailer(media) ?? item.youtubeId, provider: 'anilist');
  String? get preview => !youtubeImages || trailer == null
      ? null
      : 'https://i.ytimg.com/vi/${trailer!.reference}/hqdefault.jpg';

  int? get year {
    final value = _map(media['startDate'])['year'] ?? media['seasonYear'];
    return value is int && value > 0 ? value : item.artworkYear;
  }

  String get format => switch (media['format'] ?? item.artworkFormat) {
    'TV_SHORT' => t('TV corta', 'TV Short'),
    'MOVIE' => t('Película', 'Movie'),
    'SPECIAL' => t('Especial', 'Special'),
    'OVA' => 'OVA',
    'ONA' => 'ONA',
    'TV' => 'TV',
    _ => 'Anime',
  };
  String get season {
    final name = switch (media['season']) {
      'SPRING' => t('Primavera', 'Spring'),
      'SUMMER' => t('Verano', 'Summer'),
      'FALL' => t('Otoño', 'Fall'),
      'WINTER' => t('Invierno', 'Winter'),
      _ => null,
    };
    final parts = [name, year?.toString()].whereType<String>();
    return parts.isEmpty ? pending : parts.join(' ');
  }

  String? get source => switch (media['source']) {
    'LIGHT_NOVEL' => t('Novela ligera', 'Light novel'),
    'NOVEL' => t('Novela', 'Novel'),
    'WEB_NOVEL' => t('Novela web', 'Web novel'),
    'VISUAL_NOVEL' => t('Novela visual', 'Visual novel'),
    'VIDEO_GAME' => t('Videojuego', 'Video game'),
    'MANGA' => 'Manga',
    'ORIGINAL' => 'Original',
    'WEB_MANGA' => 'Manga web',
    'GAME' => t('Juego', 'Game'),
    'BOOK' => t('Libro', 'Book'),
    'OTHER' => t('Otra', 'Other'),
    _ => null,
  };

  List<String> get genres => {
    for (final genre in media['genres'] is List ? AnimeDiscovery.genres(media) : item.genres)
      if (genre.trim().isNotEmpty) CatalogLabels.genre(genre, spanish),
    if (_rows(_map(media['relations'])['edges']).any((e) => e['relationType'] == 'ADAPTATION'))
      t('Adaptación', 'Adaptation'),
  }.toList();

  String? get studio {
    final names = _rows(_map(media['studios'])['nodes'])
        .where((s) => s['isAnimationStudio'] == true)
        .map((s) => _text(s['name']))
        .whereType<String>()
        .toSet();
    return names.isEmpty ? null : names.join(' / ');
  }

  String? _credit(Set<String> roles) {
    final names = _rows(_map(media['staff'])['edges'])
        .where((e) => roles.contains(e['role']))
        .map((e) => _name(_map(e['node'])))
        .whereType<String>()
        .toSet();
    return names.isEmpty ? null : names.join(' / ');
  }

  List<AnnouncementRole> get cast => [
    for (final edge in _rows(_map(media['characters'])['edges']))
      if (_name(_map(edge['node'])) case final String name)
        (
          name: name,
          actor: _rows(edge['voiceActors']).map(_name).whereType<String>().firstOrNull,
          image: PublicCoverRequest.url(_text(_map(_map(edge['node'])['image'])['medium'])),
        ),
  ];

  String get synopsis {
    final text = AnimeSynopsis.select([
      localizedSynopsis,
      media['description'],
      item.overview,
    ], spanish: spanish);
    if (!spanish) return text;
    // AniList often supplies just this short boilerplate for future seasons.
    const ordinals = {
      'second': 'Segunda',
      'third': 'Tercera',
      'fourth': 'Cuarta',
      'fifth': 'Quinta',
      'sixth': 'Sexta',
      'seventh': 'Séptima',
      'eighth': 'Octava',
      'ninth': 'Novena',
      'tenth': 'Décima',
    };
    final match = RegExp(r'^The (\w+) season of (.+)$').firstMatch(text);
    final ordinal = ordinals[match?[1]];
    if (match != null && ordinal != null) return '$ordinal temporada de ${match[2]}';
    return text;
  }

  Map<String, String> get production {
    final author = _credit({'Original Creator', 'Original Story', 'Story & Art'});
    final episodes = media['episodes'] ?? item.episodeCount;
    final popularity = media['popularity'];
    final original = [author, source].whereType<String>().join(' · ');
    return {
      t('Estudio', 'Studio'): studio ?? pending,
      t('Dirección', 'Director'): _credit({'Director', 'Chief Director', 'Co-Director'}) ?? pending,
      t('Obra original', 'Original work'): original.isEmpty ? pending : original,
      t('Episodios', 'Episodes'): episodes is int && episodes > 0 ? '$episodes' : pending,
      t('Temporada de estreno', 'Release season'): season,
      t('Popularidad', 'Popularity'): popularity is int && popularity >= 0
          ? t('$popularity listas en AniList', '$popularity AniList lists')
          : pending,
    };
  }
}
