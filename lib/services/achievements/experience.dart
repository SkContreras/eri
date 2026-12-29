import 'catalog.dart';

/// Progress within one level. The lifetime total never resets on level-up.
/// Keep thresholds in sync with eri_account.xp_snapshot in the migration.
class Experience {
  const Experience._(
    this.episodes,
    this.anime,
    this.achievements,
    this.total,
    this.number,
    this.xp,
    this.nextXp,
  );

  static const perEpisode = 10;
  static const perAnime = 100;
  final int episodes, anime, achievements;
  final int total, number, xp, nextXp;
  int get remaining => nextXp - xp;
  int get episodeXp => episodes * perEpisode;
  int get animeXp => anime * perAnime;
  double get fraction => xp / nextXp;

  // 100, 150, 200… XP between consecutive levels.
  static int threshold(int level) => 25 * (level - 1) * (level + 2);

  static Experience _from(int episodes, int anime, int awards) {
    final total = episodes * perEpisode + anime * perAnime + awards;
    var low = 1, high = 2;
    while (threshold(high) <= total) {
      low = high;
      high *= 2;
    }
    while (high - low > 1) {
      final mid = (low + high) ~/ 2;
      if (threshold(mid) <= total) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return Experience._(
      episodes,
      anime,
      awards,
      total,
      low,
      total - threshold(low),
      threshold(low + 1) - threshold(low),
    );
  }

  /// Local-only projection of the existing deduplicated ledger. Never uploaded.
  factory Experience.local({
    required int episodes,
    required int anime,
    required Iterable<Prize> earned,
  }) => _from(
    episodes,
    anime,
    earned.toSet().fold<int>(0, (sum, p) => sum + p.rarity.xp),
  );

  /// Only accept a complete, internally consistent private RPC snapshot.
  /// An older deployment can still serve medals without advertising a level.
  static Experience? fromServer(Object? data) {
    if (data is! Map) return null;
    final episodes = data['episodes'], anime = data['anime'];
    final awards = data['achievements'];
    if (episodes is! int ||
        episodes < 0 ||
        episodes > 2147483647 ||
        anime is! int ||
        anime < 0 ||
        anime > episodes ||
        awards is! int ||
        awards < 0 ||
        awards > 2147483647) {
      return null;
    }
    final value = _from(episodes, anime, awards);
    if (data['total'] != value.total ||
        data['number'] != value.number ||
        data['xp'] != value.xp ||
        data['nextXp'] != value.nextXp) {
      return null;
    }
    return value;
  }
}
