import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/cover.dart';

/// Shows catalog information immediately. Announced titles have no resolver
/// and never initiate provider requests from their information card.
class HomeCatalogDetails extends StatefulWidget {
  const HomeCatalogDetails({super.key, required this.item, this.findSource});

  final Featured item;
  final Future<HomeAnimeSource?> Function(bool Function())? findSource;

  @override
  State<HomeCatalogDetails> createState() => _HomeCatalogDetailsState();
}

class _HomeCatalogDetailsState extends State<HomeCatalogDetails> {
  DiscoverCancellation? _search;
  bool _linkFailed = false;

  @override
  void initState() {
    super.initState();
    if (widget.findSource != null) {
      _search = DiscoverCancellation();
      unawaited(_resolve(_search!));
    }
  }

  Future<void> _resolve(DiscoverCancellation search) async {
    bool current() =>
        mounted && identical(_search, search) && !search.cancelled;
    HomeAnimeSource? source;
    try {
      source = await search.run(() => widget.findSource!(current));
    } catch (_) {
      // The selected work remains visible when a provider fails to respond.
    }
    if (!current() || ModalRoute.of(context)?.isCurrent == false) return;
    if (source != null) {
      Navigator.of(context).pop(source);
    } else {
      setState(() => _search = null);
    }
  }

  Future<void> _openLink(Uri link) async {
    _search?.cancel();
    setState(() {
      _search = null;
      _linkFailed = false;
    });
    final opened = await ExternalBrowserService.open(link);
    if (mounted && !opened) setState(() => _linkFailed = true);
  }

  @override
  void dispose() {
    _search?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final published = widget.findSource != null;
    final checking = _search != null;
    final theme = Theme.of(context);
    final format = switch (item.artworkFormat) {
      'MOVIE' => 'detail.movie'.i18n,
      'TV_SHORT' => 'home.format-short'.i18n,
      'SPECIAL' => 'home.format-special'.i18n,
      'TV' || 'OVA' || 'ONA' => item.artworkFormat,
      _ => null,
    };
    final meta = [
      if (format != null) format,
      if (!published && item.artworkYear == null) 'home.date-pending'.i18n,
      ...item.meta,
    ];
    return AlertDialog(
      title: Text(item.title),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (item.cover != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 88,
                        height: 126,
                        child: Cover(
                          alt: item.title,
                          url: item.cover,
                          headers: null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (meta.isNotEmpty)
                          Text(
                            meta.join(' · '),
                            style: theme.textTheme.labelLarge,
                          ),
                        if (item.overview.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(item.overview),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (published) ...[
                const SizedBox(height: 16),
                if (checking) const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    (checking
                            ? 'home.checking-sources'
                            : 'home.release-unavailable')
                        .i18n,
                  ),
                ),
                if (item.streamingLinks.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final link in item.streamingLinks.entries.take(4))
                        TextButton.icon(
                          onPressed: () => unawaited(_openLink(link.value)),
                          icon: const Icon(Icons.open_in_new, size: 16),
                          label: Text(link.key),
                        ),
                    ],
                  ),
                if (_linkFailed) Text('home.release-link-failed'.i18n),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (published && !checking)
          TextButton(
            onPressed: () {
              final search = DiscoverCancellation();
              setState(() => _search = search);
              unawaited(_resolve(search));
            },
            child: Text('search.retry'.i18n),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).closeButtonLabel),
        ),
      ],
    );
  }
}
