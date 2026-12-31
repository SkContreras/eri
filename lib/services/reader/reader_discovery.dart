import 'package:jiruhub/data/providers/anilist_catalog.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/models/extension.dart';

/// Prefer an explicit AniList link. A title alone cannot disambiguate editions.
List<ExtensionListItem> readerMatches(
  AniListWork work,
  Iterable<ExtensionListItem> items,
) {
  String key(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final titles = work['title'];
  final names = titles is Map
      ? titles.values
            .whereType<String>()
            .map(key)
            .where((t) => t.isNotEmpty)
            .toSet()
      : <String>{};
  final date = work['startDate'];
  final year = date is Map ? date['year'] : null;
  final ids = <String, ExtensionListItem>{},
      exact = <String, ExtensionListItem>{};
  for (final item in items) {
    if (!DiscoverNavigation.valid(item.url)) continue;
    if (item.anilistId != null) {
      if (item.anilistId == work['id']) ids[item.url] = item;
      continue;
    }
    if (year is int &&
        item.releaseDate != null &&
        !item.releaseDate!.startsWith('$year')) {
      continue;
    }
    if (names.contains(key(item.title))) exact[item.url] = item;
  }
  return (ids.isEmpty ? exact : ids).values.toList();
}
