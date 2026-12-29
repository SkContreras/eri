import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/anilist_catalog.dart';
import 'package:jiruhub/data/services/discover_pagination.dart';
import 'package:jiruhub/utils/catalog_labels.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/anilist_retry.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'discover_lighting.dart';

/// A route-owned cursor. Retain successful pages under the detail route,
/// discard the old request when the selection changes or the tab is hidden.
class AniListGrid extends StatefulWidget {
  const AniListGrid({
    super.key,
    required this.filter,
    required this.load,
    required this.delegate,
    required this.active,
    required this.onSelect,
    this.palette,
    this.ambient,
    this.session,
  });
  final AniListFilter filter;
  final AniListLoader load;
  final SliverGridDelegate delegate;
  final ValueChanged<AniListWork> onSelect;
  final bool active;
  final DiscoverPaletteCache? palette;
  final DiscoverAmbientController? ambient;
  final Object? session;

  @override
  State<AniListGrid> createState() => _AniListGridState();
}

class _AniListGridState extends State<AniListGrid> {
  final _rows = <AniListWork>[];
  final _ids = <int>{};
  CancelToken? _token;
  int _page = 0, _stalePages = 0;
  bool _failed = false, _more = true;
  bool get _limited => _rows.length >= DiscoverPagination.maxCatalogItems;
  bool get _stalled => _stalePages >= DiscoverPagination.maxNoProgressPages;

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_next());
  }

  @override
  void didUpdateWidget(AniListGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reset = widget.filter != oldWidget.filter;
    if (reset || !widget.active) _cancel();
    if (reset) {
      _page = _stalePages = 0;
      _rows.clear();
      _ids.clear();
      _more = true;
      _failed = false;
    }
    if (widget.active && _page == 0 && !_failed) unawaited(_next());
  }

  void _cancel() {
    _token?.cancel();
    _token = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  Future<void> _next() async {
    if (!widget.active || _token != null || !_more || _limited || _stalled) {
      return;
    }
    final token = _token = CancelToken();
    _failed = false;
    try {
      final result = await widget.load(widget.filter, _page + 1, token);
      if (token.isCancelled || !mounted) return;
      final previous = _rows.length;
      for (final item in result.items) {
        if (_limited) break;
        if (_ids.add(item['id'] as int)) _rows.add(item);
      }
      _stalePages = previous == _rows.length ? _stalePages + 1 : 0;
      _more = result.more;
      _page++;
    } catch (_) {
      if (!token.isCancelled) _failed = true;
    } finally {
      if (mounted && !token.isCancelled) setState(() => _token = null);
    }
  }

  void _loadMore() {
    unawaited(_next());
    setState(() {});
  }

  Widget _footer() {
    if (_token != null) {
      return const SizedBox.square(
        dimension: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    if (_failed) {
      return AniListRetry(
        metadata: true,
        onRetry: _loadMore,
        message: 'search.catalog-error',
        action: 'search.retry',
      );
    }
    if (_more && (_stalled || _limited)) {
      return Text(
        (_limited ? 'search.result-limit' : 'search.repeat-page-limit').i18n,
      );
    }
    if (_more && widget.active) {
      return OutlinedButton(
        onPressed: _loadMore,
        child: Text('search.more'.i18n),
      );
    }
    if (_rows.isEmpty && widget.active) return Text('common.no-result'.i18n);
    return const SizedBox.shrink();
  }

  Widget _poster(BuildContext context, int index) {
    final item = _rows[index];
    final images = item['coverImage'];
    final cover = images is Map
        ? images['large'] ?? images['extraLarge']
        : null;
    final date = item['startDate'];
    final year = (date is Map ? date['year'] : null) ?? item['seasonYear'];
    final format = switch (item['format']) {
      'MOVIE' => 'search.film'.i18n,
      'NOVEL' => 'extension-type.novel'.i18n,
      'ONE_SHOT' || 'MANGA' => 'Manga',
      'OVA' => 'OVA',
      'ONA' => 'ONA',
      _ => 'Anime',
    };
    final status = item['status']?.toString();
    final badge = switch (status) {
      'RELEASING' || 'NOT_YET_RELEASED' || 'FINISHED' || 'HIATUS' =>
        Localizations.localeOf(context).languageCode == 'es'
            ? CatalogLabels.status(status!, true)
            : 'search.$status'.i18n,
      _ => null,
    };
    return MediaPoster(
      key: ValueKey(('anilist', item['id'])),
      title: AniListCatalog.title(item),
      cover: cover is String ? cover : null,
      headers: null,
      badge: badge,
      subtitle: [
        format,
        if (year is int) '$year',
        if (item['episodes'] is int) '${item['episodes']} ep.',
      ].join('  ·  '),
      paletteCache: widget.palette,
      ambient: widget.ambient,
      lightingSession: widget.session,
      onTap: () => widget.onSelect(item),
    );
  }

  @override
  Widget build(BuildContext context) => SliverMainAxisGroup(
    slivers: [
      SliverGrid(
        gridDelegate: widget.delegate,
        delegate: SliverChildBuilderDelegate(_poster, childCount: _rows.length),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 22),
          child: Center(child: _footer()),
        ),
      ),
    ],
  );
}
