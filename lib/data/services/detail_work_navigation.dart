import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/utils/extension.dart';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';

Future<void> openDetailWork(BuildContext context, DetailWork work,
    {({String package, String url})? origin}) async {
  final route = ModalRoute.of(context);
  bool current() => context.mounted && (route?.isCurrent ?? true);
  if (!current() || work.title.trim().isEmpty) return;
  final sources = HomeRecommendationSources.enabledAnimeSources(
    adultAllowed: SearchSourceAccess.adultAllowed(),
  );
  final match = await HomeRecommendationSources.verify(
    {
      'id': work.anilistId,
      'title': {'userPreferred': work.title},
      'synonyms': work.aliases,
      'seasonYear': work.year,
    },
    sources: sources,
    current: current,
    budget: HomeRecommendationSources.titleVerificationBudget,
  );
  if (!context.mounted || route?.isCurrent == false ||
      !TickerMode.valuesOf(context).enabled) {
    return;
  }
  final location = match != null && match != origin &&
          identical(HomeRecommendationSources.selectableSource(
            match.package, sources, releaseId: work.anilistId,
          ), ExtensionUtils.runtimes[match.package]) &&
          SearchSourceAccess.canOpen(match.package, requireAvailable: true)
      ? DiscoverNavigation.detailLocation(match.package, match.url)
      : null;
  if (location == null || match == null) {
    await SearchPage.openWork(
      work.title,
      type: ExtensionType.bangumi,
      mediaId: work.anilistId,
    );
    return;
  }
  final runtime = sources[match.package]!;
  final id = work.anilistId;
  final hint = runtime.extension.nsfw ? null :
      HomeRecommendationSources.navigationHint(runtime, match.url, releaseId: id) ??
      (id != null && id > 0 ? SearchCatalogHint.lookup(
        source: runtime.extension, url: match.url, title: work.title, releaseId: id,
      ) : null);
  await DetailPage.open(context, package: match.package, url: match.url, hint: hint);
}
