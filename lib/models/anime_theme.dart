/// One safe, spoiler-free opening or ending entry from AnimeThemes.
/// Browser destinations are deliberately separate from the audio destination.
class AnimeTheme {
  const AnimeTheme({
    required this.id,
    required this.aniListId,
    required this.slug,
    required this.title,
    this.type = '',
    this.artists = const [],
    this.audioUrl,
    this.videoUrl,
    this.pageUrl,
    this.episodes,
    this.spoiler = false,
    this.nsfw = false,
    this.youtubeResourceUrl,
    this.spotifyResourceUrl,
  });

  final String id;
  final int aniListId;
  final String slug, type, title;
  final List<String> artists;
  final String? audioUrl, videoUrl, pageUrl, episodes;
  final bool spoiler, nsfw;
  final String? youtubeResourceUrl, spotifyResourceUrl;

  String get key => '$aniListId:$id';
  bool get playable => trustedMediaUri(audioUrl) != null && !spoiler;

  String get _search => [
    title,
    if (artists.isNotEmpty) artists.first,
  ].where((value) => value.trim().isNotEmpty).join(' ');

  String get youtubeUrl =>
      youtubeUri(youtubeResourceUrl)?.toString() ??
      Uri.https('www.youtube.com', '/results', {
        'search_query': _search,
      }).toString();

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
    'slug': slug,
    'type': type,
    'title': title,
    'artists': artists,
    'audioUrl': audioUrl,
    'videoUrl': videoUrl,
    'pageUrl': pageUrl,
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
    final slug = text(value['slug']);
    final title = text(value['title']);
    if (id == null ||
        aniListId == null ||
        aniListId <= 0 ||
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
      slug: slug,
      type: text(value['type']) ?? '',
      title: title,
      artists: List.unmodifiable(artists),
      audioUrl: trustedMediaUri(text(value['audioUrl']))?.toString(),
      videoUrl: trustedMediaUri(text(value['videoUrl']))?.toString(),
      pageUrl: trustedMediaUri(text(value['pageUrl']))?.toString(),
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
