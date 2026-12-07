class Featured {
  const Featured({
    required this.title, required this.overview, required this.meta,
    required this.backdrop, required this.reason, required this.match,
    this.previewUrl, this.youtubeId, this.cover, this.secondaryBackdrop, this.titleLogo,
    this.anilistId, this.malId, this.genres = const [], this.artworkYear, this.artworkFormat,
    this.artworkAliases = const [],
  });
  final String title, overview, reason, backdrop;
  String get identity => anilistId == null ? 'title:$title' : 'anilist:$anilistId';
  final List<String> meta;
  final int? match, anilistId, malId;
  final List<String> genres, artworkAliases;
  final int? artworkYear;
  final String? artworkFormat;
  final String? previewUrl;
  final String? youtubeId, cover, secondaryBackdrop, titleLogo;
}

