import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';

/// Short-lived public rows only. No search terms, source URLs, or user history.
class DiscoverMediaMemory {
  DiscoverMediaMemory({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  static final shared = DiscoverMediaMemory();
  final DateTime Function() _clock;
  final _entries = <int, ({DateTime until, CatalogMedia row})>{};
  static const limit = 128;

  void clear() => _entries.clear();

  void remember(CatalogMedia row) {
    final id = row['id'];
    if (id is! int || id <= 0 || row['isAdult'] != false || row['title'] is! Map) return;
    _entries.remove(id);
    _entries[id] = (until: _clock().add(const Duration(minutes: 20)), row: row);
    if (_entries.length > limit) _entries.remove(_entries.keys.first);
  }

  List<CatalogMedia> get rows {
    final now = _clock();
    _entries.removeWhere((_, entry) => !now.isBefore(entry.until));
    return [for (final entry in _entries.values) entry.row];
  }

  /// Use only for a failed lookup. The caller must still validate the detail,
  /// cover, episode counts and destination before publishing a structure.
  CatalogMedia? recover(String title, {int? id, int? artworkId,
      Set<int> counts = const {}, String? date, int? count}) {
    final candidates = <int, OfficialInstallment>{};
    final data = <int, CatalogMedia>{};
    for (final row in rows) {
      final release = OfficialInstallment.decode(row);
      if (release == null || !release.exactTitle(title)) continue;
      if (id != null && release.id != id) continue;
      candidates[release.id] = release;
      data[release.id] = row;
    }
    final match = OfficialInstallment.resolveTitle(candidates.values, title,
        detailCounts: counts, hint: artworkId, date: date, count: count);
    return match != null && match.regular ? data[match.id] : null;
  }
}
