import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/extension.dart';

typedef CatalogMatch = ({Extension source, ExtensionListItem item});
enum CatalogOrder { relevance, popular, newest, oldest }

String _titleKey(String text) => text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

class CatalogTitle {
  final matches = <CatalogMatch>[];
  final tags = <String, String>{};
  int? popularity;
  String? releaseDate;
  int? get year => releaseDate == null ? null : int.parse(releaseDate!.substring(0, 4));

  void _addMetadata(Iterable<String> names, int? followers, String? date) {
    for (final label in names) {
      final trimmed = label.trim();
      if (trimmed.isNotEmpty) tags.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
    }
    if (followers != null && followers >= 0 && (popularity == null || followers > popularity!)) {
      popularity = followers;
    }
    if (date != null && (releaseDate == null || date.length > releaseDate!.length)) releaseDate = date;
  }
}

class CatalogResults {
  CatalogResults(List<SearchResult> sources, String query, {Iterable<Map<dynamic, dynamic>> cachedMedia = const []}) {
    final groups = <(ExtensionType, String, bool), CatalogTitle>{};
    final longest = sources.fold<int>(0, (n, s) => (s.result?.length ?? 0) > n ? s.result!.length : n);
    for (var i = 0; i < longest; i++) {
      for (final source in sources) {
        final items = source.result;
        if (items == null || i >= items.length) continue;
        final item = items[i];
        final ext = source.runitme.extension;
        final name = _titleKey(item.title);
        if (name.isEmpty || item.url.trim().isEmpty) continue;
        final group = groups.putIfAbsent((ext.type, name, ext.nsfw), CatalogTitle.new);
        if (group.matches.any((m) => m.source.package == ext.package && m.item.url == item.url)) continue;
        group.matches.add((source: ext, item: item));
        group._addMetadata(item.tags, item.popularity, item.releaseDate);
      }
    }

    final aliases = <String, Map<dynamic, dynamic>?>{};
    for (final media in cachedMedia) {
      if (media['isAdult'] != false || media['id'] is! int) continue;
      for (final title in AnimeDiscovery.titles(media)) {
        final key = _titleKey(title);
        if (!aliases.containsKey(key)) {
          aliases[key] = media;
        } else if (aliases[key]?['id'] != media['id']) {
          aliases[key] = null; // Remakes can share a title.
        }
      }
    }
    for (final entry in groups.entries) {
      if (entry.key.$1 != ExtensionType.bangumi || entry.key.$3) continue;
      final media = aliases[entry.key.$2];
      if (media == null) continue;
      final rawTags = media['tags'];
      final date = media['startDate'];
      String? release = ExtensionListItem.readReleaseDate(media['seasonYear']);
      if (date is Map && date['year'] is int) {
        final parts = [date['year'], if (date['month'] is int) date['month'],
          if (date['month'] is int && date['day'] is int) date['day']];
        release = ExtensionListItem.readReleaseDate(parts.map((n) => n.toString().padLeft(2, '0')).join('-')) ?? release;
      }
      entry.value._addMetadata([
        ...AnimeDiscovery.genres(media),
        if (rawTags is List)
          for (final tag in rawTags.whereType<Map<dynamic, dynamic>>())
            if (tag['name'] is String && tag['isMediaSpoiler'] != true &&
                tag['isGeneralSpoiler'] != true && tag['isAdult'] != true) tag['name'] as String,
      ], ExtensionListItem.readPopularity(media['popularity']), release);
    }
    titles.addAll(groups.values);
    final text = _titleKey(query);
    if (text.isNotEmpty) {
      int rank(String title) => title == text ? 0 : title.startsWith(text) ? 1 : 2;
      titles.sort((a, b) {
        final left = _titleKey(a.matches.first.item.title), right = _titleKey(b.matches.first.item.title);
        final order = rank(left).compareTo(rank(right));
        return order == 0 ? left.compareTo(right) : order;
      });
    }
  }

  final titles = <CatalogTitle>[];
  Map<String, String> get tags => {for (final item in titles) ...item.tags};
  List<int> get years => (titles.map((t) => t.year).whereType<int>().toSet().toList()..sort((a, b) => b.compareTo(a)));

  List<CatalogTitle> select({String? tag, int? year, CatalogOrder order = CatalogOrder.relevance}) {
    final rows = titles.where((item) =>
        (tag == null || item.tags.containsKey(tag)) && (year == null || item.year == year)).toList();
    if (order == CatalogOrder.relevance) return rows;
    final positions = {for (int i = 0; i < rows.length; i++) rows[i]: i};
    int? value(CatalogTitle item) => order == CatalogOrder.popular ? item.popularity :
        item.releaseDate == null ? null : int.parse(item.releaseDate!.replaceAll('-', '').padRight(8, '0'));
    rows.sort((a, b) {
      final left = value(a), right = value(b);
      if (left == null && right != null) return 1;
      if (right == null && left != null) return -1;
      final cmp = (left ?? 0).compareTo(right ?? 0);
      return cmp == 0 ? positions[a]!.compareTo(positions[b]!) : order == CatalogOrder.oldest ? cmp : -cmp;
    });
    return rows;
  }
}
