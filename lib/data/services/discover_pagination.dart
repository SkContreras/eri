import 'package:jiruhub/models/extension.dart';

enum DiscoverPageEnd { emptyPage, repeatedPages }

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

  static DiscoverPageAdvance advance(List<ExtensionListItem> previous,
      List<ExtensionListItem> batch, {required int page, required int noProgress}) {
    final seen = previous.map((item) => item.url.trim()).toSet();
    final added = batch.where((item) =>
        item.url.trim().isNotEmpty && item.title.trim().isNotEmpty &&
        seen.add(item.url.trim())).toList();
    final streak = added.isEmpty ? noProgress + 1 : 0;
    return DiscoverPageAdvance(
      items: [...previous, ...added], added: added.length,
      page: page, noProgress: streak,
      end: batch.isEmpty ? DiscoverPageEnd.emptyPage :
          streak >= maxNoProgressPages ? DiscoverPageEnd.repeatedPages : null,
    );
  }
}
