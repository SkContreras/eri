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
  final int? animeYear;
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
      final rank = priorities[text(image['facet'])?.toUpperCase()] ?? 0;
      if (rank <= highest) continue;
      final url = artworkUri(text(image['link']));
      if (url != null) {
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
