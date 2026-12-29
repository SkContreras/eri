import 'package:jiruhub/edition.dart';
import 'dart:async';

import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/server_choices.dart';
import 'package:jiruhub/utils/extension.dart';

typedef ExtensionChoice = ({String package, String name, bool confirmed});
typedef SourcePlayback = ({
  EpisodeDestination target,
  ExtensionBangumiWatch watch,
  ExtensionService runtime,
});

/// State transferred only between players on this route. A browser fallback
/// stays attached to its own extension, never to another provider's cookies.
class EpisodeHandoff {
  const EpisodeHandoff({
    required this.playback,
    required this.released,
    required this.tried,
    this.web,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.manual = false,
    this.skipTarget,
  });

  final SourcePlayback playback;
  final Future<void> released;
  final Set<String> tried;
  final SourcePlayback? web;
  final Duration position, duration;
  final bool manual;
  final ({int malId, int number})? skipTarget;
}

class EpisodeSources {
  EpisodeSources({
    required this.source,
    required this.group,
    required this.preference,
    required this.keyAt,
    required this.catalog,
    required this.online,
    required this.replace,
    this.previous,
  });

  final CatalogSourceDetail source;
  final int group;
  final SourcePreference preference;
  final CanonicalEpisodeKey? Function(int) keyAt;
  final UnifiedEpisodeCatalog? Function() catalog;
  final bool Function() online;
  final bool Function(EpisodeHandoff) replace;
  EpisodeHandoff? previous;

  static bool _enabled(String package, ExtensionService runtime) =>
      identical(ExtensionUtils.runtimes[package], runtime) &&
      runtime.isAvailable &&
      !runtime.extension.nsfw &&
      runtime.extension.type == ExtensionType.bangumi &&
      SearchSourceAccess.canOpen(package, requireAvailable: true);

  static bool valid(SourcePlayback choice) =>
      _enabled(choice.target.source.package, choice.runtime) &&
      choice.runtime.extension.version == choice.target.source.version;

  EpisodeDestination? at(int index) {
    final groups = source.detail.episodes;
    if (groups == null ||
        group < 0 ||
        group >= groups.length ||
        index < 0 ||
        index >= groups[group].urls.length) {
      return null;
    }
    return EpisodeDestination(source, group, index);
  }

  CanonicalEpisode? _episode(int index) {
    final key = keyAt(index);
    return key == null ? null : catalog()?.episodeFor(key);
  }

  List<ExtensionChoice> choices(int index) {
    final episode = _episode(index);
    final confirmed = <String>{
      source.package,
      if (episode != null)
        for (final d in episode.destinations)
          if (d.timeline == null &&
              d.source.version ==
                  ExtensionUtils.runtimes[d.source.package]?.extension.version)
            d.source.package,
    };
    final available = [
      for (final e in ExtensionUtils.runtimes.entries)
        if (_enabled(e.key, e.value))
          (
            package: e.key,
            name: e.value.extension.name,
            confirmed: confirmed.contains(e.key),
          ),
    ];
    return [
      ...available.where((e) => e.confirmed),
      ...available.where((e) => !e.confirmed),
    ];
  }

  static String _language(EpisodeDestination destination, String server) {
    final explicit = ServerChoices.group(server);
    if (explicit.isNotEmpty) return explicit;
    return switch (destination.audio) {
      CatalogAudio.unknown => '',
      CatalogAudio.latino => 'Latino',
      CatalogAudio.castellano => 'Castellano',
      CatalogAudio.other => destination.audioLabel.toLowerCase().trim(),
      _ => destination.audio.name.toUpperCase(),
    };
  }

  static bool _compatible(
    EpisodeDestination from,
    EpisodeDestination to,
    String currentServer,
    String nextServer,
  ) {
    if (from.edition != to.edition) return false;
    final a = _language(from, currentServer), b = _language(to, nextServer);
    return a == b || a.isEmpty && b == 'SUB';
  }

  // A raw extension can be opened before the official catalog is ready.
  // In that case only a unique, ordinary episode in an exact matching title
  // is usable. Never use a position in the list, or a fuzzy first result.
  Future<List<EpisodeDestination>> _find(
    ExtensionService runtime,
    DiscoverCancellation token,
    bool Function() current,
    EpisodeDestination original,
    CanonicalEpisode? episode,
    int? number,
    bool manual,
  ) async {
    final ext = runtime.extension;
    final known = episode?.destinations
        .where(
          (d) =>
              d.source.package == ext.package &&
              d.source.version == ext.version,
        )
        .toList();
    if (known != null && known.isNotEmpty) {
      return known.where((d) => d.timeline == null).toList();
    }
    if (episode?.irregular == true || number == null || number < 1) {
      return const [];
    }
    final detail = source.detail;
    final release = episode?.release;
    final title = release?.title ?? detail.title;
    if (title.trim().isEmpty || title.length > 280) return const [];
    final date = release?.date ?? detail.premiere;
    final mal = release?.malId ?? detail.malId;
    final id = release?.id ?? detail.anilistId;
    final expected = release?.count ?? detail.episodeCount;
    bool same(String value) =>
        release?.exactTitle(value) ??
        (AnimeTitleEvidence.variant(value).isNotEmpty &&
            AnimeTitleEvidence.variant(value) ==
                AnimeTitleEvidence.variant(title));
    bool fits(int? candidateId, String? premiere, int? count) =>
        (id == null || candidateId == null || id == candidateId) &&
        (date == null ||
            premiere == null ||
            AnimeTitleEvidence.datesAgree(date, premiere) ||
            AnimeTitleEvidence.samePremiere(date, premiere)) &&
        (expected == null ||
            count == null ||
            count == expected ||
            release?.airing == true && count <= expected);
    Future<T> run<T>(Future<T> Function() block) =>
        DiscoverRequestScheduler.shared.schedule(runtime, token, () {
          if (!current()) throw const DiscoverCancelled();
          return block();
        });
    final list = await run(() => runtime.search(title, 1));
    if (!current()) return const [];
    final matches = {
      for (final item in list.take(50))
        if (item.url.trim().isNotEmpty &&
            same(item.title) &&
            fits(item.anilistId, item.releaseDate, item.episodeCount))
          item.url: item,
    };
    if (matches.length != 1) return const [];
    final item = matches.values.single;
    final result = await run(() => runtime.detail(item.url));
    if (!current() ||
        !same(result.title) ||
        !fits(result.anilistId, result.premiere, result.episodeCount) ||
        (mal != null && result.malId != null && result.malId != mal)) {
      return const [];
    }
    final corroborated =
        mal != null && result.malId == mal ||
        id != null && (result.anilistId == id || item.anilistId == id) ||
        date != null && (result.premiere != null || item.releaseDate != null) ||
        expected != null &&
            OfficialInstallment.detailCounts(result).contains(expected);
    if (!manual && !corroborated) return const [];
    final candidate = CatalogSourceDetail(
      package: ext.package,
      version: ext.version,
      name: ext.name,
      url: item.url,
      detail: result,
    );
    final rows = <EpisodeDestination>[];
    final groups = result.episodes ?? const <ExtensionEpisodeGroup>[];
    final season = SeasonTitle.parse(title, allowRoman: true);
    bool normal(ExtensionEpisodeGroup value) {
      final info = SeasonTitle.parse(value.title, allowRoman: true);
      final n = value.seasonNumber ?? info.season;
      return !info.special &&
          (n == null || n == (season.season ?? 1)) &&
          (info.part == null || info.part == (season.part ?? 1)) &&
          !RegExp(
            r'\b(?:specials?|especial(?:es)?|ova|oad|extras?|recap)\b',
            caseSensitive: false,
          ).hasMatch(value.title);
    }

    if (episode == null && !normal(original.episodeGroup)) return const [];
    for (final (g, group) in groups.indexed) {
      if (!normal(group)) continue;
      final indexes = group.urls.indexed
          .where((e) => EpisodeOrdinal.read(e.$2)?.regularNumber == number)
          .toList();
      if (indexes.length == 1 && indexes.single.$2.url.trim().isNotEmpty) {
        rows.add(EpisodeDestination(candidate, g, indexes.single.$1));
      }
    }
    return rows;
  }

  /// Retry only a bounded set of providers. Never auto-open a torrent or a
  /// different audio/edition. Explicit choices don't fall back immediately.
  Future<EpisodeHandoff?> resolve({
    required int index,
    required int? number,
    required String currentServer,
    required DiscoverCancellation cancellation,
    required bool Function() active,
    required Future<void> released,
    required Duration position,
    required Duration duration,
    required void Function(String) onTrying,
    String? package,
    String? page,
    ({int malId, int number})? skipTarget,
  }) async {
    final origin = at(index);
    final manual = package != null;
    final prior = previous?.playback.target.index == index ? previous : null;
    bool current() =>
        !cancellation.cancelled &&
        active() &&
        (manual || preference.canRecover && online() && prior?.manual != true);
    if (origin == null || !current()) return null;
    final tried = <String>{
      source.package,
      if (!manual && prior != null) ...prior.tried,
    };
    final available = choices(index)
        .where(
          (e) =>
              !tried.contains(e.package) && (!manual || e.package == package),
        )
        .take(manual ? 1 : (4 - tried.length).clamp(0, 3));
    SourcePlayback? web = isTvEdition || manual ? null : prior?.web;
    if (web != null && !valid(web)) web = null;
    final currentRuntime = ExtensionUtils.runtimes[source.package];
    if (!isTvEdition && !manual &&
        web == null &&
        currentRuntime != null &&
        episodePage(page) != null) {
      web = (
        target: origin,
        runtime: currentRuntime,
        watch: ExtensionBangumiWatch(
          type: ExtensionWatchBangumiType.browser,
          url: page!,
        ),
      );
    }
    EpisodeHandoff handoff(SourcePlayback selected, {bool fallback = false}) =>
        EpisodeHandoff(
          playback: selected,
          released: released,
          tried: Set.unmodifiable(tried),
          position: position,
          duration: duration,
          manual: manual || fallback,
          web: fallback ? null : web,
          skipTarget: skipTarget,
        );
    final budget = Stopwatch()..start();
    for (final choice in available.toList()) {
      if (!current()) return null;
      final runtime = ExtensionUtils.runtimes[choice.package];
      if (runtime == null || !_enabled(choice.package, runtime)) continue;
      final remaining = const Duration(seconds: 20) - budget.elapsed;
      if (remaining <= Duration.zero) break;
      final token = DiscoverCancellation();
      final detach = cancellation.onCancel(token.cancel);
      final limit = Duration(seconds: manual ? 18 : 10);
      final timer = Timer(
        limit < remaining ? limit : remaining,
        () => token.cancel('Episode source timeout'),
      );
      bool allowed() =>
          current() && !token.cancelled && _enabled(choice.package, runtime);
      tried.add(choice.package);
      onTrying(choice.name);
      try {
        final episode = _episode(index);
        final matches = await _find(
          runtime,
          token,
          allowed,
          origin,
          episode,
          episode?.number ?? number,
          manual,
        );
        if (!allowed()) continue;
        final eligible = matches
            .where(
              (d) =>
                  manual ||
                  SourceSelection.matches(d, preference) &&
                      d.edition == origin.edition &&
                      (d.audio == CatalogAudio.unknown ||
                          _compatible(origin, d, currentServer, '')),
            )
            .toList();
        final same = eligible
            .where((d) => _compatible(origin, d, currentServer, ''))
            .toList();
        final options = same.isEmpty ? eligible : same;
        if (options.length != 1) continue;
        final target = options.single;
        final watch = await DiscoverRequestScheduler.shared.schedule(
          runtime,
          token,
          () async {
            if (!allowed()) throw const DiscoverCancelled();
            return runtime.watch(target.episode.url);
          },
        );
        if (!allowed() || watch is! ExtensionBangumiWatch) continue;
        final delivery = EpisodePlaybackOptions.delivery(watch);
        if (delivery == EpisodeDelivery.unavailable ||
            delivery == EpisodeDelivery.torrent) {
          continue;
        }
        final nextServer =
            watch.headers?['X-Primary-Server'] ??
            EpisodePlaybackOptions.serverMap(
              watch.headers?['X-Servers'],
            ).keys.firstOrNull ??
            '';
        if (!manual &&
            !_compatible(origin, target, currentServer, nextServer)) {
          continue;
        }
        final result = (target: target, watch: watch, runtime: runtime);
        if (delivery != EpisodeDelivery.browser ||
            manual ||
            EpisodePlaybackOptions.serverMap(
              watch.headers?['X-Servers'],
            ).isNotEmpty ||
            watch.serverChoices.isNotEmpty) {
          return handoff(result);
        }
        if (episodePage(watch.url) != null) web ??= result;
      } catch (_) {
        // Query failures should leave the original player and selection intact.
      } finally {
        timer.cancel();
        detach();
      }
    }
    if (!current() ||
        web == null ||
        web.target.source.package == source.package ||
        !valid(web)) {
      return null;
    }
    return handoff(web, fallback: true);
  }
}
