import 'package:jiruhub/models/extension.dart';
import 'anime_title_evidence.dart';
import 'official_anime_structure.dart';

typedef RankedRelease = ({
  OfficialInstallment release,
  int score,
  bool eligible,
});

/// This is for detail suggestions only. Automatic playback and migration still
/// require a corroborated release and unambiguous episode destinations.
abstract final class DetailRanking {
  static Set<String> _tokens(String text) => AnimeTitleEvidence.variant(
    text
        .substring(0, text.length.clamp(0, 4096))
        .replaceAll(RegExp('<[^>]*>'), ' '),
  ).split(' ').where((w) => w.isNotEmpty).toSet();

  static bool _near(String title, String alias) {
    final a = _tokens(title), b = _tokens(alias);
    if (a.length < 4 || b.length < 4) return false;
    final other = a.difference(b).union(b.difference(a));
    if (other.any(
      (w) => RegExp(
        r'\d|^(season|part|ova|movie|special|remake|film|pelicula)$',
      ).hasMatch(w),
    ))
      return false;
    return 2 * a.intersection(b).length / (a.length + b.length) >= .88;
  }

  static bool _similar(String? a, String? b) {
    if (a == null || b == null) return false;
    final x = _tokens(a)..removeWhere((w) => w.length < 4);
    final y = _tokens(b)..removeWhere((w) => w.length < 4);
    return x.length >= 6 &&
        y.length >= 6 &&
        2 * x.intersection(y).length / (x.length + y.length) >= .52;
  }

  static List<RankedRelease> rank(
    Iterable<OfficialInstallment> candidates,
    ExtensionDetail detail, {
    int? artworkId,
    String? date,
    int? count,
    Set<int> detailCounts = const {},
    int? verifiedId,
  }) {
    final names = [detail.title, ...detail.altTitles.take(8)];
    date ??=
        detail.premiere ?? AnimeTitleEvidence.year(detail.title)?.toString();
    count ??= detail.episodeCount;
    final format =
        detail.format?.trim().toUpperCase() ??
        AnimeTitleEvidence.formatMarker(
          AnimeTitleEvidence.variant(detail.title),
        );
    final related = detail.related
        .map((r) => r.anilistId)
        .whereType<int>()
        .toSet();
    final matches = <RankedRelease>[];
    final rows = {for (final row in candidates) row.id: row}.values;
    final playlistReliable = rows
        .where((row) => names.any(row.exactTitle))
        .every((row) => row.finished && row.count != null);
    for (final row in rows) {
      if (!row.agreesWithDate(date) || !row.agreesWithCount(count)) continue;
      if (!AnimeTitleEvidence.compatibleAlias(detail.title, row.format, [
        row.title,
      ]))
        continue;
      if (const {
            'TV',
            'ONA',
            'TV_SHORT',
            'MOVIE',
            'OVA',
            'SPECIAL',
          }.contains(format) &&
          format != row.format &&
          !(row.regular && const {'TV', 'TV_SHORT', 'ONA'}.contains(format)))
        continue;
      final exact = names.any(row.exactTitle);
      if (!exact &&
          !names.any((name) => row.aliases.take(12).any((a) => _near(name, a))))
        continue;
      final direct = verifiedId == row.id || artworkId == row.id;
      final compatible =
          (verifiedId == null || verifiedId == row.id) &&
          (artworkId == null || artworkId == row.id) &&
          (detail.anilistId == null || row.id == detail.anilistId) &&
          (detail.malId == null ||
              row.malId == null ||
              row.malId == detail.malId);
      final total =
          count ??
          (playlistReliable && detailCounts.length == 1
              ? detailCounts.single
              : null);
      var score = exact ? 40 : 25;
      if (direct) score += 100;
      if (row.confirmsDate(date)) score += 30;
      if (total != null &&
          row.count != null &&
          (row.finished && total == row.count ||
              row.airing && total <= row.count!))
        score += 25;
      if (format == row.format) score += 20;
      if (related.intersection({
        ...row.related,
        ...row.prequels,
        ...row.sequels,
      }).isNotEmpty)
        score += 20;
      if (_similar(detail.desc, row.description)) score += 15;
      if (detail.status != null &&
          detail.status!.toUpperCase() ==
              (row.airing
                  ? 'RELEASING'
                  : row.finished
                  ? 'FINISHED'
                  : row.upcoming
                  ? 'NOT_YET_RELEASED'
                  : ''))
        score += 5;
      matches.add((
        release: row,
        score: score,
        eligible: compatible && (exact || score >= 75),
      ));
    }
    return matches..sort(
      (a, b) => b.score != a.score
          ? b.score.compareTo(a.score)
          : a.release.id.compareTo(b.release.id),
    );
  }

  static OfficialInstallment? decide(List<RankedRelease> ranked) {
    if (ranked.isEmpty || !ranked.first.eligible || ranked.first.score < 40)
      return null;
    if (ranked.length > 1 && ranked.first.score - ranked[1].score < 25)
      return null;
    return ranked.first.release;
  }
}
