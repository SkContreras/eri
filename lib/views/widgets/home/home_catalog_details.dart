import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'package:jiruhub/views/widgets/artwork_palette.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/home/announced_anime_dialog.dart';

/// Shows catalog information immediately. Announced titles have no resolver
/// and never initiate provider requests from their information card.
class HomeCatalogDetails extends StatefulWidget {
  const HomeCatalogDetails({
    super.key,
    required this.item,
    this.findSource,
    this.onSearch,
    this.addSource,
    this.announcement,
    this.dynamicLighting = true,
  });

  final bool dynamicLighting;
  final VoidCallback? onSearch;
  final Future<bool?> Function(BuildContext context)? addSource;

  final Featured item;
  final Map<dynamic, dynamic>? announcement;
  final Future<HomeAnimeSource?> Function(bool Function())? findSource;

  @override
  State<HomeCatalogDetails> createState() => _HomeCatalogDetailsState();
}

class _HomeCatalogDetailsState extends State<HomeCatalogDetails>
    with ArtworkPalette<HomeCatalogDetails> {
  Color get _accent => colors.accent;
  static const _foreground = Color(0xFFF8F8FA);
  static const _muted = Color(0xFFCDD0DA);

  DiscoverCancellation? _search;
  bool _linkFailed = false;
  bool _addedSource = false;
  bool get _needsSource => !_addedSource && widget.addSource != null;

  void _retry() {
    final search = DiscoverCancellation();
    setState(() => _search = search);
    unawaited(_resolve(search));
  }

  Future<void> _addSource() async {
    final saved = await widget.addSource!(context);
    if (!mounted || saved != true || ModalRoute.of(context)?.isCurrent == false)
      return;
    _addedSource = true;
    _retry();
  }

  bool _expandedSynopsis = false;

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
    if (!mounted || !current() || ModalRoute.of(context)?.isCurrent == false) return;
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
    if (widget.findSource == null) {
      return AnnouncedAnimeDialog(item: item, seed: widget.announcement);
    }
    useArtwork(
      widget.dynamicLighting
          ? DiscoverArtworkColors.key(item.cover, item.coverHeaders)
          : null,
      identity: item.identity,
      tintShell: false,
    );
    final format = switch (item.artworkFormat) {
      'MOVIE' => 'detail.movie'.i18n,
      'TV_SHORT' => 'home.format-short'.i18n,
      'SPECIAL' => 'home.format-special'.i18n,
      'TV' || 'OVA' || 'ONA' => item.artworkFormat,
      _ => null,
    };
    final meta = [if (format != null) format, ...item.meta];
    return Theme(
      data: colors.materialTheme(Theme.of(context)),
      child: _premiere(meta),
    );
  }

  Widget _premiere(List<String> meta) {
    final item = widget.item;
    final hasCover = item.cover?.trim().isNotEmpty == true;
    final poster = Cover(
      alt: item.title,
      url: item.cover,
      headers: item.coverHeaders,
      thumbnail: true,
      onThumbnailDecoded: sampleArtwork,
      paletteRequest: paletteRevision,
      noText: true,
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      backgroundColor: colors.background,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: _accent.withValues(alpha: .28)),
      ),
      child: SizedBox(
        width: hasCover ? 1040 : 700,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < 720 || constraints.maxHeight < 420;
            final sidePoster =
                hasCover && !compact && constraints.maxWidth >= 760;
            final panel = _premierePanel(
              meta,
              compact: compact,
              inlinePoster: hasCover && !sidePoster ? poster : null,
            );
            if (!sidePoster) return panel;
            return SizedBox(
              height: constraints.constrainHeight(526),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: constraints.maxWidth * 0.335, child: poster),
                  Expanded(child: panel),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _premierePanel(
    List<String> meta, {
    required bool compact,
    Widget? inlinePoster,
  }) {
    final item = widget.item;
    final theme = Theme.of(context);
    final heading = theme.textTheme.headlineMedium!.copyWith(
      color: _foreground,
      fontSize: compact ? 23 : 35,
      height: 1.18,
      fontWeight: FontWeight.w800,
    );
    final synopsisStyle = theme.textTheme.bodyLarge!.copyWith(
      color: _foreground,
      fontSize: compact ? 15 : 18,
      height: 1.5,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(colors.surface, _accent, .13)!,
            colors.surface,
            colors.background,
          ],
          stops: const [0, 0.46, 1],
        ),
      ),
      child: Stack(
        children: [
          SingleChildScrollView(
            padding: EdgeInsetsDirectional.fromSTEB(
              compact ? 18 : 42,
              compact ? 48 : 44,
              compact ? 18 : 32,
              compact ? 22 : 32,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (inlinePoster != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: SizedBox(
                          width: compact ? 76 : 100,
                          height: compact ? 109 : 144,
                          child: inlinePoster,
                        ),
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: Padding(
                        padding: EdgeInsetsDirectional.only(
                          end: compact ? 0 : 21,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              header: true,
                              namesRoute: true,
                              child: Text(item.title, style: heading),
                            ),
                            if (meta.isNotEmpty) ...[
                              SizedBox(height: compact ? 8 : 14),
                              Text(
                                meta.join(' · '),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: _muted,
                                  fontSize: compact ? 13 : 16,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (item.overview.trim().isNotEmpty) ...[
                  SizedBox(height: compact ? 16 : 20),
                  _synopsis(synopsisStyle),
                ],
                SizedBox(height: compact ? 20 : 28),
                _sourceStatus(),
                _sourceActions(),
              ],
            ),
          ),
          PositionedDirectional(
            top: compact ? 4 : 10,
            end: compact ? 5 : 11,
            child: IconButton(
              tooltip: 'common.close'.i18n,
              color: _muted,
              icon: const Icon(Icons.close_rounded),
              onPressed: () {
                _search?.cancel();
                Navigator.of(context).pop();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _synopsis(TextStyle style) => LayoutBuilder(
    builder: (context, constraints) {
      const collapsedLines = 4;
      final text = widget.item.overview;
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        maxLines: collapsedLines,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final canExpand = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: style,
            maxLines: _expandedSynopsis ? null : collapsedLines,
            overflow: _expandedSynopsis
                ? TextOverflow.clip
                : TextOverflow.ellipsis,
          ),
          if (canExpand)
            TextButton(
              onPressed: () =>
                  setState(() => _expandedSynopsis = !_expandedSynopsis),
              style: TextButton.styleFrom(foregroundColor: _accent),
              child: Text(
                (_expandedSynopsis
                        ? 'home.synopsis-less'
                        : 'home.synopsis-more')
                    .i18n,
              ),
            ),
        ],
      );
    },
  );

  Widget _sourceStatus() {
    final checking = _search != null;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.lerp(colors.surface, _accent, .055),
          border: Border.all(color: _accent.withValues(alpha: .20)),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              if (checking)
                SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(
                    color: _accent,
                    strokeWidth: 2.7,
                  ),
                )
              else
                Icon(Icons.info_outline_rounded, color: _accent, size: 24),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  (checking
                          ? 'home.checking-sources'
                          : _needsSource
                          ? 'home.no-source'
                          : 'home.release-unavailable')
                      .i18n,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: _foreground,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourceActions() {
    final links = widget.item.streamingLinks.entries.take(4);
    final checking = _search != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (links.isNotEmpty || !checking) ...[
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (final link in links)
                OutlinedButton.icon(
                  onPressed: () => unawaited(_openLink(link.value)),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _foreground,
                    side: BorderSide(color: _accent.withValues(alpha: .75)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 17,
                      vertical: 13,
                    ),
                  ),
                  label: Text(link.key),
                ),
              if (!checking && _needsSource)
                FilledButton.icon(
                  onPressed: _addSource,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text('extension.add-source.title'.i18n),
                ),
              if (!checking && !_needsSource && widget.onSearch != null)
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onSearch!();
                  },
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: Text('home.search-sources'.i18n),
                ),
              if (!checking && !_needsSource)
                TextButton.icon(
                  onPressed: _retry,
                  style: TextButton.styleFrom(foregroundColor: _accent),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text('search.retry'.i18n),
                ),
            ],
          ),
        ],
        if (_linkFailed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                'home.release-link-failed'.i18n,
                style: const TextStyle(color: _muted),
              ),
            ),
          ),
      ],
    );
  }
}
