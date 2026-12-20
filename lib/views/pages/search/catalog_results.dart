import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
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
  final _visualCandidates = <int?>{};
  final episodeCounts = <int>{};
  final tags = <String, String>{};
  final _nativeSelections = <DiscoverFilterSelection>{};
  final _popularityByProvider = <String, int>{};
  // Raw counts are diagnostic only. Never merge unrelated count scales.
  int? get popularity => _popularityByProvider['anilist'] ??
      (_popularityByProvider.length == 1 ? _popularityByProvider.values.single : null);
  double? relativePopularity;
  String? releaseDate;
  int? get year => releaseDate == null ? null : int.tryParse(releaseDate!.substring(0, 4));

  bool _matchesFilters(String? tag, int? selectedYear) {
    final knownYear = year;
    if (selectedYear != null && knownYear != null && knownYear != selectedYear) return false;
    // A list of tags may be partial. A known but different year vetoes a match.
    final missingTag = tag != null && !tags.containsKey(tag) ? tag : null;
    final missingYear = knownYear == null ? selectedYear : null;
    if (missingTag == null && missingYear == null) return true;
    return _nativeSelections.any((selection) =>
        (missingTag == null || selection.tag != null &&
          DiscoverFilters.tagKey(selection.tag!) == missingTag) &&
        (missingYear == null || selection.year == missingYear));
  }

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
    DiscoverIdentityIndex? identityIndex,
    Map<CatalogDestination, CatalogEvidence> localEvidence = const {},
    int? preferredAnimeId,
    int? preferredMangaId,
  }) {
    final index = identityIndex ?? DiscoverIdentityIndex(cachedMedia);
    final text = _titleKey(query);
    final titleRanks = <CatalogTitle, int>{};
    final buckets = <(ExtensionType, bool, String), List<({
      CatalogMatch match, int? year, int? count, CatalogIdentity identity
    })>>{};
    final entries = <({
      CatalogMatch match, int? year, int? count, CatalogIdentity identity, int rank,
      (ExtensionType, bool, String)? key, DiscoverFilterSelection nativeSelection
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
        entries.add((match: match, year: year, count: count, identity: identity,
          rank: name == text ? 1 : name.startsWith(text) ? 2 : 3,
          key: bucket, nativeSelection: source.nativeSelection));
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
      final artworkIds = <int>{
        ...rows.map((r) => r.identity.id).whereType<int>(),
        ...rows.map((r) => DiscoverIdentityIndex.artworkAniListId(r.match.item.cover)).whereType<int>(),
        ...rows.map((r) => r.match.item.anilistId).whereType<int>(),
      };
      final dates = rows.map((r) => ExtensionListItem.readReleaseDate(r.match.item.releaseDate))
          .whereType<String>().toSet().toList()..sort((a,b) => a.length.compareTo(b.length));
      final datesAgree = dates.isEmpty || dates.every((date) => dates.last.startsWith(date));
      final counts=rows.map((r)=>r.count).whereType<int>().toSet();
      // Different published counts are expected for ongoing anime with a
      // corroborated common identity, never for an unverified title bucket.
      final ongoing=rows.every((r)=>r.identity.id!=null&&r.identity.media?['status']=='RELEASING'&&
        (r.count==null||r.count!>0&&
          (r.identity.media!['episodes'] is! int||r.count!<=(r.identity.media!['episodes'] as int))));
      if (datesAgree && artworkIds.length <= 1 && rows.map((r) => r.match.source.package).toSet().length == rows.length &&
          rows.map((r) => r.year).whereType<int>().toSet().length <= 1 &&
          (counts.length<=1||ongoing)) {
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
      group._visualCandidates.add(identity.id ?? identity.visualCandidate);
      if (text.isNotEmpty && entry.rank < (titleRanks[group] ?? 4)) {
        titleRanks[group] = entry.rank;
      }
      if (DiscoverFilters.active(entry.nativeSelection)) {
        group._nativeSelections.add(entry.nativeSelection);
      }
      final count = entry.count;
      if (count != null && count > 0) group.episodeCounts.add(count);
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
    if (text.isNotEmpty || preferredAnimeId != null || preferredMangaId != null) {
      // Stable partition preserves the source rotation within each rank.
      final ranked = List.generate(4, (_) => <CatalogTitle>[]);
      for (final group in titles) {
        final preferred = preferredAnimeId != null &&
            group.anilistId == preferredAnimeId && !group.identityConflict ||
            preferredMangaId != null && group.matches.any((match) =>
              match.source.type == ExtensionType.manga &&
              match.item.anilistId == preferredMangaId);
        ranked[preferred ? 0 : (titleRanks[group] ?? 3)].add(group);
      }
      titles.clear();
      for (final bucket in ranked) {
        titles.addAll(bucket);
      }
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
    final rows = titles.where((item) => item._matchesFilters(key.$1, year)).toList();
    if (order == CatalogOrder.relevance) return _selected = List.unmodifiable(rows);
    final positions = {for (int i = 0; i < rows.length; i++) rows[i]: i};
    num? value(CatalogTitle item) => order == CatalogOrder.popular ? item.relativePopularity :
        item.releaseDate == null ? null : int.parse(item.releaseDate!.replaceAll('-', '').padRight(8, '0'));
    final values = {for(final row in rows) row:value(row)};
    rows.sort((a, b) {
      final left = values[a], right = values[b];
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
  List<({Extension source, List<ExtensionListItem>? rows, DiscoverFilterSelection nativeSelection})>? _sources;
  List<CatalogMedia>? _media;
  DiscoverIdentityIndex? _index;
  String? coverFor(int release) => _index?.coverFor(release);
  Map<CatalogDestination, CatalogEvidence>? _evidence;
  String? _query;
  int? _preferredAnimeId;
  int? _preferredMangaId;
  CatalogResults? _catalog;

  CatalogResults resolve(List<SearchResult> sources, String query, {
    Iterable<CatalogMedia> media = const [],
    Map<CatalogDestination, CatalogEvidence> evidence = const {},
    int? preferredAnimeId,
    int? preferredMangaId,
  }) {
    final snapshot = [
      for (final source in sources)
        (source: source.runitme.extension, rows: source.result,
          nativeSelection: source.nativeSelection),
    ];
    final rows = media.toList(growable: false);
    final sameMedia = listEquals(_media, rows);
    if (_catalog != null && _query == query && _preferredAnimeId==preferredAnimeId &&
        _preferredMangaId == preferredMangaId && listEquals(_sources, snapshot) &&
        sameMedia && mapEquals(_evidence, evidence)) return _catalog!;
    if (!sameMedia) _index = DiscoverIdentityIndex(rows);
    _sources = snapshot;
    _media = rows;
    _evidence = Map.of(evidence);
    _query = query;
    _preferredAnimeId=preferredAnimeId;
    _preferredMangaId = preferredMangaId;
    return _catalog = CatalogResults(sources, query, identityIndex: _index, localEvidence: evidence,
      preferredAnimeId:preferredAnimeId, preferredMangaId: preferredMangaId);
  }
}

/// A presentation-only association. CatalogTitle identities, metadata,
/// histories, favorites and destinations are never merged by this fallback.
class CatalogDisplayGroup {
  CatalogDisplayGroup(Iterable<CatalogMatch> rows, {
    this.possible = false, this.artwork = false,this.canonicalRoot,this.canonicalTitle,
    Map<CatalogDestination,int> verifiedReleases=const {},
  }) : matches = List.unmodifiable(rows),verifiedReleases=Map.unmodifiable(verifiedReleases);

  final List<CatalogMatch> matches;
  final bool possible, artwork;
  final int? canonicalRoot;
  final String? canonicalTitle;
  // A series root is never substituted for a sequel's release ID.
  final Map<CatalogDestination,int> verifiedReleases;
  int? releaseFor(CatalogMatch match)=>verifiedReleases[(package:match.source.package,url:match.item.url)];

  int? exactReleaseFor(String query) {
    final title = _titleKey(query);
    if (title.isEmpty) return null;
    final releases = <int>{
      for (final match in matches)
        if (_titleKey(match.item.title) == title)
          if (releaseFor(match) case final release?) release,
    };
    return releases.length == 1 ? releases.single : null;
  }

  bool get verified => !possible&&!artwork&&matches.isNotEmpty&&
    matches.every((m)=>releaseFor(m)!=null)&&
    (canonicalRoot!=null||matches.map(releaseFor).toSet().length==1);
  late final int sourceCount = matches.map((match) => match.source.package).toSet().length;
}

class _VisualAssociation {
  const _VisualAssociation({required this.artwork});
  final bool artwork;
}

/// Decide from ALL loaded titles before filtering. A filter cannot hide a
/// conflicting year, duplicate source destination, or ambiguous AniList ID.
/// We never use fuzzy title matching, image color similarity or unknown CDNs
/// as evidence of identity.
class CatalogProjection {
  CatalogProjection(List<CatalogTitle> rows, {List<CatalogTitle>? allTitles,
    Map<int,({int root,String title})> series=const {},
    Map<CatalogDestination,({int root,int release,String title})> bindings=const {},
    Map<CatalogDestination, CatalogEvidence> localEvidence = const {},
  }) : _rows = rows, _bindings=bindings, _localEvidence = localEvidence {
    final official=<CatalogTitle,({int root,String title})>{};
    for(final row in allTitles??rows){
      if(row.identityConflict||row.matches.any((m)=>m.source.type!=ExtensionType.bangumi||m.source.nsfw))continue;
      final verified=row.anilistId==null?null:series[row.anilistId];
      final candidates=<({int root,String title})>{if(verified!=null)verified};
      var valid=true;
      for(final match in row.matches){
        final binding=_binding((package:match.source.package,url:match.item.url));
        if(binding==null){if(verified==null)valid=false;continue;}
        if(row.anilistId!=null&&row.anilistId!=binding.release){valid=false;break;}
        candidates.add((root:binding.root,title:binding.title));
      }
      if(valid&&candidates.map((e)=>e.root).toSet().length==1)official[row]=candidates.first;
    }
    final buckets = <String, List<CatalogTitle>>{};
    final namesByTitle = <CatalogTitle, Set<String>>{};
    for (final title in allTitles ?? rows) {
      if(official.containsKey(title))continue;
      final first = title.matches.first;
      if (first.source.type != ExtensionType.bangumi || first.source.nsfw) continue;
      final candidate = title._visualCandidates.length == 1
          ? title._visualCandidates.single : null;
      final names = namesByTitle[title] = candidate != null && !title.identityConflict
          ? <String>{'alias:$candidate'}
          : title.matches.map((match) => DiscoverIdentityIndex.visualTitleKey(match.item))
              .where((name) => name.isNotEmpty).map((name) => 'name:$name').toSet();
      for (final name in names) { (buckets[name] ??= []).add(title); }
    }

    // A provider may publish a second page under a translated alias.
    // Only split a colliding alias into exact spellings for presentation.
    // Never choose between two same-named destinations from one provider.
    Iterable<List<CatalogTitle>> candidatesFor(String key, List<CatalogTitle> rows) sync* {
      final seen = <String>{};
      if (!key.startsWith('alias:') ||
          !rows.expand((r) => r.matches).any((m) => !seen.add(m.source.package))) {
        yield rows;
        return;
      }
      final spellings = <String, List<CatalogTitle>>{};
      for (final row in rows) {
        final labels = row.matches.map((m) => _titleKey(m.item.title)).toSet();
        if (labels.length != 1) return;
        (spellings[labels.single] ??= []).add(row);
      }
      yield* spellings.values;
    }

    final associations = <CatalogTitle, _VisualAssociation>{};
    for (final titles in buckets.entries.expand((e) => candidatesFor(e.key, e.value))) {
      if (titles.length < 2 || titles.any((title) =>
          title.identityConflict || namesByTitle[title]!.length != 1)) continue;
      final matches = titles.expand((title) => title.matches).toList();
      // Compare all results, including filtered-out rows. A bare spelling
      // must never bridge explicitly different installments (! vs !!).
      final markers = matches.map((m) => AnimeTitleEvidence.emphasis(m.item.title))
          .where((count) => count > 0).toSet();
      if (markers.length > 1) continue;
      if (matches.map((m) => m.source.package).toSet().length != matches.length) continue;
      final years = <int>{
        ...titles.map((t) => t.year).whereType<int>(),
        ...matches.map((m) => DiscoverIdentityIndex.itemYear(m.item)).whereType<int>(),
      };
      final counts = titles.expand((title) => title.episodeCounts).toSet();
      final ids = <int>{
        ...titles.map((title) => title.anilistId).whereType<int>(),
        ...matches.map((m) => m.item.anilistId).whereType<int>(),
        ...matches.map((m) => DiscoverIdentityIndex.artworkAniListId(m.item.cover)).whereType<int>(),
      };
      if (years.length > 1 || counts.length > 1 || ids.length > 1) continue;
      final dates = matches.map((m) => ExtensionListItem.readReleaseDate(m.item.releaseDate))
          .whereType<String>().toSet().toList()..sort((a,b) => a.length.compareTo(b.length));
      if (dates.isNotEmpty && dates.any((date) => !dates.last.startsWith(date))) continue;
      final artworkKeys = matches.map((m) => DiscoverIdentityIndex.artworkKey(m.item.cover)).toSet();
      final sharedArtwork = artworkKeys.length == 1 && artworkKeys.single != null;
      final association = _VisualAssociation(artwork: sharedArtwork);
      for (final title in titles) { associations[title] = association; }
    }

    // The selected rows retain their original order, metadata and filter
    // scope. Do not insert excluded rows into the result or source selector.
    final selected = <_VisualAssociation, List<CatalogTitle>>{};
    for (final row in rows) {
      final association = associations[row];
      if (association != null) (selected[association] ??= []).add(row);
    }
    final byRoot=<int,List<CatalogTitle>>{};
    for(final row in rows){
      final root=official[row]?.root;
      if(root!=null)(byRoot[root]??=[]).add(row);
    }
    final emittedRoots=<int>{};
    final emitted = <_VisualAssociation>{};
    final display = <CatalogDisplayGroup>[];
    for (final row in rows) {
      final verified=official[row];
      if(verified!=null){
        if(emittedRoots.add(verified.root)){
          final members=byRoot[verified.root]!;
          final matches=[for(final member in members.where((m)=>m.anilistId==verified.root))...member.matches,
            for(final member in members.where((m)=>m.anilistId!=verified.root))...member.matches];
          display.add(CatalogDisplayGroup(matches,canonicalRoot:verified.root,canonicalTitle:verified.title,
            verifiedReleases:{for(final member in members)..._verified(member)}));
        }
        continue;
      }
      final association = associations[row];
      if (association == null) {
        display.add(CatalogDisplayGroup(row.matches,verifiedReleases:_verified(row)));
      } else if (emitted.add(association)) {
        final candidates = selected[association]!;
        display.add(CatalogDisplayGroup(candidates.expand((t) => t.matches),
          possible: candidates.length > 1 && !association.artwork,
          artwork: candidates.length > 1 && association.artwork,
          verifiedReleases: {for (final member in candidates) ..._verified(member)}));
      }
    }
    groups = List.unmodifiable(display);
  }

  final List<CatalogTitle> _rows;
  final Map<CatalogDestination,({int root,int release,String title})> _bindings;
  final Map<CatalogDestination, CatalogEvidence> _localEvidence;

  // An explicit link supersedes the old catalog ID and its series root.
  // The normal title, artwork and source conflict checks still apply.
  ({int root, int release, String title})? _binding(CatalogDestination key) {
    final binding = _bindings[key];
    final local = _localEvidence[key];
    if (local != null && local.manual && local.id != binding?.release) return null;
    return binding;
  }

  Map<CatalogDestination,int> _verified(CatalogTitle row) {
    if(row.identityConflict)return const {};
    final result=<CatalogDestination,int>{};
    for(final m in row.matches){
      if(m.source.type!=ExtensionType.bangumi||m.source.nsfw)continue;
      final key=(package:m.source.package,url:m.item.url);
      final known=_binding(key)?.release;
      final id=row.anilistId??known;
      if(id==null||id<=0||known!=null&&known!=id||
          m.item.anilistId!=null&&m.item.anilistId!=id)continue;
      final art=DiscoverIdentityIndex.artworkAniListId(m.item.cover);
      if(art!=null&&art!=id)continue;
      result[key]=id;
    }
    return result;
  }
  late final List<CatalogDisplayGroup> groups;
  late final Map<String, List<CatalogDisplayGroup>> sections = _sections();

  Map<String, List<CatalogDisplayGroup>> _sections() {
    final result = <String, List<CatalogDisplayGroup>>{};
    for (final row in _rows) {
      final byPackage = <String, List<CatalogMatch>>{};
      for (final match in row.matches) {
        (byPackage[match.source.package] ??= []).add(match);
      }
      final verified = _verified(row);
      for (final entry in byPackage.entries) {
        (result[entry.key] ??= []).add(CatalogDisplayGroup(entry.value,verifiedReleases:verified));
      }
    }
    return result;
  }
}
