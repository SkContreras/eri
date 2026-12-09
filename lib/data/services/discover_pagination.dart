import 'package:jiruhub/models/extension.dart';

enum DiscoverPageEnd { emptyPage, repeatedPages, memoryLimit }

/// A successful empty page is terminal. Duplicate-only or malformed nonempty
/// pages may be intermediate; stop only after a bounded consecutive streak.
/// Failures never advance the cursor, since callers commit only on success.
class DiscoverPageAdvance {
  const DiscoverPageAdvance({required this.items, required this.added,
    required this.page, required this.noProgress, this.end});
  final List<ExtensionListItem> items;
  final int added, page, noProgress;
  final DiscoverPageEnd? end;
  bool get hasMore => end == null;
}

class DiscoverPagination {
  static const maxNoProgressPages = 3;
  static const maxCatalogItems = 1200;
  static const maxSourceItems = 240;
  static const maxIndividualItems = 360;

  /// Assign quotas before starting parallel requests. No race can exceed
  /// the global retained-result budget; do not evict earlier pages.
  static int quota(int index, int sourceCount) {
    if (sourceCount <= 0 || index < 0 || index >= sourceCount) return 0;
    final share = maxCatalogItems ~/ sourceCount + (index < maxCatalogItems % sourceCount ? 1 : 0);
    return share.clamp(0, maxSourceItems).toInt();
  }

  static DiscoverPageAdvance advance(List<ExtensionListItem> previous,
      List<ExtensionListItem> batch, {required int page, required int noProgress,
        int limit = maxIndividualItems}) {
    assert(limit >= 0 && previous.length <= limit);
    final remaining = (limit - previous.length).clamp(0, limit).toInt();
    final seen = previous.map((item) => item.url.trim()).toSet();
    final added = batch.where((item) =>
        item.url.trim().isNotEmpty && item.title.trim().isNotEmpty &&
        seen.add(item.url.trim())).take(remaining).toList();
    final streak = added.isEmpty ? noProgress + 1 : 0;
    return DiscoverPageAdvance(
      items: added.isEmpty ? previous : List.unmodifiable([...previous, ...added]), added: added.length,
      page: page, noProgress: streak,
      end: batch.isEmpty ? DiscoverPageEnd.emptyPage :
          previous.length + added.length >= limit ? DiscoverPageEnd.memoryLimit :
          streak >= maxNoProgressPages ? DiscoverPageEnd.repeatedPages : null,
    );
  }
}
