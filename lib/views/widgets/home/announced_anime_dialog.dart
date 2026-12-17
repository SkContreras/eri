import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/hero_tmdb_synopsis.dart';
import 'package:jiruhub/data/services/anime_announcement.dart';
import 'package:jiruhub/data/services/announcement_list.dart';
import 'package:jiruhub/data/services/detail_trailer.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/community/forum_actions.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';

const _ink = Color(0xfff5f5fc);
const _muted = Color(0xffb9b9cc);
const _line = Color(0xff474858);
const _rose = Color(0xffff9bae);
const _surface = Color(0xff1b1b2a);

/// Opened only by the announcements catalog. No episode, extension or
/// streaming source is resolved here, even when a saved title has aired.
class AnnouncedAnimeDialog extends StatefulWidget {
  const AnnouncedAnimeDialog({
    super.key,
    required this.item,
    this.seed,
    this.load = AnimeDiscovery.announcement,
  });
  final Featured item;
  final Map<dynamic, dynamic>? seed;
  final Future<Map<dynamic, dynamic>?> Function(int id, {bool refresh}) load;

  @override
  State<AnnouncedAnimeDialog> createState() => _AnnouncedAnimeDialogState();
}

class _AnnouncedAnimeDialogState extends State<AnnouncedAnimeDialog> {
  final _cancel = CancelToken();
  late Map<dynamic, dynamic> _media = {...?widget.seed};
  late final _list = AnnouncementList(JiruHubStorage.settings);
  bool _saved = false, _reminder = false, _busy = false;
  bool _loading = false, _failed = false, _opening = false;
  String? _message, _synopsis;
  bool get _es {
    final language = widget.item.anilistId == null
        ? null
        : JiruHubStorage.getSetting(SettingKey.language);
    return HeroTmdbSynopsis.usesSpanish(language ?? Localizations.localeOf(context).languageCode);
  }

  String t(String es, String en) => _es ? es : en;
  bool get _current => mounted && !_cancel.isCancelled && AnimeDiscovery.enabled;
  bool get _canSave =>
      _media['id'] == widget.item.anilistId &&
      _media['id'] != null &&
      _media['isAdult'] == false &&
      _media['title'] is Map;
  bool get _upcoming => !AnnouncementList.released(_media) && _media['status'] != 'CANCELLED';

  @override
  void initState() {
    super.initState();
    final id = widget.item.anilistId;
    if (id == null || id <= 0 || widget.item.adult) return;
    final entry = _list.entries[id];
    _saved = entry?['saved'] == true;
    _reminder = entry?['reminder'] == true;
    if (entry?['notice'] != null) unawaited(_acknowledge(id));
    unawaited(_load());
  }

  Future<void> _acknowledge(int id) async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final entry = _list.entries[id];
    if (entry == null || entry['notice'] == null) return;
    try {
      await _list.update(entry, read: true);
    } catch (_) {
      // The notice stays unread if the profile can't be written.
    }
  }

  Future<void> _load({bool refresh = false}) async {
    _loading = true;
    _failed = false;
    final item = widget.item;
    Map<dynamic, dynamic>? result;
    try {
      result = await widget.load(item.anilistId!, refresh: refresh);
    } catch (_) {
      // The card can still present the data that came with the catalog.
    }
    if (!mounted) return;
    final valid =
        _current && result != null && result['id'] == item.anilistId && result['isAdult'] == false;
    setState(() {
      if (valid) _media = {..._media, ...result!};
      _failed = !valid;
      _loading = false;
    });
    final locale = JiruHubStorage.getSetting(SettingKey.language);
    if (locale is! String || !_current || !HeroTmdbSynopsis.permitted(item, locale)) return;
    final localized = await HeroTmdbSynopsis.resolve(item, locale: locale, token: _cancel);
    if (_current && localized != null) setState(() => _synopsis = localized);
  }

  Future<void> _save({bool? saved, bool? reminder}) async {
    if (_busy || !_canSave) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _list.update(_media, saved: saved, reminder: reminder);
      if (!mounted) return;
      _saved = saved ?? _saved;
      _reminder = reminder ?? _reminder;
    } catch (_) {
      if (mounted) _message = t('No se pudo guardar el cambio.', 'Could not save the change.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _trailer(AnimeAnnouncement data) async {
    if (_opening || !_current) return;
    setState(() {
      _opening = true;
      _message = null;
    });
    try {
      final asset =
          data.trailer ??
          await resolveDetailTrailer(
            title: data.title,
            featured: widget.item,
            aniListId: widget.item.anilistId,
            budget: const Duration(seconds: 7),
            cancelToken: _cancel,
            current: () => _current,
          );
      if (!_current) return;
      if (asset == null) {
        _message = t('Aún no hay tráiler disponible.', 'No trailer is available yet.');
      } else if (!await YouTubePreviewPlayer.openExternal(asset) && mounted) {
        _message = t('No se pudo abrir el navegador.', 'Could not open the browser.');
      }
    } catch (_) {
      if (mounted) _message = t('No se pudo abrir el tráiler.', 'Could not open the trailer.');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = AnimeAnnouncement(
      widget.item,
      _media,
      spanish: _es,
      localizedSynopsis: _synopsis,
      youtubeImages:
          widget.item.anilistId != null &&
          AnimeDiscovery.enabled &&
          JiruHubStorage.getSetting(SettingKey.homeYouTubePreview) == true,
    );
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 740 || MediaQuery.textScalerOf(context).scale(14) > 20;
    return Dialog(
      backgroundColor: _surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 24,
        vertical: compact ? 14 : 30,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: const BorderSide(color: Color(0xff414252)),
      ),
      clipBehavior: Clip.antiAlias,
      child: DefaultTextStyle(
        style: Theme.of(
          context,
        ).textTheme.bodyMedium!.copyWith(color: _ink, fontSize: 14, height: 1.35, letterSpacing: 0),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 992, maxHeight: size.height * .93),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(),
              Flexible(
                child: SingleChildScrollView(
                  key: const ValueKey('announcement-scroll'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (data.banner != null || data.poster != null || data.preview != null)
                        _hero(data, size),
                      Padding(
                        padding: EdgeInsets.all(compact ? 16 : 24),
                        child: compact
                            ? _compact(data)
                            : Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Flexible(
                                    flex: 7,
                                    child: Column(
                                      children: [
                                        _poster(data),
                                        const SizedBox(height: 16),
                                        _actions(data),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 24),
                                  Expanded(
                                    flex: 20,
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [_title(data), _information(data)],
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _status => switch (_media['status']) {
    'FINISHED' => t('Finalizado', 'Finished'),
    'RELEASING' => t('En emisión', 'Airing'),
    'CANCELLED' => t('Cancelado', 'Cancelled'),
    'HIATUS' => t('En pausa', 'On hiatus'),
    _ => t('Anunciado', 'Announced'),
  };

  Widget _header() {
    final close = t('Cerrar', 'Close');
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 6, 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: t('Detalles del anime', 'Anime details'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  TextSpan(
                    text: '  ·  $_status',
                    style: const TextStyle(color: _muted),
                  ),
                ],
              ),
            ),
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(right: 10),
              child: SizedBox.square(
                dimension: 15,
                child: CircularProgressIndicator(strokeWidth: 2, color: _muted),
              ),
            ),
          Tooltip(
            message: close,
            child: TextButton(
              key: const ValueKey('close-announcement'),
              onPressed: () => Navigator.of(context).maybePop(),
              style: TextButton.styleFrom(
                foregroundColor: _muted,
                minimumSize: const Size.square(40),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Icon(Icons.close_rounded, size: 22, semanticLabel: close),
            ),
          ),
        ],
      ),
    );
  }

  Widget _compact(AnimeAnnouncement data) => LayoutBuilder(
    builder: (context, box) {
      final side = box.maxWidth * .28;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (side >= 74 && data.poster != null) ...[
                SizedBox(width: side, child: _poster(data)),
                const SizedBox(width: 14),
              ],
              Expanded(child: _title(data, compact: true)),
            ],
          ),
          const SizedBox(height: 16),
          _actions(data, split: box.maxWidth >= 340),
          _information(data),
        ],
      );
    },
  );

  Widget _image(
    String? url, {
    Widget? fallback,
    BoxFit fit = BoxFit.cover,
    Alignment alignment = Alignment.center,
  }) {
    const empty = ColoredBox(
      color: Color(0xff2a293d),
      child: Center(child: Icon(Icons.movie_outlined, color: _muted, size: 24)),
    );
    if (url == null) return fallback ?? empty;
    return CacheNetWorkImagePic(
      url,
      width: double.infinity,
      height: double.infinity,
      fit: fit,
      alignment: alignment,
      placeholder: const ColoredBox(color: Color(0xff262636)),
      fallback: fallback ?? empty,
    );
  }

  Widget _hero(AnimeAnnouncement data, Size size) {
    final images = <String>{
      ?data.banner,
      if (data.preview case final String url)
        url.replaceFirst('/hqdefault.jpg', '/maxresdefault.jpg'),
      ?data.preview,
      ?data.poster,
    };
    Widget? art;
    for (final url in images.toList().reversed) {
      // Portrait covers usually put faces above the center. Wide trailer
      // previews often have a title strip along the top.
      art = _image(
        url,
        fallback: art,
        alignment: url == data.banner
            ? Alignment.center
            : url == data.poster
            ? const Alignment(0, -.55)
            : const Alignment(0, .16),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        height: math.min(size.height * .225, (constraints.maxWidth * .212).clamp(112.0, 210.0)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            art!,
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x11111122), Colors.transparent, Color(0x44121125)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _poster(AnimeAnnouncement data) => AspectRatio(
    aspectRatio: .69,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: _image(
        data.poster,
        fallback: data.poster != widget.item.cover ? _image(widget.item.cover) : null,
      ),
    ),
  );

  Widget _actions(AnimeAnnouncement data, {bool split = false}) {
    final share = EriLink.title(widget.item.anilistId, data.title);
    Widget action(IconData icon, String label, VoidCallback? onTap, {bool active = false}) =>
        OutlinedButton(
          onPressed: onTap,
          style: OutlinedButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            foregroundColor: active ? _rose : _ink,
            disabledForegroundColor: _muted,
            backgroundColor: active ? const Color(0x25ff7895) : const Color(0x0cffffff),
            side: BorderSide(color: active ? const Color(0x99ff91a9) : _line),
          ),
          child: Row(
            children: [
              Icon(icon, size: 17),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 13, height: 1.25, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        );
    final buttons = [
      if (_canSave) ...[
        action(
          _saved ? Icons.bookmark_rounded : Icons.add_rounded,
          _saved ? t('En mi lista', 'On my list') : t('Añadir a mi lista', 'Add to my list'),
          _busy ? null : () => _save(saved: !_saved),
          active: _saved,
        ),
        if (_upcoming || _reminder)
          action(
            _reminder ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
            _reminder ? t('Aviso activado', 'Reminder on') : t('Notificar estreno', 'Notify me'),
            _busy ? null : () => _save(reminder: !_reminder),
            active: _reminder,
          ),
      ],
      if (widget.item.anilistId != null)
        action(
          Icons.play_arrow_outlined,
          _opening ? t('Buscando…', 'Looking up…') : t('Ver tráiler / PV', 'Watch trailer / PV'),
          _opening ? null : () => _trailer(data),
        ),
      if (share != null)
        action(
          Icons.share_outlined,
          t('Compartir', 'Share'),
          () => shareCommunityLink(context, Community.shared, share, _es),
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 9,
            runSpacing: 8,
            children: [
              for (final button in buttons)
                SizedBox(width: split ? (box.maxWidth - 9) / 2 : box.maxWidth, child: button),
            ],
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(_message!, style: const TextStyle(color: _rose)),
            ),
        ],
      ),
    );
  }

  Widget _title(AnimeAnnouncement data, {bool compact = false}) {
    final date = announcementDate(_media);
    final format = [data.format, if (data.year != null) '${data.year}'].join(' · ');
    final timing =
        announcementDateLabel(_media, _es) ?? t('Fecha por confirmar', 'Date to be confirmed');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          data.title,
          style: TextStyle(
            fontSize: compact ? 18 : 21,
            fontWeight: FontWeight.w700,
            letterSpacing: -.35,
            height: 1.2,
          ),
        ),
        if (data.alternateTitle case final String value) ...[
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(fontSize: compact ? 13 : 15, color: _muted),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            _tag(_status.toUpperCase(), strong: true),
            _tag(format),
            if (data.studio case final String studio) _tag(studio),
            if (data.source case final String source) _tag(source),
            if (_upcoming || date != null) _tag(timing),
          ],
        ),
        if (data.genres.isNotEmpty) ...[
          const SizedBox(height: 7),
          Wrap(spacing: 7, runSpacing: 7, children: data.genres.map(_tag).toList()),
        ],
      ],
    );
  }

  Widget _tag(String label, {bool strong = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: strong ? const Color(0xffcb2c58) : const Color(0x08ffffff),
      border: Border.all(color: strong ? const Color(0xffcb2c58) : _line),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11.5,
        height: 1.3,
        color: strong ? Colors.white : _ink,
        fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
      ),
    ),
  );

  Widget _section(String label, Widget child) => Padding(
    padding: const EdgeInsets.only(top: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(height: 7),
        child,
      ],
    ),
  );

  Widget _information(AnimeAnnouncement data) {
    final synopsis = data.synopsis;
    final cast = data.cast;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (synopsis.isNotEmpty)
          _section(t('Sinopsis', 'Synopsis'), Text(synopsis, style: const TextStyle(height: 1.42))),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              children: [
                Text(
                  t('Faltan datos de la ficha.', 'Some details are unavailable.'),
                  style: const TextStyle(color: _muted),
                ),
                TextButton.icon(
                  onPressed: () {
                    setState(() => unawaited(_load(refresh: true)));
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: Text(t('Reintentar', 'Retry')),
                ),
              ],
            ),
          ),
        if (_canSave && !_loading)
          _section(
            t('Información de producción', 'Production'),
            _grid(3, 160, [
              for (final field in data.production.entries)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(field.key, style: const TextStyle(fontSize: 12, color: _muted)),
                    Text(
                      field.value,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
            ]),
          ),
        if (cast.isNotEmpty)
          _section(
            t('Reparto principal', 'Main cast'),
            _grid(4, 148, [
              for (final role in cast)
                Row(
                  children: [
                    SizedBox.square(
                      dimension: 34,
                      child: ClipOval(
                        child: _image(
                          role.image,
                          fallback: const ColoredBox(
                            color: Color(0xff39394b),
                            child: Icon(Icons.person_outline, size: 18, color: _muted),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            role.name,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                          ),
                          if (role.actor != null)
                            Text(
                              role.actor!,
                              style: const TextStyle(fontSize: 11.5, color: _muted),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
            ]),
          ),
        if (data.preview != null || data.banner != null || data.poster != null)
          _section(
            t('Material promocional', 'Promotional material'),
            _grid(4, 130, [
              if (data.preview case final String url)
                _mediaTile(
                  url,
                  t('Tráiler / PV', 'Trailer / PV'),
                  () => _trailer(data),
                  play: true,
                ),
              if (data.banner case final String url)
                _mediaTile(url, t('Banner', 'Banner'), () => _enlarge(url)),
              if (data.poster case final String url)
                _mediaTile(url, t('Póster', 'Poster'), () => _enlarge(url)),
            ]),
          ),
        if (_canSave && _upcoming) _notice(),
      ],
    );
  }

  Widget _grid(int maxColumns, double minWidth, List<Widget> children) => LayoutBuilder(
    builder: (context, box) {
      final scale = math.max(1, MediaQuery.textScalerOf(context).scale(14) / 14);
      final columns = ((box.maxWidth + 12) / (minWidth * scale + 12)).floor().clamp(1, maxColumns);
      final width = (box.maxWidth - 12 * (columns - 1)) / columns;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [for (final child in children) SizedBox(width: width, child: child)],
      );
    },
  );

  Widget _mediaTile(String url, String caption, VoidCallback open, {bool play = false}) =>
      AspectRatio(
        aspectRatio: 16 / 9,
        child: Material(
          borderRadius: BorderRadius.circular(9),
          clipBehavior: Clip.antiAlias,
          color: const Color(0xff2b2b39),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _image(url),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0x08000000), Color(0xd9000000)],
                  ),
                ),
              ),
              if (play)
                const Center(
                  child: CircleAvatar(
                    backgroundColor: Colors.black54,
                    radius: 17,
                    child: Icon(Icons.play_arrow_rounded, color: Colors.white),
                  ),
                ),
              Positioned(
                left: 9,
                right: 8,
                bottom: 6,
                child: Text(
                  caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(onTap: open),
              ),
            ],
          ),
        ),
      );

  void _enlarge(String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xff0d0d18),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(child: _image(url, fit: BoxFit.contain)),
            ),
            const Positioned(top: 6, right: 6, child: CloseButton(color: Colors.white)),
          ],
        ),
      ),
    );
  }

  Widget _notice() {
    final exact = announcementDate(_media) != null;
    final label = _reminder
        ? t(
            'Te avisaremos en Inicio cuando haya novedades del estreno.',
            'You’ll see release updates on Home.',
          )
        : exact
        ? t(
            'Activa el aviso para saber cuándo se estrene este anime.',
            'Turn on reminders to find out when this anime premieres.',
          )
        : t(
            'Activa el aviso para saber cuándo se confirmen la fecha de estreno y los episodios.',
            'Turn on reminders for the premiere date and episode count.',
          );
    return Container(
      margin: const EdgeInsets.only(top: 17),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0x11ff7b97),
        border: Border.all(color: const Color(0x50ff93a9)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            _reminder ? Icons.notifications_active_outlined : Icons.notifications_none_rounded,
            color: _rose,
            size: 17,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 12.5))),
        ],
      ),
    );
  }
}
