enum TrailerSource { youtube, directVideo }

/// Validated, immutable media reference with optional provider metadata.
/// Missing metadata is unknown, not inferred from the anime itself.
class TrailerAsset {
  const TrailerAsset._({
    required this.source,
    required this.reference,
    required this.provider,
    this.language,
    this.official = false,
    this.duration,
    this.resolution,
  });

  final TrailerSource source;
  final String reference;
  final String provider;
  final String? language;
  final bool official;
  final Duration? duration;

  /// Vertical video resolution in pixels, when reported by the provider.
  final int? resolution;

  static TrailerAsset? youtube(
    String? id, {
    String provider = 'youtube',
    String? language,
    bool official = false,
    Duration? duration,
    int? resolution,
  }) {
    if (id == null || !RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) {
      return null;
    }
    return _validated(
      source: TrailerSource.youtube,
      reference: id,
      provider: provider,
      language: language,
      official: official,
      duration: duration,
      resolution: resolution,
    );
  }

  /// Caller must supply an authorized direct media URL, never an extracted
  /// embed. URL validation does not itself establish playback rights.
  static TrailerAsset? direct(
    String? url, {
    String provider = 'direct',
    String? language,
    bool official = false,
    Duration? duration,
    int? resolution,
  }) {
    final uri = Uri.tryParse(url ?? '');
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) return null;
    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
    const excludedHosts = [
      'youtube.com', 'youtu.be', 'googlevideo.com', 'youtube-nocookie.com',
    ];
    if (excludedHosts.any((domain) =>
        host == domain || host.endsWith('.$domain'))) return null;
    return _validated(
      source: TrailerSource.directVideo,
      reference: uri.toString(),
      provider: provider,
      language: language,
      official: official,
      duration: duration,
      resolution: resolution,
    );
  }

  static TrailerAsset? _validated({
    required TrailerSource source,
    required String reference,
    required String provider,
    String? language,
    required bool official,
    Duration? duration,
    int? resolution,
  }) {
    final name = provider.trim();
    if (name.isEmpty) return null;
    final locale = language?.trim().replaceAll('_', '-');
    return TrailerAsset._(
      source: source,
      reference: reference,
      provider: name,
      language: locale == null || locale.isEmpty ? null : locale,
      official: official,
      duration: duration != null && duration > Duration.zero ? duration : null,
      resolution: resolution != null && resolution > 0 ? resolution : null,
    );
  }
}
