enum FeaturedMediaState {
  idle, waiting, resolving, loading, buffering, playing, paused,
  finished, failed, suspended;

  bool get holdsCarousel => switch (this) {
    waiting || resolving || loading || buffering || playing || paused => true,
    _ => false,
  };
}
