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

  final result = await showDialog<_Resolution>(
    context: context,
    builder: (dialog) => _SourceLookup(
      title: title,
      manual:
          UnifiedCatalogStore.preferenceForRelease(id).mode ==
          SourceMode.manual,
      resolve: (active) => HomeRecommendationSources.verify(
        item,
        sources: sources,
        budget: HomeRecommendationSources.titleVerificationBudget,
        current: () => active() && current(),
      ),
    ),
  );
  if (result == null ||
      !context.mounted ||
      !current() ||
      !(ModalRoute.isCurrentOf(context) ?? true)) {
    return;
  }
  final selected = result.source;
  if (selected == null) {
    manualSearch();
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

typedef _Resolution = ({HomeAnimeSource? source});

class _SourceLookup extends StatefulWidget {
  const _SourceLookup({
    required this.title,
    required this.manual,
    required this.resolve,
  });
  final String title;
  final bool manual;
  final Future<HomeAnimeSource?> Function(bool Function()) resolve;
  @override
  State<_SourceLookup> createState() => _SourceLookupState();
}

class _SourceLookupState extends State<_SourceLookup> {
  final _token = DiscoverCancellation();
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
  }

  @override
  void dispose() {
    _token.cancel();
    super.dispose();
  }

  Future<void> _resolve() async {
    bool current() =>
        mounted &&
        !_token.cancelled &&
        ModalRoute.of(context)?.isCurrent == true;
    if (!current()) return;
    HomeAnimeSource? source;
    try {
      source = await _token.run(() => widget.resolve(current));
    } catch (_) {
      // A timed-out or unavailable runtime also offers manual search.
    }
    if (!mounted || _token.cancelled) return;
    if (source != null && current()) {
      Navigator.of(context).pop<_Resolution>((source: source));
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          (_busy
                  ? 'search.verifying'
                  : widget.manual
                  ? 'search.manual-source-unavailable'
                  : 'search.no-confirmed-source')
              .i18n,
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 18),
            child: LinearProgressIndicator(),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () {
          _token.cancel();
          Navigator.of(context).pop();
        },
        child: Text('common.close'.i18n),
      ),
      if (!_busy)
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop<_Resolution>((source: null)),
          child: Text('search.by-source'.i18n),
        ),
    ],
  );
}
