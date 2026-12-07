class Featured {
  const Featured({
    required this.title, required this.overview, required this.meta,
    required this.backdrop, required this.reason, required this.match,
    this.previewUrl, this.youtubeId, this.cover, this.secondaryBackdrop, this.titleLogo,
    this.anilistId, this.genres = const [],
  });
  final String title, overview, reason, backdrop;
  String get identity => anilistId == null ? 'title:$title' : 'anilist:$anilistId';
  final List<String> meta;
  final int? match, anilistId;
  final List<String> genres;
  final String? previewUrl;
  final String? youtubeId, cover, secondaryBackdrop, titleLogo;
}

