import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/banner_catalog.dart';

import 'profile_glass.dart';

/// Shows local titles immediately. Only a tap or a submitted search triggers
/// an online query. Rebuilding while the user drags never refetches artwork.
class ProfileBannerGallery extends StatefulWidget {
  const ProfileBannerGallery({
    super.key,
    required this.catalog,
    required this.favorites,
    required this.es,
    required this.source,
    required this.onAsset,
    required this.onAnime,
    required this.onSearch,
    this.pickFavorite = false,
    this.initialTitle,
    this.releaseIds = const {},
  });

  final BannerCatalog catalog;
  final List<String> favorites;
  final bool es, pickFavorite;
  final String? initialTitle;
  final Map<String, int> releaseIds;
  final String? source;
  final void Function(String asset, String label) onAsset;
  final ValueChanged<BannerMatch> onAnime;
  final VoidCallback onSearch;

  @override
  State<ProfileBannerGallery> createState() => _ProfileBannerGalleryState();
}

class _ProfileBannerGalleryState extends State<ProfileBannerGallery> {
  final _query = TextEditingController();
  final _thumbnails = <Uri, Future<Uint8List>>{};
  CancelToken? _search;
  List<BannerFavorite> _library = const [];
  List<BannerMatch>? _results;
  String? _error;
  bool _waiting = false;
  String t(String es, String en) => widget.es ? es : en;

  @override
  void initState() {
    super.initState();
    if (widget.catalog.enabled) {
      _loadLibrary();
      if (widget.initialTitle case final title?) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _submit(title);
        });
      }
    }
  }

  Future<void> _loadLibrary() async {
    try {
      final rows = await widget.catalog.library();
      if (mounted) {
        setState(
          () => _library = [
            for (final row in rows)
              (title: row.title, releaseId: row.releaseId),
          ],
        );
      }
    } catch (_) {
      // Profile favorites and manual search do not require a local database.
    }
  }

  @override
  void dispose() {
    _search?.cancel();
    _query.dispose();
    super.dispose();
  }

  List<BannerFavorite> get _favorites {
    final seen = <String>{};
    final rows = <BannerFavorite>[];
    for (final title in widget.favorites) {
      final normalized = title.trim().toLowerCase();
      if (normalized.isEmpty || !seen.add(normalized)) continue;
      final ids = _library
          .where((f) => f.title.toLowerCase() == normalized)
          .map((f) => f.releaseId)
          .toSet();
      rows.add((
        title: title.trim(),
        releaseId:
            widget.releaseIds[title] ?? (ids.length == 1 ? ids.first : null),
      ));
    }
    for (final row in _library) {
      if (seen.add(row.title.toLowerCase())) rows.add(row);
    }
    return rows;
  }

  void _clear() {
    _search?.cancel();
    _query.clear();
    setState(() {
      _waiting = false;
      _error = null;
      _results = null;
      _thumbnails.clear();
    });
  }

  Future<void> _find(BannerFavorite favorite) async {
    if (favorite.title.trim().isEmpty || !widget.catalog.enabled) return;
    FocusScope.of(context).unfocus();
    widget.onSearch();
    _search?.cancel();
    final cancel = _search = CancelToken();
    _query.text = favorite.title;
    setState(() {
      _waiting = true;
      _results = null;
      _error = null;
      _thumbnails.clear();
    });
    try {
      final matches = await widget.catalog.search(favorite, cancel);
      if (!mounted || cancel.isCancelled || !widget.catalog.enabled) return;
      setState(() {
        _results = matches;
        if (matches.isEmpty) {
          _error = t(
            'No hay imágenes para este título. Prueba otro nombre.',
            'No artwork found for this title. Try another name.',
          );
        }
      });
    } catch (_) {
      if (mounted && !cancel.isCancelled) {
        setState(
          () => _error = t(
            'No se pudo consultar el catálogo. Vuelve a intentarlo.',
            'The catalog is unavailable. Try again.',
          ),
        );
      }
    } finally {
      if (mounted && !cancel.isCancelled) setState(() => _waiting = false);
    }
  }

  void _submit(String title) => _find((title: title.trim(), releaseId: null));

  Future<void> _all(List<BannerFavorite> rows) async {
    final selected = await showDialog<BannerFavorite>(
      context: context,
      builder: (context) => ProfileGlass(
        width: 460,
        height: 550,
        blur: false,
        child: Column(
          children: [
            ListTile(
              title: Text(t('Todos mis animes', 'All my anime')),
              trailing: const CloseButton(),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (_, i) => ListTile(
                  leading: const Icon(Icons.favorite_border_rounded, size: 19),
                  title: Text(
                    rows[i].title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop(context, rows[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (selected != null && mounted) await _find(selected);
  }

  Widget _favoritesBar(double width) {
    final rows = _favorites;
    final accent = Theme.of(context).colorScheme.primary;
    final shown = width < 490 ? 2 : 4;
    return Column(
      children: [
        TextField(
          key: const Key('banner-search'),
          controller: _query,
          onSubmitted: _submit,
          autofocus: widget.pickFavorite && widget.initialTitle == null,
          autocorrect: false,
          maxLength: 120,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: t('Buscar anime', 'Search anime'),
            counterText: '',
            isDense: true,
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_results != null || _waiting || _error != null)
                  IconButton(
                    tooltip: t('Volver a la galería', 'Back to gallery'),
                    onPressed: _clear,
                    icon: const Icon(Icons.close_rounded, size: 19),
                  ),
                if (width > 460)
                  Text(
                    widget.catalog.name,
                    style: const TextStyle(color: profileMuted, fontSize: 13),
                  ),
                IconButton(
                  tooltip: t(
                    'Buscar en ${widget.catalog.name}',
                    'Search ${widget.catalog.name}',
                  ),
                  onPressed: () => _submit(_query.text),
                  icon: Icon(
                    Icons.arrow_forward_rounded,
                    size: 21,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (rows.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              for (final row in rows.take(shown))
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: Tooltip(
                      message: row.title,
                      child: ActionChip(
                        avatar: Icon(
                          Icons.favorite_rounded,
                          color: accent,
                          size: 15,
                        ),
                        label: Text(
                          row.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        backgroundColor: const Color(0x14ffffff),
                        side: const BorderSide(color: Color(0x36ffffff)),
                        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                        onPressed: () => _find(row),
                      ),
                    ),
                  ),
                ),
              if (rows.length > shown)
                IconButton(
                  tooltip: t('Todos mis animes', 'All my anime'),
                  icon: const Icon(Icons.more_horiz_rounded),
                  onPressed: () => _all(rows),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _result(BannerMatch match) {
    final source = 'anime-${match.id}';
    final selected = widget.source == source;
    final color = Theme.of(context).colorScheme.primary;
    final fallback = Icon(Icons.landscape_outlined, color: color);
    return Semantics(
      selected: selected,
      button: true,
      child: GlassTile(
        key: ValueKey(source),
        tint: selected ? color : null,
        active: selected,
        padding: const EdgeInsets.all(8),
        onTap: () {
          if (widget.catalog.enabled) widget.onAnime(match);
        },
        child: Row(
          children: [
            SizedBox(
              width: 39,
              height: 54,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: match.thumbnail == null
                    ? fallback
                    : FutureBuilder<Uint8List>(
                        future: _thumbnails.putIfAbsent(
                          match.thumbnail!,
                          () async =>
                              widget.catalog.image(match.thumbnail!, _search!),
                        ),
                        builder: (context, state) => state.hasData
                            ? Image.memory(
                                state.requireData,
                                cacheWidth: 90,
                                excludeFromSemantics: true,
                                fit: BoxFit.cover,
                                errorBuilder: (_, error, stack) => fallback,
                              )
                            : fallback,
                      ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    match.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    [
                      if (match.year != null) '${match.year}',
                      if (widget.pickFavorite)
                        t('Ficha del anime', 'Anime details')
                      else
                        match.banner != null
                            ? t('Panorámica', 'Wide')
                            : t('Póster', 'Poster'),
                    ].join(' · '),
                    style: const TextStyle(color: profileMuted, fontSize: 12),
                  ),
                ],
              ),
            ),
            Icon(
              selected ? Icons.check_circle : Icons.chevron_right,
              color: color,
              size: 19,
            ),
          ],
        ),
      ),
    );
  }

  Widget _presets(double width) {
    final assets = [
      ('sky-courier', t('Entre nubes', 'Cloud courier')),
      ('night-courier', t('Medianoche', 'Midnight')),
      ('c1', t('Neón', 'Neon')),
      ('c0', t('Último tren', 'Last train')),
      ('c2', t('Verano', 'Summer')),
      ('welcome', t('Luna', 'Moon')),
    ];
    final columns = width < 455
        ? 2
        : width < 680
        ? 3
        : 6;
    final color = Theme.of(context).colorScheme.primary;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (asset, label) in assets)
          SizedBox(
            width: (width - 8 * (columns - 1)) / columns,
            height: width < 510 ? 66 : 82,
            child: Semantics(
              button: true,
              selected: widget.source == asset,
              child: Material(
                color: profileInk,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  side: widget.source == asset
                      ? BorderSide(color: color, width: 2.5)
                      : const BorderSide(color: Colors.white24),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Ink.image(
                  image: AssetImage('assets/community/$asset.webp'),
                  fit: BoxFit.cover,
                  alignment: asset == 'night-courier'
                      ? const Alignment(0, -.68)
                      : Alignment.center,
                  child: InkWell(
                    key: ValueKey('banner-$asset'),
                    onTap: () => widget.onAsset(asset, label),
                    child: Ink(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Color(0xc5060614)],
                          stops: [.25, 1],
                        ),
                      ),
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final results = _results;
      final online = widget.catalog.enabled;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (online)
            _favoritesBar(width)
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                t(
                  'Para buscar en AniList, activa «Motor unificado de episodios» en Ajustes → Catálogo y privacidad → Servicios en línea.',
                  'To search AniList, enable “Unified episode engine” in Settings → Catalog and privacy → Online services.',
                ),
                style: const TextStyle(color: profileMuted),
              ),
            ),
          const SizedBox(height: 8),
          if (_waiting) const LinearProgressIndicator(minHeight: 2),
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!)),
          if (results != null && results.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final match in results)
                  SizedBox(
                    width: width < 560 ? width : (width - 8) / 2,
                    child: _result(match),
                  ),
              ],
            )
          else if (!_waiting && !widget.pickFavorite) ...[
            Text(
              t('Fondos de Eri', 'Eri backgrounds'),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 9),
            _presets(width),
          ],
        ],
      );
    },
  );
}

/// Link a title to a specific installment. Typed text stays editable and can
/// still be saved as a legacy title when the catalog is disabled.
Future<BannerMatch?> pickFavoriteAnime(
  BuildContext context,
  BannerCatalog catalog, {
  required bool es,
  String? title,
}) => showDialog<BannerMatch>(
  context: context,
  builder: (dialog) => ProfileGlass(
    width: 590,
    height: 630,
    blur: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          title: Text(es ? 'Elegir ficha de anime' : 'Choose anime details'),
          trailing: const CloseButton(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(15, 0, 15, 15),
            child: StreamBuilder<bool>(
              stream: catalog.permissions,
              builder: (context, _) => ProfileBannerGallery(
                key: ValueKey(catalog.enabled),
                catalog: catalog,
                favorites: const [],
                source: null,
                pickFavorite: true,
                initialTitle: title,
                es: es,
                onSearch: () {},
                onAsset: (_, _) {},
                onAnime: (selection) => Navigator.pop(dialog, selection),
              ),
            ),
          ),
        ),
      ],
    ),
  ),
);
