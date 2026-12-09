import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

typedef CatalogDestination = ({String package, String url});
typedef CatalogMedia = Map<dynamic, dynamic>;

class CatalogEvidence {
  const CatalogEvidence({this.id, this.title, this.episodes,this.offlineId});
  final int? id;
  // Local dataset corroboration is not a user-linked tracking ID.
  final int? offlineId;
  final String? title;
  final int? episodes;
}

class CatalogIdentity {
  const CatalogIdentity({this.id, this.media, this.conflict = false});
  final int? id;
  final CatalogMedia? media;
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
      }
    }
  }
  final _byId = <int, CatalogMedia>{};
  final _aliases = <String, Set<int>>{};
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

  static String visualTitleKey(ExtensionListItem item) {
    final year = suffixYear(item.title);
    return titleKey(year != null && year == itemYear(item)
      ? item.title.replaceFirst(_yearSuffix, '') : item.title);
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
    bool compatible(CatalogMedia row) {
      final candidateYear = mediaYear(row);
      final episodes = ExtensionListItem.readPositiveInt(row['episodes']);
      return (year == null || candidateYear == null || year == candidateYear) &&
          (count == null || episodes == null || count == episodes) &&
          (artworkId == null || artworkId == row['id']);
    }

    final linked = local?.id;
    if (linked != null && linked > 0) {
      final row = _byId[linked];
      if ((row != null && !compatible(row)) || (artworkId != null && artworkId != linked)) {
        return const CatalogIdentity(conflict: true);
      }
      return CatalogIdentity(id: linked, media: row);
    }

    final candidates = <int>{};
    for (final title in [item.title, if (local?.title != null) local!.title!]) {
      for (final key in keys(title, year)) {
        candidates.addAll(_aliases[key] ?? const <int>{});
      }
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
      if((candidates.isNotEmpty&&(compatibleIds.length!=1||compatibleIds.single!=offline))||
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
    return CatalogIdentity(conflict: (candidates.isNotEmpty && compatibleIds.length != 1) ||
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
