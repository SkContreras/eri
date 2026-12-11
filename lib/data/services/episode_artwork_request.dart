/// Episode ordinals use inclusive, one-based bounds.
const episodeArtworkPageSize = 20;
const episodeArtworkWindowSize = 40;

typedef EpisodeArtworkLoader =
    EpisodeArtworkRequest Function(
      int malId,
      int episodeCount,
      int firstEpisode,
      int lastEpisode,
    );

/// One consumer's interest in episode artwork. Cancelling this handle must not
/// cancel another consumer of the same release or discard already fetched art.
class EpisodeArtworkRequest {
  EpisodeArtworkRequest({
    required this.images,
    void Function()? onCancel,
    bool Function()? shouldRetry,
  }) : _onCancel = onCancel,
       _shouldRetry = shouldRetry;

  final Future<Map<int, String>> images;
  final void Function()? _onCancel;
  final bool Function()? _shouldRetry;
  bool _cancelled = false;

  bool get cancelled => _cancelled;

  /// A partial result or temporary failure must not be cached as confirmed
  /// absence. Callers may retry on renewed demand, without a rebuild loop.
  bool get retryable => _shouldRetry?.call() ?? false;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _onCancel?.call();
  }
}
