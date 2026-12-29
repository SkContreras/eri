import 'dart:convert';

import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/discovery_identity_key.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/catalog_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

typedef AnimeDestination = ({String package, String url});
typedef KnownAnimeInput = ({String title, bool watched, Set<int> counts});

/// A local destination is not an AniList identity until it has corroboration.
class HomeAnimeIdentity {
  static final _yearSuffix = RegExp(r'\s*[\(\[](19\d{2}|20\d{2})[\)\]]\s*$');

  static int? positiveId(Object? value) {
    final id = value is int ? value : int.tryParse(value?.toString() ?? '');
    return id != null && id > 0 ? id : null;
  }

  static int? titleYear(String title) =>
      int.tryParse(_yearSuffix.firstMatch(title)?.group(1) ?? '');

  static int? mediaYear(CatalogMedia media) {
    final start = media['startDate'];
    return positiveId(media['seasonYear']) ??
        (start is Map ? positiveId(start['year']) : null);
  }

  static Set<int> episodeCounts(ExtensionDetail? detail) => {
    for (final group in detail?.episodes ?? <ExtensionEpisodeGroup>[])
      if (group.urls.any((episode) => episode.url.trim().isNotEmpty))
        group.urls.map((episode) => episode.url.trim())
            .where((url) => url.isNotEmpty).toSet().length,
  };

  static bool matchesTitle(String title, Iterable<String> aliases, {int? year}) {
    final explicit = titleYear(title);
    if (explicit != null && year != null && explicit != year) return false;
    final normalized = AnimeDiscovery.normalize(title);
    final stripped = explicit != null && explicit == year
        ? AnimeDiscovery.normalize(title.replaceFirst(_yearSuffix, '')) : null;
    if (normalized.isEmpty) return false;
    return aliases.any((alias) {
      final key = AnimeDiscovery.normalize(alias);
      return key == normalized || stripped != null && key == stripped;
    });
  }

  /// A source with a conflicting explicit year must not be selected.
  /// Exact title alone may be opened for inspection, but must not be bound.
  static bool corroborates(CatalogMedia media, Iterable<String> titles, Set<int> counts) {
    final aliases = AnimeDiscovery.titles(media);
    final year = mediaYear(media);
    final matching = titles.where((title) => matchesTitle(title, aliases, year: year)).toList();
    if (matching.isEmpty) return false;
    final years = titles.map(titleYear).whereType<int>().toSet();
    if (year != null && years.isNotEmpty && !years.contains(year)) return false;
    final expected = positiveId(media['episodes']);
    return year != null && matching.any((title) => titleYear(title) == year) ||
        expected != null && counts.contains(expected);
  }

  /// Do not bind when the same title/evidence fits different AniList IDs.
  static CatalogMedia? uniqueMatch(Iterable<CatalogMedia> candidates, Iterable<String> titles, Set<int> counts) {
    final matches = <int, CatalogMedia>{};
    for (final candidate in candidates) {
      final id = positiveId(candidate['id']);
      if (id != null && corroborates(candidate, titles, counts)) {
        matches[id] = candidate;
      }
    }
    return matches.length == 1 ? matches.values.single : null;
  }
}

class KnownAnimeDestination {
  const KnownAnimeDestination({
    required this.source, required this.watched, required this.titles,
    required this.counts, required this.id,
  });
  final AnimeDestination source;
  final bool watched;
  final List<String> titles;
  final Set<int> counts;
  final int? id;
}

/// Associations learned by recommendations. Details may reuse one as lookup
/// evidence, subject to metadata permission and fresh release validation.
/// Never silently change the manually linked AniList tracking ID. The existing
/// discovery permission purge removes these keys; reading them requires no I/O.
class HomeAnimeIdentityStore {
  static String key(AnimeDestination source) =>
      discoveryIdentityKey(source.package, source.url);

  static CatalogMedia? cached(AnimeDestination source) {
    if (!AnimeDiscovery.enabled) return null;
    final raw = JiruHubStorage.settings.get(key(source));
    return raw is Map && HomeAnimeIdentity.positiveId(raw['id']) != null ? raw : null;
  }

  static int? idFor(AnimeDestination source, Object? manualId) =>
      HomeAnimeIdentity.positiveId(manualId) ?? HomeAnimeIdentity.positiveId(cached(source)?['id']);

  static Future<List<KnownAnimeDestination>> load(
      Map<AnimeDestination, KnownAnimeInput> inputs, {required bool Function() current,
      Map<AnimeDestination, List<String>> aliasesByDestination = const {}}) async {
    final result = <KnownAnimeDestination>[];
    final entries = inputs.entries.toList();
    for (var i = 0; i < entries.length && current(); i += 16) {
      final batch = await Future.wait(entries.skip(i).take(16).map((entry) async {
        final source = entry.key;
        final input = entry.value;
        final saved = cached(source);
        final aliases = <String>{input.title, ...?aliasesByDestination[source]};
        int? manualId;
        ExtensionDetail? detail;
        try {
          final row = await DatabaseService.getJiruHubDetail(source.package, source.url);
          manualId = HomeAnimeIdentity.positiveId(row?.aniListID);
          if (row != null) {
            final raw = jsonDecode(row.data);
            if (raw is Map<String, dynamic>) detail = ExtensionDetail.fromJson(raw);
          }
        } catch (_) {
          // History still supplies its title if old cached details are malformed.
        }
        final cachedId = HomeAnimeIdentity.positiveId(saved?['id']);
        if (detail != null) aliases.add(detail.title);
        if ((manualId == null || manualId == cachedId) && saved?['aliases'] is List) {
          aliases.addAll((saved!['aliases'] as List).whereType<String>());
        }
        final counts={...input.counts,...HomeAnimeIdentity.episodeCounts(detail)};
        int? offline;
        if(manualId==null&&cachedId==null&&current()){
          final known=UnifiedCatalogStore.releaseFor(source.package,source.url);
          if(known!=null)offline=known;
          else{
            final match=await OfflineAnimeDatabase.resolve(detail?.title??input.title,
              year:HomeAnimeIdentity.titleYear(input.title),count:counts.length==1?counts.single:null);
            if(match?.strong==true&&current()){
              offline=match!.identity.anilist;
              aliases.addAll(match.identity.aliases);
            }
          }
        }
        return KnownAnimeDestination(source: source, watched: input.watched,
          titles: aliases.where((title) => title.trim().isNotEmpty).toList(),
          counts: counts, id: manualId ?? cachedId ?? offline);
      }));
      if (!current()) break;
      result.addAll(batch);
    }
    return result;
  }

  /// Reject contradictory existing identities rather than overwriting them.
  static Future<bool> compatible(AnimeDestination source, int id) async {
    final row = await DatabaseService.getJiruHubDetail(source.package, source.url);
    final known = idFor(source, row?.aniListID);
    return known == null || known == id;
  }

  static Future<void> remember(AnimeDestination source, CatalogMedia media, {
    required bool Function() current,
  }) async {
    final id = HomeAnimeIdentity.positiveId(media['id']);
    if (id == null || !current() || !AnimeDiscovery.enabled) return;
    try {
      if (!await compatible(source, id) || !current() || !AnimeDiscovery.enabled) return;
      await JiruHubStorage.settings.put(key(source), {
        'id': id, 'aliases': AnimeDiscovery.titles(media),
      });
    } catch (_) {
      // A local persistence error must not prevent browsing or playback.
    }
  }
}
