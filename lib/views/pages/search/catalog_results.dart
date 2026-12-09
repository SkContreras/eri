import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/models/extension.dart';

typedef CatalogMatch = ({Extension source, ExtensionListItem item});
enum CatalogOrder { relevance, popular, newest, oldest }

String _titleKey(String text) => DiscoverIdentityIndex.titleKey(text);

class CatalogTitle {
  CatalogTitle({this.anilistId, this.identityConflict = false});
  final int? anilistId;
  final bool identityConflict;
  final matches = <CatalogMatch>[];
  final tags = <String, String>{};
  final _popularityByProvider = <String, int>{};
  // Raw counts are diagnostic only. Never merge unrelated count scales.
  int? get popularity => _popularityByProvider['anilist'] ??
      (_popularityByProvider.length == 1 ? _popularityByProvider.values.single : null);
  double? relativePopularity;
  String? releaseDate;
  int? get year => releaseDate == null ? null : int.tryParse(releaseDate!.substring(0, 4));

  void _addMetadata(Iterable<String> names, int? followers, String? date, String provider) {
    for (final label in names) {
      final trimmed = label.trim();
      if (trimmed.isNotEmpty) tags.putIfAbsent(DiscoverFilters.tagKey(trimmed), () => trimmed);
    }
    if (followers != null && followers >= 0) {
      _popularityByProvider[provider] = followers;
    }
    if (date != null && (releaseDate == null || date.length > releaseDate!.length)) releaseDate = date;
  }
}

class CatalogResults {
  CatalogResults(List<SearchResult> sources, String query, {
    Iterable<CatalogMedia> cachedMedia = const [],
    Map<CatalogDestination, CatalogEvidence> localEvidence = const {},
  }) {
    final index = DiscoverIdentityIndex(cachedMedia);
    final buckets = <(ExtensionType, bool, String), List<({
      CatalogMatch match, int? year, int? count, CatalogIdentity identity
    })>>{};
    final entries = <({
      CatalogMatch match, int? year, int? count, CatalogIdentity identity,
      (ExtensionType, bool, String)? key
    })>[];
    final seen = <CatalogDestination>{};
    // Round-robin in O(total items + sources), including uneven catalogs.
    final active = Queue<({SearchResult source, Iterator<ExtensionListItem> iterator})>.of([
      for (final source in sources)
        if (source.result?.isNotEmpty == true) (source: source, iterator: source.result!.iterator),
    ]);
    while (active.isNotEmpty) {
        final next = active.removeFirst();
        if (!next.iterator.moveNext()) continue;
        active.addLast(next);
        final source = next.source;
        final item = next.iterator.current;
        final ext = source.runitme.extension;
        final name = _titleKey(item.title);
        final destination = (package: ext.package, url: item.url);
        if (name.isEmpty || item.url.trim().isEmpty || !seen.add(destination)) continue;
        final match = (source: ext, item: item);
        final evidence = localEvidence[destination];
        final identity = index.resolve(ext, item, evidence);
        final year = DiscoverIdentityIndex.itemYear(item) ??
            (identity.media == null ? null : DiscoverIdentityIndex.mediaYear(identity.media!));
        final count = item.episodeCount ?? evidence?.episodes;
        // A verified AniList identity enables cross-language grouping. A
        // title-only fallback requires a corroborating year, and never mixes
        // media types, content policies, or contradictory episode counts.
        final key = identity.id != null ? 'id:${identity.id}' :
            !identity.conflict && year != null ? 'title:$name:$year' : null;
        final bucket = key == null ? null : (ext.type, ext.nsfw, key);
        entries.add((match: match, year: year, count: count, identity: identity, key: bucket));
        if (bucket != null) {
          (buckets[bucket] ??= []).add((match: match, year: year, count: count, identity: identity));
        }
    }

    // Decide using the entire bucket, not the arrival order. If a source
    // returns multiple destinations or any evidence conflicts, do not pick
    // an arbitrary cross-source association.
    final mergeable = <(ExtensionType, bool, String)>{};
    for (final entry in buckets.entries) {
      final rows = entry.value;
      if (rows.map((r) => r.match.source.package).toSet().length == rows.length &&
          rows.map((r) => r.year).whereType<int>().toSet().length <= 1 &&
          rows.map((r) => r.count).whereType<int>().toSet().length <= 1) {
        mergeable.add(entry.key);
      }
    }
    final groups = <(ExtensionType, bool, String), CatalogTitle>{};
    for (final entry in entries) {
      final identity = entry.identity;
      final key = entry.key;
      CatalogTitle create() {
        final group = CatalogTitle(anilistId: identity.id, identityConflict: identity.conflict ||
          (key != null && !mergeable.contains(key)));
        titles.add(group);
        return group;
      }
      final group = key != null && mergeable.contains(key)
          ? groups.putIfAbsent(key, create) : create();
      final item = entry.match.item;
      group.matches.add(entry.match);
      group._addMetadata(item.tags, item.popularity,
        ExtensionListItem.readReleaseDate(item.releaseDate) ?? entry.year?.toString(),
        'source:${entry.match.source.package}');
      final media = identity.media;
      if (media != null) {
        group._addMetadata(DiscoverIdentityIndex.safeTags(media),
          ExtensionListItem.readPopularity(media['popularity']), DiscoverIdentityIndex.release(media), 'anilist');
      }
    }

    _normalizePopularity();
    final text = _titleKey(query);
    if (text.isNotEmpty) {
      int rank(CatalogTitle group) {
        final keys = group.matches.map((m) => _titleKey(m.item.title));
        if (keys.contains(text)) return 0;
        if (keys.any((key) => key.startsWith(text))) return 1;
        return 2;
      }
      final positions = {for (var i = 0; i < titles.length; i++) titles[i]: i};
      titles.sort((a, b) {
        final order = rank(a).compareTo(rank(b));
        return order == 0 ? positions[a]!.compareTo(positions[b]!) : order;
      });
    }
  }

  final titles = <CatalogTitle>[];

  // Relative position among loaded, comparable observations. Midranks avoid
  // breaking ties artificially. A single sample cannot support a ranking.
  void _normalizePopularity() {
    final providers = <(ExtensionType, String), List<({CatalogTitle title, int count})>>{};
    for (final title in titles) {
      final type = title.matches.first.source.type;
      for (final entry in title._popularityByProvider.entries) {
        (providers[(type, entry.key)] ??= []).add((title: title, count: entry.value));
      }
    }
    final ranks = <CatalogTitle, Map<String, double>>{};
    for (final entry in providers.entries) {
      final rows = entry.value;
      if (rows.length < 2) continue;
      rows.sort((a,b) => a.count.compareTo(b.count));
      for (var i = 0; i < rows.length;) {
        var end = i + 1;
        while (end < rows.length && rows[end].count == rows[i].count) { end++; }
        final percentile = (i + (end - i) / 2) / rows.length;
        for (var j = i; j < end; j++) {
          (ranks[rows[j].title] ??= {})[entry.key.$2] = percentile;
        }
        i = end;
      }
    }
    for (final title in titles) {
      final values = ranks[title];
      if (values == null || values.isEmpty) continue;
      title.relativePopularity = values['anilist'] ??
          values.values.fold<double>(0, (sum, value) => sum + value) / values.length;
    }
  }
  late final Map<String, String> tags = Map.unmodifiable({for (final item in titles) ...item.tags});
  late final List<int> years = List.unmodifiable(titles.map((t) => t.year).whereType<int>().toSet().toList()
    ..sort((a, b) => b.compareTo(a)));
  (String?, int?, CatalogOrder)? _selection;
  List<CatalogTitle>? _selected;

  List<CatalogTitle> select({String? tag, int? year, CatalogOrder order = CatalogOrder.relevance}) {
    final key = (tag == null ? null : DiscoverFilters.tagKey(tag), year, order);
    if (_selection == key && _selected != null) return _selected!;
    _selection = key;
    final rows = titles.where((item) =>
        (key.$1 == null || item.tags.containsKey(key.$1)) && (year == null || item.year == year)).toList();
    if (order == CatalogOrder.relevance) return _selected = List.unmodifiable(rows);
    final positions = {for (int i = 0; i < rows.length; i++) rows[i]: i};
    num? value(CatalogTitle item) => order == CatalogOrder.popular ? item.relativePopularity :
        item.releaseDate == null ? null : int.parse(item.releaseDate!.replaceAll('-', '').padRight(8, '0'));
    rows.sort((a, b) {
      final left = value(a), right = value(b);
      if (left == null && right != null) return 1;
      if (right == null && left != null) return -1;
      final cmp = (left ?? 0).compareTo(right ?? 0);
      return cmp == 0 ? positions[a]!.compareTo(positions[b]!) : order == CatalogOrder.oldest ? cmp : -cmp;
    });
    return _selected = List.unmodifiable(rows);
  }
}

/// A single-entry cache for the current screen. The controller replaces result
/// lists on successful page changes. Busy/error notifications preserve their
/// identity, so they do not rerun matching, grouping, and ranking.
class CatalogResultsCache {
  List<({Extension source, List<ExtensionListItem>? rows})>? _sources;
  List<CatalogMedia>? _media;
  Map<CatalogDestination, CatalogEvidence>? _evidence;
  String? _query;
  CatalogResults? _catalog;

  CatalogResults resolve(List<SearchResult> sources, String query, {
    Iterable<CatalogMedia> media = const [],
    Map<CatalogDestination, CatalogEvidence> evidence = const {},
  }) {
    final snapshot = [
      for (final source in sources)
        (source: source.runitme.extension, rows: source.result),
    ];
    final rows = media.toList(growable: false);
    if (_catalog != null && _query == query && listEquals(_sources, snapshot) &&
        listEquals(_media, rows) && mapEquals(_evidence, evidence)) return _catalog!;
    _sources = snapshot;
    _media = rows;
    _evidence = Map.of(evidence);
    _query = query;
    return _catalog = CatalogResults(sources, query, cachedMedia: rows, localEvidence: evidence);
  }
}

/// Keep just the current selection's group projection for lazy SliverGrid.
class CatalogProjection {
  CatalogProjection(List<CatalogTitle> rows) : groups = [
    for (final row in rows) row.matches,
  ];
  final List<List<CatalogMatch>> groups;
  late final Map<String, List<List<CatalogMatch>>> sections = _sections();

  Map<String, List<List<CatalogMatch>>> _sections() {
    final result = <String, List<List<CatalogMatch>>>{};
    for (final group in groups) {
      final byPackage = <String, List<CatalogMatch>>{};
      for (final match in group) {
        (byPackage[match.source.package] ??= []).add(match);
      }
      for (final entry in byPackage.entries) {
        (result[entry.key] ??= []).add(entry.value);
      }
    }
    return result;
  }
}
