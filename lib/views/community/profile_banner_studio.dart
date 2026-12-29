import 'dart:async';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/profiles/banner_catalog.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/services/profiles/vault.dart';

import 'profile_art.dart';
import 'profile_banner_canvas.dart';
import 'profile_banner_gallery.dart';
import 'profile_glass.dart';
import 'profile_identity.dart';

/// Produces a local draft. Only the existing profile form can publish it.
Future<Uint8List?> chooseProfileBanner(
  BuildContext context, {
  required Community community,
  required Json card,
  required bool es,
  required List<String> favorites,
  required BannerCatalog catalog,
  required bool blur,
  ProfileLook? look,
  Map<String, int>? releaseIds,
  MedalBook? book,
  Uint8List? avatar,
  Uint8List? draft,
}) {
  final collection = ProfileShowcase.parse(card['showcase']);
  return showDialog<Uint8List>(
    context: context,
    builder: (context) => ProfileBannerStudio(
      community: community,
      card: card,
      es: es,
      favorites: favorites,
      releaseIds:
          releaseIds ?? profileFavoriteIds(favorites, card['favoriteIds']),
      catalog: catalog,
      collection: collection,
      look: look ?? collection.resolve(null),
      book: book,
      blur: blur,
      avatar: avatar,
      draft: draft,
    ),
  );
}

class ProfileBannerStudio extends StatefulWidget {
  const ProfileBannerStudio({
    super.key,
    required this.community,
    required this.card,
    required this.es,
    required this.favorites,
    required this.releaseIds,
    required this.catalog,
    required this.collection,
    required this.look,
    this.book,
    required this.blur,
    this.avatar,
    this.draft,
  });

  final Community community;
  final Json card;
  final bool es, blur;
  final List<String> favorites;
  final Map<String, int> releaseIds;
  final BannerCatalog catalog;
  final ProfileShowcase collection;
  final ProfileLook look;
  final MedalBook? book;
  final Uint8List? avatar, draft;

  @override
  State<ProfileBannerStudio> createState() => _ProfileBannerStudioState();
}

class _ProfileBannerStudioState extends State<ProfileBannerStudio> {
  late final String? _owner;
  late final StreamSubscription<bool> _permissions;
  final _scroll = ScrollController();
  List<BannerPanel> _panels = [];
  int _active = 0;
  double _startZoom = 1;
  BannerTone _tone = BannerTone.original;
  bool _profile = false;
  bool _showPrizes = false;
  bool _movingPrizes = false;
  Offset _prizePosition = const Offset(169, 144);
  bool _encoding = false;
  bool _dragging = false;
  String? _issue;
  CancelToken? _reading;

  BannerPanel? get current => _panels.elementAtOrNull(_active);
  bool get adding => current == null && _panels.isNotEmpty;
  ProfileBannerPainter get painter => ProfileBannerPainter(
    _panels,
    _tone,
    prizePosition: _prizePosition,
    prizes: _showPrizes ? widget.book?.pins ?? const [] : const [],
  );
  String t(String es, String en) => widget.es ? es : en;

  @override
  void initState() {
    super.initState();
    _owner = widget.community.code;
    widget.community.addListener(_ownerChanged);
    _permissions = widget.catalog.permissions.listen((enabled) {
      if (!mounted) return;
      if (!enabled) _stopReading();
      setState(() {});
    });
    final current = widget.draft ?? widget.card['cover'];
    if (current is Uint8List) {
      _load(t('Tu portada', 'Your cover'), (_) async => current);
    } else if (_owner != null &&
        current is String &&
        RegExp(r'^[a-f0-9]{32}$').hasMatch(current)) {
      _load(
        t('Tu portada', 'Your cover'),
        (_) => widget.community.photo(_owner, 'cover', current),
      );
    } else {
      _asset('sky-courier', t('Entre nubes', 'Cloud courier'));
    }
  }

  void _ownerChanged() {
    if (!mounted || _owner == widget.community.code) return;
    _stopReading();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  @override
  void dispose() {
    widget.community.removeListener(_ownerChanged);
    _reading?.cancel();
    _permissions.cancel();
    _scroll.dispose();
    for (final panel in _panels) {
      panel.image.dispose();
    }
    super.dispose();
  }

  void _stopReading() {
    _reading?.cancel();
    setState(() {
      _reading = null;
      _issue = null;
    });
  }

  void _asset(String id, String label) => _load(label, (_) async {
    final bytes = await rootBundle.load('assets/community/$id.webp');
    return Uint8List.sublistView(bytes);
  }, source: id);

  void _anime(BannerMatch match) {
    final uri = match.banner ?? match.poster!;
    final backup = match.banner != null ? match.poster : null;
    _load(
      match.title,
      (token) => widget.catalog.image(uri, token),
      source: 'anime-${match.id}',
      backup: backup == null
          ? null
          : (token) => widget.catalog.image(backup, token),
    );
  }

  Future<void> _load(
    String label,
    Future<Uint8List?> Function(CancelToken) read, {
    String? source,
    Future<Uint8List?> Function(CancelToken)? backup,
  }) async {
    if (_encoding) return;
    _reading?.cancel();
    final token = CancelToken();
    setState(() {
      _issue = null;
      _reading = token;
    });

    Future<ui.Image?> decode(
      Future<Uint8List?> Function(CancelToken) get,
    ) async {
      final bytes = await get(token);
      if (bytes == null || token.isCancelled) return null;
      return decodeProfilePicture(bytes, profileCoverSize * 2);
    }

    try {
      ui.Image? frame;
      try {
        frame = await decode(read);
      } catch (_) {
        if (backup == null || token.isCancelled) rethrow;
        frame = await decode(backup);
      }
      if (frame == null) return;
      if (!mounted || token.isCancelled || _owner != widget.community.code) {
        frame.dispose();
        return;
      }
      final panel = BannerPanel(
        frame,
        label,
        source: source,
        poster: frame.width < frame.height && _panels.length <= 1 && !adding,
      ).reset();
      final old = current;
      setState(() {
        _panels = [..._panels];
        if (old == null) {
          _panels.add(panel);
        } else {
          _panels[_active] = panel;
        }
        _profile = false;
      });
      old?.image.dispose();
      if (_scroll.hasClients && _scroll.offset > 0) {
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    } catch (error) {
      if (mounted && !token.isCancelled) {
        setState(
          () => _issue = switch (error is FormatException
              ? error.message
              : null) {
            'size' => t(
              'El archivo supera los 12 MB.',
              'The file exceeds 12 MB.',
            ),
            'pixels' || 'aspect' => t(
              'Reduce la resolución o recorta la imagen.',
              'Reduce the resolution or crop the image.',
            ),
            _ => t(
              'No se pudo abrir la imagen. Prueba otra o sube un JPG, PNG o WebP.',
              'Cannot open this image. Try another one or upload a JPG, PNG or WebP.',
            ),
          },
        );
      }
    } finally {
      if (mounted && !token.isCancelled) setState(() => _reading = null);
    }
  }

  void _activate(int index) {
    _stopReading();
    setState(() {
      _active = index;
      _profile = false;
    });
  }

  void _replace(BannerPanel updated) {
    setState(() => _panels = [..._panels]..[_active] = updated);
  }

  void _remove() {
    if (_panels.length < 2 || adding) return;
    _stopReading();
    final removed = _panels[_active];
    setState(() {
      _panels = [..._panels]..removeAt(_active);
      _active = _active.clamp(0, _panels.length - 1);
    });
    removed.image.dispose();
  }

  Future<void> _apply() async {
    if (_encoding ||
        _reading != null ||
        current == null ||
        _owner != widget.community.code) {
      return;
    }
    setState(() => _encoding = true);
    try {
      final result = await painter.encode();
      if (mounted && _owner == widget.community.code) {
        Navigator.pop(context, result);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _encoding = false;
          _issue = t(
            'No se pudo preparar la portada. Prueba otra imagen.',
            'Unable to prepare the cover. Try a different image.',
          );
        });
      }
    }
  }

  Widget _header(bool compact) {
    final upload = t('Subir imagen', 'Upload image');
    final prizeLabel = _showPrizes
        ? t('Ocultar mis logros', 'Hide my achievements')
        : t('Mostrar mis logros', 'Show my achievements');
    void togglePrizes() => setState(() => _showPrizes = !_showPrizes);
    void pick() => _load(upload, (_) => pickProfileSource());
    return Row(
      children: [
        Expanded(
          child: Text(
            t('Portada de perfil', 'Profile cover'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 18 : 21,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        if (widget.book?.pins.isNotEmpty == true)
          if (compact)
            IconButton(
              tooltip: prizeLabel,
              isSelected: _showPrizes,
              selectedIcon: Icon(
                Icons.emoji_events,
                color: Theme.of(context).colorScheme.primary,
              ),
              icon: const Icon(Icons.emoji_events_outlined),
              onPressed: togglePrizes,
            )
          else ...[
            Tooltip(
              message: prizeLabel,
              child: FilterChip(
                avatar: const Icon(Icons.emoji_events_outlined, size: 18),
                selected: _showPrizes,
                backgroundColor: const Color(0x14ffffff),
                selectedColor: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: .22),
                label: Text(t('Mis logros', 'My achievements')),
                onSelected: (_) => togglePrizes(),
              ),
            ),
            const SizedBox(width: 10),
          ],
        if (compact)
          IconButton(
            tooltip: upload,
            onPressed: pick,
            icon: const Icon(Icons.file_upload_outlined),
          )
        else
          OutlinedButton.icon(
            onPressed: pick,
            icon: const Icon(Icons.file_upload_outlined, size: 18),
            label: Text(upload),
          ),
        const SizedBox(width: 5),
        IconButton(
          tooltip: t('Cerrar editor de portada', 'Close cover editor'),
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );
  }

  Widget _surface(double width, bool compact) {
    final ratio = profileCoverSize.width / width;
    final scale = MediaQuery.textScalerOf(context).scale(14);
    final art = CustomPaint(painter: painter, size: profileCoverSize);
    final ready = _panels.isNotEmpty && _reading == null;
    final previewText = _profile
        ? t('Volver al encuadre', 'Back to crop')
        : t('Ver en perfil', 'Preview on profile');
    void move(Offset delta) {
      final panel = current;
      if (panel == null || _profile) return;
      final area = ProfileBannerPainter.bounds(_active, _panels.length);
      _replace(panel.drag(delta, area.size));
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: ColoredBox(
        color: profileInk,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Semantics(
              label: adding
                  ? t('Elige otra imagen', 'Choose another image')
                  : current?.label,
              child: Focus(
                onKeyEvent: (node, event) {
                  if (event is KeyUpEvent || !ready || _profile) {
                    return KeyEventResult.ignored;
                  }
                  final delta = {
                    LogicalKeyboardKey.arrowUp: const Offset(0, -10),
                    LogicalKeyboardKey.arrowDown: const Offset(0, 10),
                    LogicalKeyboardKey.arrowLeft: const Offset(-10, 0),
                    LogicalKeyboardKey.arrowRight: const Offset(10, 0),
                  }[event.logicalKey];
                  if (delta == null) return KeyEventResult.ignored;
                  move(delta);
                  return KeyEventResult.handled;
                },
                child: MouseRegion(
                  cursor: !_profile && ready
                      ? SystemMouseCursors.move
                      : MouseCursor.defer,
                  child: GestureDetector(
                    key: const Key('banner-canvas'),
                    behavior: HitTestBehavior.opaque,
                    onTapUp: !ready || _profile
                        ? null
                        : (details) => _activate(
                            ProfileBannerPainter.hit(
                              details.localPosition * ratio,
                              _panels.length,
                            ),
                          ),
                    onScaleStart: !ready || _profile
                        ? null
                        : (details) {
                            final point = details.localFocalPoint * ratio;
                            _movingPrizes =
                                _showPrizes &&
                                painter.prizeBounds.inflate(7).contains(point);
                            if (!_movingPrizes) {
                              _activate(
                                ProfileBannerPainter.hit(point, _panels.length),
                              );
                              _startZoom = current!.zoom;
                            }
                            setState(() => _dragging = true);
                          },
                    onScaleUpdate: (details) {
                      if (!_dragging) return;
                      if (_movingPrizes) {
                        setState(
                          () => _prizePosition =
                              painter.prizeBounds.center +
                              details.focalPointDelta * ratio,
                        );
                        return;
                      }
                      if (current == null) return;
                      if (details.pointerCount > 1) {
                        _replace(
                          current!.adjust(zoom: _startZoom * details.scale),
                        );
                      }
                      move(details.focalPointDelta * ratio);
                    },
                    onScaleEnd: (_) => setState(() => _dragging = false),
                    child: _profile
                        ? IgnorePointer(
                            child: ProfileIdentity(
                              card: widget.card,
                              es: widget.es,
                              collection: widget.collection,
                              look: widget.look,
                              avatarPreview: widget.avatar,
                              coverLayer: FittedBox(
                                fit: BoxFit.cover,
                                clipBehavior: Clip.hardEdge,
                                child: art,
                              ),
                            ),
                          )
                        : AspectRatio(aspectRatio: 3, child: art),
                  ),
                ),
              ),
            ),
            if (!_dragging && ready && !_profile && (!compact || adding))
              Positioned(
                left: 12,
                bottom: 10,
                right: 62,
                child: IgnorePointer(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        color: const Color(0xa6090814),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Text(
                          adding
                              ? t('Elige otra imagen', 'Choose another image')
                              : _showPrizes
                              ? t(
                                  'Arrastra la imagen o los logros',
                                  'Drag the image or awards',
                                )
                              : t(
                                  'Arrastra para encuadrar',
                                  'Drag to reposition',
                                ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (ready && !_dragging)
              Positioned(
                right: 9,
                bottom: 5,
                child: IconButton.filledTonal(
                  onPressed: () => setState(() => _profile = !_profile),
                  tooltip: previewText,
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xb5090814),
                    foregroundColor: Colors.white,
                  ),
                  icon: Icon(
                    _profile ? Icons.crop_rounded : Icons.visibility_outlined,
                    size: scale.clamp(19, 24),
                  ),
                ),
              ),
            if (!ready && _reading != null)
              const Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(minHeight: 3),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tools(bool compact) {
    final panel = current;
    final color = Theme.of(context).colorScheme.primary;
    final tones = {
      BannerTone.original: t('Natural', 'Natural'),
      BannerTone.cinema: t('Cine', 'Cinema'),
      BannerTone.dusk: t('Ocaso', 'Dusk'),
      BannerTone.manga: 'Manga',
    };
    final effects = Wrap(
      spacing: 6,
      children: [
        for (final entry in tones.entries)
          ChoiceChip(
            key: ValueKey('tone-${entry.key.name}'),
            showCheckmark: false,
            selected: _tone == entry.key,
            label: Text(entry.value),
            backgroundColor: const Color(0x10ffffff),
            selectedColor: color.withValues(alpha: .17),
            labelStyle: TextStyle(
              fontSize: 13,
              color: _tone == entry.key ? color : Colors.white,
              fontWeight: _tone == entry.key
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
            side: BorderSide(
              color: _tone == entry.key ? color : Colors.white24,
            ),
            onSelected: (_) => setState(() => _tone = entry.key),
          ),
      ],
    );
    final zoom = Row(
      children: [
        const Icon(Icons.zoom_in_rounded, size: 21, color: profileMuted),
        Expanded(
          child: Slider(
            key: const Key('banner-zoom'),
            min: 1,
            max: 2.5,
            value: panel?.zoom ?? 1,
            semanticFormatterCallback: (v) => '${(v * 100).round()}%',
            onChanged: panel == null
                ? null
                : (v) => _replace(panel.adjust(zoom: v)),
          ),
        ),
        Text(
          '${((panel?.zoom ?? 1) * 100).round()}%',
          style: const TextStyle(fontSize: 13, color: profileMuted),
        ),
        IconButton(
          tooltip: t('Restablecer encuadre', 'Reset framing'),
          onPressed: panel == null ? null : () => _replace(panel.reset()),
          icon: const Icon(Icons.restart_alt_rounded, size: 21),
        ),
        if (panel != null && panel.portrait)
          IconButton(
            tooltip: panel.poster
                ? t('Rellenar portada', 'Fill cover')
                : t('Póster completo', 'Full poster'),
            onPressed: () => _replace(panel.adjust(poster: !panel.poster)),
            icon: Icon(
              panel.poster ? Icons.crop_free : Icons.fit_screen_outlined,
              size: 21,
            ),
          ),
      ],
    );
    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [zoom, effects],
          )
        : Row(
            children: [
              Expanded(child: zoom),
              const SizedBox(width: 20),
              effects,
            ],
          );
  }

  Widget _footer(bool compact) {
    final color = Theme.of(context).colorScheme.primary;
    final canAdd = _panels.isNotEmpty && _panels.length < 3;
    final slots = Wrap(
      spacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < _panels.length; i++)
          Semantics(
            selected: _active == i,
            button: true,
            child: Tooltip(
              message: _panels[i].label,
              child: InkWell(
                key: ValueKey('banner-panel-$i'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => _activate(i),
                child: Container(
                  width: compact ? 45 : 62,
                  height: 42,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: i == _active ? color : Colors.white24,
                      width: 2,
                    ),
                  ),
                  padding: const EdgeInsets.all(2),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: RawImage(
                      image: _panels[i].image,
                      fit: BoxFit.cover,
                      alignment: _panels[i].portrait
                          ? const Alignment(0, -.68)
                          : Alignment.center,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (canAdd)
          TextButton.icon(
            key: const Key('banner-add'),
            onPressed: () =>
                _activate(adding ? _panels.length - 1 : _panels.length),
            icon: Icon(adding ? Icons.close : Icons.add, size: 18),
            label: Text(
              adding ? t('Cancelar', 'Cancel') : t('Combinar', 'Combine'),
            ),
          ),
        if (_panels.length > 1 && !adding)
          IconButton(
            tooltip: t('Quitar imagen', 'Remove image'),
            onPressed: _remove,
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
          ),
      ],
    );
    final apply = FilledButton.icon(
      key: const Key('banner-apply'),
      onPressed: current == null || _reading != null || _encoding
          ? null
          : _apply,
      label: Text(t('Usar portada', 'Use cover')),
      icon: const Icon(Icons.check_rounded, size: 18),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_encoding) const LinearProgressIndicator(),
        if (_issue != null)
          Semantics(
            liveRegion: true,
            child: Text(
              _issue!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (compact) ...[
          slots,
          const SizedBox(height: 6),
          apply,
        ] else
          Row(
            children: [
              Expanded(child: slots),
              const SizedBox(width: 10),
              apply,
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ProfileGlass(
    width: 856,
    height: 772,
    accent: widget.look.accent,
    blur: widget.blur,
    child: LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth < 560 ||
            MediaQuery.textScalerOf(context).scale(14) > 18;
        final gutter = compact ? 14.0 : 22.0;
        final width = box.maxWidth - 2 * gutter;
        final scrollFooter =
            box.maxHeight < 440 ||
            MediaQuery.textScalerOf(context).scale(14) > 24;
        final footer = Padding(
          padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 13),
          child: _footer(compact),
        );
        return AbsorbPointer(
          absorbing: _encoding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(gutter, 9, gutter - 6, 9),
                child: _header(compact),
              ),
              Flexible(
                child: SingleChildScrollView(
                  controller: _scroll,
                  child: Column(
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _surface(width, compact),
                            const SizedBox(height: 5),
                            _tools(compact || width < 680),
                            const SizedBox(height: 10),
                            ProfileBannerGallery(
                              key: ValueKey(widget.catalog.enabled),
                              catalog: widget.catalog,
                              favorites: widget.favorites,
                              releaseIds: widget.releaseIds,
                              es: widget.es,
                              source: current?.source,
                              onSearch: _stopReading,
                              onAsset: _asset,
                              onAnime: _anime,
                            ),
                          ],
                        ),
                      ),
                      if (scrollFooter) footer,
                    ],
                  ),
                ),
              ),
              if (!scrollFooter) ...[
                const Divider(height: 1, color: Colors.white12),
                footer,
              ],
            ],
          ),
        );
      },
    ),
  );
}
