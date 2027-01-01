import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/anilist_catalog.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'catalog_results.dart';

/// Start only on explicit selection. The verified origin gets the same lookup
/// hint as Home. Detail then unifies the other sources for that release.
Future<void> openDiscoveredAnime(
  BuildContext context,
  AniListWork item, {
  required bool Function() current,
  required VoidCallback manualSearch,
  required DiscoverCancellation lookup,
  required VoidCallback onResolved,
  Future<void> Function(CatalogMatch, SearchCatalogHint)? onOpen,
}) async {
  final id = item['id'] as int;
  final title = AniListCatalog.title(item);
  final sources =
      HomeRecommendationSources.enabledAnimeSources(adultAllowed: false)
        ..removeWhere(
          (key, _) => !SearchSourceAccess.canOpen(key, requireAvailable: true),
        );
  if (sources.isEmpty) {
    await chooseFirstSource(
      context,
      type: ExtensionType.bangumi,
      query: title,
      forTitle: true,
    );
    return;
  }

  final route = ModalRoute.of(context);
  bool active() => current() && (route?.isCurrent ?? true) && !lookup.cancelled;
  HomeAnimeSource? selected;
  try {
    selected = await lookup.run(
      () => HomeRecommendationSources.verify(
        item,
        sources: sources,
        budget: HomeRecommendationSources.titleVerificationBudget,
        current: active,
      ),
    );
  } catch (_) {
    // Unavailable sources still allow manual search.
  } finally {
    onResolved();
  }
  if (!context.mounted || !active()) return;
  if (selected == null) {
    final manual =
        UnifiedCatalogStore.preferenceForRelease(id).mode == SourceMode.manual;
    final search = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: Text(
          (manual
                  ? 'search.manual-source-unavailable'
                  : 'search.no-confirmed-source')
              .i18n,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text('common.close'.i18n),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text('search.by-source'.i18n),
          ),
        ],
      ),
    );
    if (search == true && active()) manualSearch();
    return;
  }
  final runtime = HomeRecommendationSources.selectableSource(
    selected.package,
    HomeRecommendationSources.enabledAnimeSources(adultAllowed: false),
    releaseId: id,
  );
  if (runtime == null ||
      !identical(runtime, sources[selected.package]) ||
      !SearchSourceAccess.canOpen(selected.package, requireAvailable: true)) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text('search.source-blocked'.i18n)));
    return;
  }
  final hint =
      HomeRecommendationSources.navigationHint(
        runtime,
        selected.url,
        releaseId: id,
      ) ??
      SearchCatalogHint.lookup(
        source: runtime.extension,
        url: selected.url,
        title: title,
        releaseId: id,
      );
  if (onOpen != null) {
    await onOpen((source: runtime.extension, item: hint.item), hint);
    return;
  }
  await DetailPage.open(
    context,
    package: selected.package,
    url: selected.url,
    hint: hint,
  );
}
