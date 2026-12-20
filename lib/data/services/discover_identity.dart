import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

typedef CatalogDestination = ({String package, String url});
typedef CatalogMedia = Map<dynamic, dynamic>;

class CatalogEvidence {
  const CatalogEvidence({
    this.id, this.title, this.episodes, this.offlineId, this.manual = false,
  });
  final int? id;
  final bool manual;
  // Local dataset corroboration is not a user-linked tracking ID.
  final int? offlineId;
  final String? title;
  final int? episodes;
}

class CatalogIdentity {
  const CatalogIdentity({this.id, this.media, this.visualCandidate, this.conflict = false});
  final int? id;
  final CatalogMedia? media;
  // A unique alias without corroboration can suggest a card, never a link.
  final int? visualCandidate;
  final bool conflict;
}

class DiscoverIdentityIndex {
  DiscoverIdentityIndex(Iterable<CatalogMedia> media) {
    for (final row in media) {
      final id = ExtensionListItem.readPositiveInt(row['id']);
      if (id == null || row['isAdult'] != false) continue;
      // Merge data for the same ID without erasing known fields or aliases.
      final previous = _byId[id];
      _byId[id] = <dynamic, dynamic>{
        ...?previous,
        for (final entry in row.entries)
          if (entry.value != null) entry.key: entry.value,
        'synonyms': <String>{
          if (previous != null) ...AnimeDiscovery.titles(previous),
          ...AnimeDiscovery.titles(row),
        }.toList(),
      };
    }
    for (final entry in _byId.entries) {
      for (final title in AnimeDiscovery.titles(entry.value)) {
        final key = titleKey(title);
        if (key.isNotEmpty) (_aliases[key] ??= <int>{}).add(entry.key);
        final variant=AnimeTitleEvidence.variant(title);
        if(variant.isNotEmpty)(_variants[variant]??=<int>{}).add(entry.key);
        final suffix=AnimeTitleEvidence.year(title);
        if(suffix!=null&&suffix==mediaYear(entry.value)){
          final base=AnimeTitleEvidence.variant(AnimeTitleEvidence.withoutYear(title));
          if(base.isNotEmpty)(_variants[base]??=<int>{}).add(entry.key);
        }
      }
    }
  }
  final _byId = <int, CatalogMedia>{};
  final _aliases = <String, Set<int>>{};
  final _variants = <String, Set<int>>{};
  static final _yearSuffix = RegExp(r'\s*[\[(](19\d{2}|20\d{2})[\])]\s*$');

  // Keep punctuation and season/part numbers significant. No fuzzy matching.
  static String titleKey(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp('[‘’＇]'), "'")
      .replaceAll(RegExp('[‐‑‒–—−]'), '-').replaceAll('：', ':');
  /// CDN artwork is corroboration, not an authoritative identity.
  static String? artworkKey(String? value) {
    final address = PublicCoverRequest.url(value);
    if (address == null) return null;
    final uri = Uri.parse(address);
    if (uri.scheme != 'https' || (uri.hasPort && uri.port != 443) ||
        uri.hasQuery || uri.hasFragment) return null;
    if (const {'s4.anilist.co', 's.anilist.co'}.contains(uri.host)) {
      final match = RegExp(r'^/file/anilistcdn/media/anime/cover/(?:small|medium|large|extraLarge)/(?:bx|nx|b|n)([1-9][0-9]{0,8})(?:-[A-Za-z0-9_-]{6,80})?\.(?:jpg|jpeg|png|webp)$')
          .firstMatch(uri.path);
      if (match != null) return 'anilist:${match.group(1)}';
    }
    if (uri.host == 'cdn.myanimelist.net' &&
        RegExp(r'^/images/anime/[0-9]+/[0-9]+\.(?:jpg|jpeg|png|webp)$').hasMatch(uri.path)) {
      return 'mal:${uri.path}';
    }
    return null;
  }

  static int? artworkAniListId(String? value) {
    final key = artworkKey(value);
    return key != null && key.startsWith('anilist:') ? int.tryParse(key.substring(8)) : null;
  }

  /// The URL must corroborate the selected release, not just its series.
  String? coverFor(int release) {
    final artwork = _byId[release]?['coverImage'];
    if (artwork is! Map) return null;
    for (final size in const ['extraLarge', 'large', 'medium']) {
      final url = artwork[size];
      if (url is String && artworkAniListId(url) == release) return url.trim();
    }
    return null;
  }

  static String visualTitleKey(ExtensionListItem item) {
    final year = suffixYear(item.title);
    final title = titleKey(year != null && year == itemYear(item)
      ? item.title.replaceFirst(_yearSuffix, '') : item.title);
    return AnimeTitleEvidence.displayKey(title);
  }

  static bool _artworkMatches(ExtensionListItem item, CatalogMedia row) {
    final key = artworkKey(item.cover);
    final covers = row['coverImage'];
    if (key == null || covers is! Map) return false;
    final id = artworkAniListId(item.cover);
    if (id != null && id != ExtensionListItem.readPositiveInt(row['id'])) return false;
    return covers.values.whereType<String>().any((cover) => artworkKey(cover) == key);
  }

  static int? suffixYear(String title) => int.tryParse(_yearSuffix.firstMatch(title)?.group(1) ?? '');
  static int? itemYear(ExtensionListItem item) =>
      int.tryParse(ExtensionListItem.readReleaseDate(item.releaseDate)?.substring(0, 4) ?? '') ??
      suffixYear(item.title);
  static int? mediaYear(CatalogMedia row) {
    final start = row['startDate'];
    final value = ExtensionListItem.readPositiveInt(row['seasonYear']) ??
        (start is Map ? ExtensionListItem.readPositiveInt(start['year']) : null);
    return value != null && value >= 1900 && value <= 2100 ? value : null;
  }

  static String? release(CatalogMedia row) {
    final start = row['startDate'];
    if (start is Map && start['year'] is int) {
      final parts = [start['year'], if (start['month'] is int && start['month'] != 0) start['month'],
        if (start['month'] is int && start['month'] != 0 &&
          start['day'] is int && start['day'] != 0) start['day']];
      final value = ExtensionListItem.readReleaseDate(parts.map((n) =>
        n.toString().padLeft(2, '0')).join('-'));
      if (value != null) return value;
    }
    return ExtensionListItem.readReleaseDate(mediaYear(row));
  }

  static Iterable<String> keys(String title, int? year) sync* {
    yield titleKey(title);
    final suffix = suffixYear(title);
    if (suffix != null && suffix == year) yield titleKey(title.replaceFirst(_yearSuffix, ''));
  }

  CatalogIdentity resolve(Extension source, ExtensionListItem item, CatalogEvidence? local) {
    if (source.type != ExtensionType.bangumi || source.nsfw) return const CatalogIdentity();
    final year = itemYear(item);
    final suffix = suffixYear(item.title);
    if (suffix != null && year != null && suffix != year) {
      return const CatalogIdentity(conflict: true);
    }
    final count = ExtensionListItem.readPositiveInt(item.episodeCount ?? local?.episodes);
    final artworkId = artworkAniListId(item.cover);
    final date=ExtensionListItem.readReleaseDate(item.releaseDate)??year?.toString();
    if(item.anilistId!=null&&artworkId!=null&&item.anilistId!=artworkId){
      return const CatalogIdentity(conflict:true);
    }
    bool countCompatible(CatalogMedia row,int? episodes){
      if(count==null||episodes==null||count==episodes)return true;
      // Ongoing sources can list fewer episodes than the announced total.
      return row['status']=='RELEASING'&&count<episodes;
    }
    bool compatible(CatalogMedia row) {
      final format = row['format'];
      final names = row['title'];
      if (!AnimeTitleEvidence.compatibleAlias(item.title, format is String ? format : null,
          names is Map ? names.values.whereType<String>() : const <String>[])) return false;
      final candidateYear = mediaYear(row);
      final episodes = ExtensionListItem.readPositiveInt(row['episodes']);
      final candidateDate=release(row);
      return (year == null || candidateYear == null || year == candidateYear) &&
          (date==null||candidateDate==null||AnimeTitleEvidence.datesAgree(date,candidateDate))&&
          countCompatible(row,episodes) &&
          (artworkId == null || artworkId == row['id']);
    }

    Set<int> candidatesFor(String title){
      final result=<int>{};
      for(final key in keys(title,year)){
        result.addAll(_aliases[key]??const <int>{});
        result.addAll(_variants[AnimeTitleEvidence.variant(key)]??const <int>{});
      }
      return result;
    }
    final listed = candidatesFor(item.title);
    final cachedTitle = local?.title;
    final cached = <int>{};
    if (cachedTitle != null) {
      cached.addAll(candidatesFor(cachedTitle));
    }
    final candidates = <int>{...listed, ...cached};
    if (listed.isNotEmpty && cached.isNotEmpty) {
      candidates.retainAll(listed.intersection(cached));
      if (candidates.isEmpty) {
        return const CatalogIdentity(conflict: true);
      }
    }
    final linked = local?.id;
    if (linked != null && linked > 0) {
      final row = _byId[linked];
      if ((row != null && !compatible(row)) || (artworkId != null && artworkId != linked) ||
          (item.anilistId!=null&&item.anilistId!=linked)||
          (row!=null&&candidates.isNotEmpty&&!candidates.contains(linked))) {
        return const CatalogIdentity(conflict: true);
      }
      return CatalogIdentity(id: linked, media: row);
    }

     final compatibleIds = candidates.where((id) => compatible(_byId[id]!)).toList();
    final confirmed = compatibleIds.where((id) {
      final row = _byId[id]!;
      final episodes = ExtensionListItem.readPositiveInt(row['episodes']);
      // An ID reported by an extension alone is not proof. Require a
      // corroborating date, completed episode count or matching CDN artwork,
      // plus an exact alias.
      return (item.anilistId == null || item.anilistId == id) &&
          ((year != null && year == mediaYear(row)) ||
           (count != null && count == episodes) || _artworkMatches(item, row));
    }).toList();
    final offline=local?.offlineId;
    if(offline!=null&&offline>0){
      if((candidates.isNotEmpty&&!compatibleIds.contains(offline))||
        (item.anilistId!=null&&item.anilistId!=offline)||(artworkId!=null&&artworkId!=offline)||
        (_byId[offline]!=null&&!compatible(_byId[offline]!)))return const CatalogIdentity(conflict:true);
      return CatalogIdentity(id:offline,media:_byId[offline]);
    }
    if (confirmed.length == 1 && compatibleIds.length == 1) {
      final id = confirmed.single;
      return CatalogIdentity(id: id, media: _byId[id]);
    }
    // Multiple compatible IDs, contradictory hints or years cannot be
    // converted into a weak title-only match.
    // A unique compatible alias without corroboration is still unlinked,
    // but is not itself contradictory evidence.
    return CatalogIdentity(visualCandidate: compatibleIds.length == 1 ? compatibleIds.single : null,
        conflict: (candidates.isNotEmpty && compatibleIds.length != 1) ||
        (item.anilistId != null && (compatibleIds.length != 1 || compatibleIds.single != item.anilistId)));
  }

  static Iterable<String> safeTags(CatalogMedia row) sync* {
    yield* AnimeDiscovery.genres(row);
    final tags = row['tags'];
    if (tags is List) {
      for (final tag in tags.whereType<Map<dynamic, dynamic>>()) {
        if (tag['name'] is String && tag['isAdult'] == false &&
            tag['isMediaSpoiler'] == false && tag['isGeneralSpoiler'] == false) {
          yield tag['name'] as String;
        }
      }
    }
  }
}
