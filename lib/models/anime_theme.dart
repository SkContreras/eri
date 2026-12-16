/// A navigable public catalog link. Never pass a display label as an ID.
enum MusicEntityType { anime, artist, studio, series, playlist }

class MusicEntity {
  const MusicEntity(
    this.type,
    this.slug,
    this.name, {
    this.subtitle,
    this.artworkUrl,
  });
  final MusicEntityType type;
  final String slug, name;
  final String? subtitle, artworkUrl;
  String get key => '${type.name}/$slug';
  static String? readSlug(Object? raw) {
    final text = AnimeTheme.text(raw);
    return text != null &&
            text.length <= 200 &&
            RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(text)
        ? text
        : null;
  }

  static MusicEntity? read(MusicEntityType type, Object? value) {
    if (value is! Map) return null;
    final playlist = type == MusicEntityType.playlist;
    final slug = readSlug(playlist ? value['id'] : value['slug']);
    final label = value['name'] ?? value['title'];
    final name = label is Map
        ? AnimeTheme.text(label['main']) ?? AnimeTheme.readAnimeTitle(label)
        : AnimeTheme.text(label);
    if (slug == null ||
        name == null ||
        name.length > 350 ||
        (playlist && value['visibility'] != 'PUBLIC')) {
      return null;
    }
    final alt = label is Map
        ? AnimeTheme.text(label['native'])
        : AnimeTheme.text(value['subtitle']);
    final images = value['images'];
    final art = AnimeTheme.selectArtwork(
      images is Map ? images['nodes'] : images,
    );
    return MusicEntity(
      type,
      slug,
      name,
      subtitle: alt == name ? null : alt,
      artworkUrl:
          art ??
          AnimeTheme.artworkUri(
            AnimeTheme.text(value['artworkUrl']),
          )?.toString(),
    );
  }

  static List<MusicEntity> list(MusicEntityType type, Object? values) {
    final rows = values is Map ? values['nodes'] : values;
    if (rows is! List) return const [];
    final result = <String, MusicEntity>{};
    for (final item in rows.take(50)) {
      final link = read(type, item);
      if (link != null) result[link.key] = link;
    }
    return List.unmodifiable(result.values);
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'slug': slug,
    if (subtitle != null) 'subtitle': subtitle,
    if (artworkUrl != null) 'artworkUrl': artworkUrl,
  };
}

/// One safe, spoiler-free opening or ending entry from AnimeThemes.
/// Browser destinations are deliberately separate from the audio destination.
class AnimeTheme {
  const AnimeTheme({
    required this.id,
    required this.aniListId,
    required this.slug,
    required this.title,
    this.entryId,
    this.type = '',
    this.artists = const [],
    this.audioUrl,
    this.videoUrl,
    this.pageUrl,
    this.artworkUrl,
    this.animeTitle,
    this.animeYear,
    this.episodes,
    this.season,
    this.songId,
    this.artistLinks = const [],
    this.studios = const [],
    this.series = const [],
    this.spoiler = false,
    this.nsfw = false,
    this.youtubeResourceUrl,
    this.spotifyResourceUrl,
  });

  final String id;
  final int? aniListId, entryId;
  final String slug, type, title;
  final List<String> artists;
  final String? audioUrl, videoUrl, pageUrl, episodes;
  final String? artworkUrl;
  final String? animeTitle;
  final int? animeYear, songId;
  final String? season;
  final List<MusicEntity> artistLinks, studios, series;
  MusicEntity? get anime {
    final path = trustedMediaUri(pageUrl)?.pathSegments;
    if (path == null || path.length < 2 || path.first != 'anime') return null;
    final slug = MusicEntity.readSlug(path[1]);
    final name = displayAnimeTitle;
    if (slug == null || name == null) return null;
    return MusicEntity(
      MusicEntityType.anime,
      slug,
      name,
      artworkUrl: artworkUrl,
    );
  }

  /// A range like "1-" means "from episode 1", not a unique episode.
  int? get specificEpisode {
    final match = RegExp(
      r'^0*([1-9]\d{0,4})(?:\s*[-–—]\s*0*([1-9]\d{0,4}))?$',
    ).firstMatch(episodes?.trim() ?? '');
    if (match == null || match[2] != null && match[1] != match[2]) return null;
    return int.tryParse(match[1]!);
  }

  static String? readSeason(Object? raw) {
    final text = AnimeTheme.text(raw)?.toUpperCase();
    return const {'WINTER', 'SPRING', 'SUMMER', 'FALL'}.contains(text)
        ? text
        : null;
  }

  final bool spoiler, nsfw;
  final String? youtubeResourceUrl, spotifyResourceUrl;

  String get key => entryId == null ? '$aniListId:$id' : 'entry:$entryId';
  bool get playable => trustedMediaUri(audioUrl) != null && !spoiler;

  String? get displayAnimeTitle {
    if (animeTitle != null) return animeTitle;
    final segments = trustedMediaUri(pageUrl)?.pathSegments;
    if (segments == null || segments.length < 2 || segments.first != 'anime') {
      return null;
    }
    final words = segments[1].split('_').where((word) => word.isNotEmpty);
    return text(
      words.map((word) => word[0].toUpperCase() + word.substring(1)).join(' '),
    );
  }

  static String? readAnimeTitle(Object? value) {
    if (value is Map<Object?, Object?>) {
      return text(value['romaji']) ??
          text(value['english']) ??
          text(value['native']);
    }
    return text(value);
  }

  static int? readAnimeYear(Object? value) {
    final year = integer(value);
    return year != null && year >= 1900 && year <= 2100 ? year : null;
  }

  String? get youtubeId {
    final uri = youtubeUri(youtubeResourceUrl);
    return uri?.host == 'youtu.be'
        ? uri!.pathSegments.single
        : uri?.queryParameters['v'];
  }

  String get _search => [
    title,
    if (artists.isNotEmpty) artists.first,
  ].where((value) => value.trim().isNotEmpty).join(' ');

  String get youtubeSearchUrl => Uri.https('www.youtube.com', '/results', {
    'search_query': _search,
  }).toString();

  String get youtubeUrl =>
      youtubeUri(youtubeResourceUrl)?.toString() ?? youtubeSearchUrl;

  String get spotifyUrl =>
      spotifyUri(spotifyResourceUrl)?.toString() ??
      'https://open.spotify.com/search/${Uri.encodeComponent(_search)}';

  /// Recheck at the playback boundary as well as when parsing remote/cache data.
  /// A suffix check including the dot rejects lookalike hosts and user-info URLs.
  static Uri? trustedMediaUri(String? raw) {
    final uri = _httpsUri(raw);
    if (uri == null ||
        !(uri.host == 'animethemes.moe' ||
            uri.host.endsWith('.animethemes.moe'))) {
      return null;
    }
    return uri;
  }

  static Uri? artworkUri(String? raw) {
    final uri = _httpsUri(raw);
    if (uri == null) return null;
    // AnimeThemes serves some images through its public object storage.
    if (uri.host == 'pub-92474f7785774e91a790e086dfa6b2ef.r2.dev' &&
        uri.path.startsWith('/anime/')) {
      return uri;
    }
    return trustedMediaUri(raw);
  }

  static String? selectArtwork(Object? images) {
    if (images is! List<Object?>) return null;
    const priorities = {'BANNER': 3, 'SMALL_COVER': 2, 'LARGE_COVER': 1};
    String? result;
    var highest = 0;
    for (final image in images.whereType<Map<Object?, Object?>>()) {
      final priority = priorities[text(image['facet'])?.toUpperCase()];
      final url = artworkUri(text(image['link']));
      if (priority == null || url == null) continue;
      // Some desktop codecs can't decode the small AVIF. Prefer a format
      // natively decoded by Flutter. Retain AVIF when it is the only image.
      final supported = RegExp(
        r'\.(?:jpe?g|png|webp)$',
        caseSensitive: false,
      ).hasMatch(url.path);
      final rank = priority + (supported ? 4 : 0);
      if (rank > highest) {
        result = url.toString();
        highest = rank;
      }
    }
    return result;
  }

  static Uri? youtubeUri(String? raw) {
    final uri = _httpsUri(raw);
    if (uri == null) return null;
    if (uri.host == 'youtu.be' &&
        uri.pathSegments.length == 1 &&
        RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(uri.pathSegments.first)) {
      return uri;
    }
    if (!const {
      'youtube.com',
      'www.youtube.com',
      'music.youtube.com',
    }.contains(uri.host)) {
      return null;
    }
    final id = uri.queryParameters['v'];
    return uri.path == '/watch' &&
            id != null &&
            RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)
        ? uri
        : null;
  }

  static Uri? spotifyUri(String? raw) {
    final uri = _httpsUri(raw);
    if (uri == null || uri.host != 'open.spotify.com') return null;
    final segments = uri.pathSegments;
    return segments.length == 2 &&
            segments.first == 'track' &&
            RegExp(r'^[A-Za-z0-9]+$').hasMatch(segments.last)
        ? uri
        : null;
  }

  static Uri? _httpsUri(String? raw) {
    if (raw == null ||
        raw.isEmpty ||
        raw.length > 4096 ||
        raw != raw.trim() ||
        RegExp(r'[\x00-\x20\x7f\\]').hasMatch(raw)) {
      return null;
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.hasFragment) {
      return null;
    }
    return uri;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'aniListId': aniListId,
    'entryId': entryId,
    'slug': slug,
    'type': type,
    'title': title,
    'artists': artists,
    'audioUrl': audioUrl,
    'videoUrl': videoUrl,
    'pageUrl': pageUrl,
    'artworkUrl': artworkUrl,
    'animeTitle': animeTitle,
    'animeYear': animeYear,
    'episodes': episodes,
    if (songId != null) 'songId': songId,
    if (season != null) 'season': season,
    if (artistLinks.isNotEmpty)
      'artistLinks': [for (final e in artistLinks) e.toJson()],
    if (studios.isNotEmpty) 'studios': [for (final e in studios) e.toJson()],
    if (series.isNotEmpty) 'series': [for (final e in series) e.toJson()],
    'spoiler': spoiler,
    'nsfw': nsfw,
    'youtubeResourceUrl': youtubeResourceUrl,
    'spotifyResourceUrl': spotifyResourceUrl,
  };

  /// Cache contents are untrusted input, just like a network response.
  static AnimeTheme? fromJson(Object? value, {required bool allowNsfw}) {
    if (value is! Map) return null;
    final id = text(value['id']);
    final aniListId = integer(value['aniListId']);
    final entry = integer(value['entryId']);
    final entryId = entry != null && entry > 0 ? entry : null;
    final slug = text(value['slug']);
    final title = text(value['title']);
    if (id == null ||
        (entryId == null && (aniListId == null || aniListId <= 0)) ||
        slug == null ||
        title == null ||
        value['spoiler'] != false ||
        value['nsfw'] is! bool ||
        (!allowNsfw && value['nsfw'] == true)) {
      return null;
    }
    final rawArtists = value['artists'];
    final artists = rawArtists is List
        ? rawArtists.map(text).whereType<String>().take(20).toList()
        : <String>[];
    return AnimeTheme(
      id: id,
      aniListId: aniListId,
      entryId: entryId,
      slug: slug,
      type: text(value['type']) ?? '',
      title: title,
      artists: List.unmodifiable(artists),
      audioUrl: trustedMediaUri(text(value['audioUrl']))?.toString(),
      videoUrl: trustedMediaUri(text(value['videoUrl']))?.toString(),
      pageUrl: trustedMediaUri(text(value['pageUrl']))?.toString(),
      artworkUrl: artworkUri(text(value['artworkUrl']))?.toString(),
      animeTitle: text(value['animeTitle']),
      animeYear: readAnimeYear(value['animeYear']),
      episodes: text(value['episodes']),
      songId: integer(value['songId']),
      season: readSeason(value['season']),
      artistLinks: MusicEntity.list(
        MusicEntityType.artist,
        value['artistLinks'],
      ),
      studios: MusicEntity.list(MusicEntityType.studio, value['studios']),
      series: MusicEntity.list(MusicEntityType.series, value['series']),
      nsfw: value['nsfw'] == true,
      youtubeResourceUrl: youtubeUri(
        text(value['youtubeResourceUrl']),
      )?.toString(),
      spotifyResourceUrl: spotifyUri(
        text(value['spotifyResourceUrl']),
      )?.toString(),
    );
  }

  static String? text(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isNotEmpty && trimmed.length <= 4096 ? trimmed : null;
  }

  static int? integer(Object? value) => value is int
      ? value
      : value is String
      ? int.tryParse(value)
      : null;
}
