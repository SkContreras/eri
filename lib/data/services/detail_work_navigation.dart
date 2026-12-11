import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';

Future<void> openDetailWork(BuildContext context, DetailWork work) async {
  final route = ModalRoute.of(context);
  bool current() => context.mounted && (route?.isCurrent ?? true);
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
  if (!current()) return;
  final location = match != null && SearchSourceAccess.canOpen(match.package)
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
  if (Platform.isAndroid) {
    await Get.to<void>(
      () => DetailPage(
        package: match.package,
        url: match.url,
        tag: DiscoverNavigation.detailTag(match.package, match.url),
      ),
    );
    return;
  }
  await router.push<void>(location);
}
