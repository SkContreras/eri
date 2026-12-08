enum TrailerSource { youtube }

/// Validated, immutable media reference with optional provider metadata.
/// Missing metadata is unknown, not inferred from the anime itself.
class TrailerAsset {
  const TrailerAsset._({
    required this.reference,
    required this.provider,
    this.language,
    this.official = false,
    this.duration,
    this.resolution,
  });

  TrailerSource get source => TrailerSource.youtube;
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
    final name = provider.trim();
    if (name.isEmpty) return null;
    final locale = language?.trim().replaceAll('_', '-');
    return TrailerAsset._(
      reference: id,
      provider: name,
      language: locale == null || locale.isEmpty ? null : locale,
      official: official,
      duration: duration != null && duration > Duration.zero ? duration : null,
      resolution: resolution != null && resolution > 0 ? resolution : null,
    );
  }
}
