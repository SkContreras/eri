class Featured {
  const Featured({
    required this.title, required this.overview, required this.meta,
    required this.backdrop, required this.reason, required this.match,
    this.youtubeId, this.cover, this.secondaryBackdrop, this.titleLogo,
    this.coverHeaders,
    this.anilistId, this.malId, this.genres = const [], this.artworkYear, this.artworkFormat,
    this.artworkAliases = const [], this.trailerAniListId, this.trailerHasPrequel,
    this.trailerSeasonNumber, this.recommendationId, this.episodeCount,
    this.streamingLinks = const {}, this.adult = false,
  });
  final String title, overview, reason, backdrop;
  final bool adult;
  String get identity => anilistId == null ? 'title:$title' : 'anilist:$anilistId';
  final List<String> meta;
  final int? match, anilistId, malId, recommendationId, episodeCount;
  final List<String> genres, artworkAliases;
  final int? artworkYear, trailerAniListId, trailerSeasonNumber;
  final bool? trailerHasPrequel;
  final String? artworkFormat;
  final String? youtubeId, cover, secondaryBackdrop, titleLogo;
  final Map<String, String>? coverHeaders;
  final Map<String, Uri> streamingLinks;
}

