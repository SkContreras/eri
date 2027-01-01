import 'package:flutter/material.dart';
import 'package:jiruhub/theme/artwork_colors.dart';
import 'package:jiruhub/views/widgets/artwork_palette.dart';
import 'package:jiruhub/views/widgets/watch/reader_navigation.dart';
import 'package:jiruhub/services/reader/reader_union.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/reader/reader_languages.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/cover.dart';

class ReaderDetail extends StatefulWidget {
  const ReaderDetail({
    super.key,
    required this.detail,
    required this.source,
    required this.novel,
    required this.saved,
    required this.group,
    required this.select,
    required this.read,
    required this.favorite,
    required this.tracking,
    required this.busy,
    required this.failed,
    this.dynamicLighting = true,
    this.banner,
    this.cover,
    this.resume,
    this.scroll,
  });
  final ExtensionDetail detail;
  final String source;
  final bool dynamicLighting;
  final bool novel, saved, busy, failed;
  final int group;
  final int? resume;
  final String? banner,cover;
  final ScrollController? scroll;
  final Widget tracking;
  final VoidCallback favorite;
  final ValueChanged<int> select, read;
  @override
  State<ReaderDetail> createState() => _ReaderDetailState();
}

class _ReaderDetailState extends State<ReaderDetail> with ArtworkPalette<ReaderDetail> {
  bool descending = false, expanded = false, compact = false;
  @override
  Widget build(BuildContext context) {
    final detail = widget.detail;
    final groups = detail.episodes ?? const <ExtensionEpisodeGroup>[];
    final selected = groups.isEmpty
        ? 0
        : widget.group.clamp(0, groups.length - 1);
    final chapters = groups.isEmpty
        ? const <ExtensionEpisode>[]
        : groups[selected].urls;
    final web = const bool.fromEnvironment('ERI_READER_TRIAL') &&
        groups.isNotEmpty && groups[selected].edition == 'reader-web';
    final resume = widget.resume;
    final resumeAt = resume != null && resume >= 0 && resume < chapters.length
        ? resume
        : null;
    final startAt=chapters.indexWhere((row)=>chapterNumber(row)==1);
    final banner =
        PublicCoverRequest.url(
          detail.backdrop == detail.cover ? null : detail.backdrop,
        ) ??
        PublicCoverRequest.url(widget.banner);
    final image = banner != null && banner != detail.cover;
    final preferred = PublicCoverRequest.url(widget.cover);
    final poster = preferred ?? PublicCoverRequest.url(detail.cover);
    final id = detail.anilistId;
    useArtwork(
      widget.dynamicLighting
          ? DiscoverArtworkColors.key(poster, preferred == null ? detail.headers : null) ??
              DiscoverArtworkColors.key(banner, detail.headers)
          : null,
      identity: id == null ? 'title:${detail.title}' : 'anilist:$id',
    );
    final theme = colors.materialTheme(Theme.of(context));
    final scheme = theme.colorScheme;
    final tint = scheme.primary;
    final base = colors.background;
    final surface = colors.surface;
    final description = detail.desc?.trim() ?? '';
    final format = detail.format ?? (widget.novel ? 'Novela' : 'Cómic');
    final status =
        const {
          'ongoing': 'En publicación',
          'completed': 'Finalizado',
          'hiatus': 'En pausa',
          'cancelled': 'Cancelado',
        }[detail.status] ??
        detail.status;
    final meta = [
      format,
      if (detail.premiere != null) detail.premiere!.split('-').first,
      if (status != null) status,
      widget.source,
    ].join('   ·   ');
    final actions = Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          onPressed: chapters.isEmpty || widget.busy
              ? null
              : () => widget.read(resumeAt ?? (startAt<0?0:startAt)),
          icon: Icon(web ? Icons.open_in_new : Icons.menu_book_rounded, size: 19),
          label: Text(web ? 'Abrir en la web' : resumeAt == null ? 'Leer ahora' : 'Continuar leyendo'),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: const BorderSide(color: Colors.white30),
          ),
          onPressed: widget.favorite,
          icon: Icon(
            widget.saved ? Icons.bookmark : Icons.bookmark_border,
            size: 19,
          ),
          label: Text(widget.saved ? 'En mi biblioteca' : 'Guardar'),
        ),
        widget.tracking,
      ],
    );
    return Theme(data: theme, child: Material(
      color: base,
      child: LayoutBuilder(
        builder: (context, box) {
          final mobile = box.maxWidth < 680;
          final inset = mobile
              ? 16.0
              : ((box.maxWidth - 1240) / 2).clamp(32.0, 300.0);
          final coverWidth = mobile
              ? (box.maxWidth * .28).clamp(74.0, 128.0)
              : 185.0;
          final cover = Container(
            width: coverWidth,
            height: coverWidth * 1.45,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white24),
              boxShadow: const [
                BoxShadow(
                  color: Colors.black45,
                  blurRadius: 22,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            child: Cover(
              alt: detail.title,
              url: poster,
              headers: preferred == null ? detail.headers : null,
              thumbnail: preferred != null,
              onThumbnailDecoded: sampleArtwork,
              paletteRequest: paletteRevision,
              thumbnailFallback: Cover(
                alt: detail.title, url: detail.cover, headers: detail.headers,
                onThumbnailDecoded: sampleArtwork,
              ),
              fit: BoxFit.contain,
            ),
          );
          final summary = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                meta,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 13,
                  height: 1.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              SelectableText(
                detail.title,
                style: TextStyle(
                  fontSize: mobile ? 23 : 36,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.7,
                  height: 1.13,
                  color: Colors.white,
                ),
              ),
              if (!mobile) ...[const SizedBox(height: 22), actions],
            ],
          );
          final languages = groups.any(languageGroup);
          final indices = List.generate(groups.length, (i) => i);
          if (languages) {
            indices.sort(
              (a, b) => readerLabel(
                groups[a].title,
              ).compareTo(readerLabel(groups[b].title)),
            );
          }
          return CustomScrollView(
            controller: widget.scroll,
            slivers: [
              SliverToBoxAdapter(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topRight,
                            end: Alignment.bottomLeft,
                            colors: [
                              Color.alphaBlend(
                                tint.withValues(alpha: .3),
                                base,
                              ),
                              base,
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (image)
                      Positioned.fill(
                        child: CacheNetWorkImagePic(
                          banner,
                          onArtwork: poster == null ? sampleArtwork : null,
                          headers: PublicCoverRequest.headers(
                            banner,
                            detail.headers,
                          ),
                          fit: BoxFit.cover,
                          fallback: const SizedBox.shrink(),
                        ),
                      ),
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [
                              base.withValues(alpha: .86),
                              base.withValues(alpha: .14),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              base.withValues(alpha: .25),
                              base,
                            ],
                            stops: const [0, .34, 1],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        inset,
                        image ? (mobile ? 102 : 148) : 32,
                        inset,
                        24,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              cover,
                              SizedBox(width: mobile ? 16 : 30),
                              Expanded(child: summary),
                            ],
                          ),
                          if (mobile) ...[const SizedBox(height: 20), actions],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (description.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, inset, 18),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          description,
                          maxLines: expanded ? null : 3,
                          overflow: expanded
                              ? TextOverflow.visible
                              : TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            color: Color(0xffc9cbd8),
                            height: 1.55,
                          ),
                        ),
                        if (description.length > 90 ||
                            description.contains('\n'))
                          TextButton(
                            onPressed: () =>
                                setState(() => expanded = !expanded),
                            child: Text(
                              expanded ? 'Ver menos' : 'Ver sinopsis completa',
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Divider(color: Colors.white12, height: 26),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 18,
                        runSpacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            web ? 'Descarga externa' : 'Capítulos  ·  ${chapters.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 21,
                            ),
                          ),
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            children: [
                              if (groups.isNotEmpty)
                                PopupMenuButton<int>(
                                  enabled: !widget.busy,
                                  tooltip: languages
                                      ? 'Idioma de lectura'
                                      : 'Grupo',
                                  initialValue: selected,
                                  onSelected: widget.select,
                                  itemBuilder: (_) => [
                                    for (final i in indices)
                                      CheckedPopupMenuItem(
                                        value: i,
                                        checked: i == selected,
                                        child: Text(
                                          readerLabel(groups[i].title),
                                        ),
                                      ),
                                  ],
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                      horizontal: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(12),
                                      color: surface,
                                      border: Border.all(color: Colors.white24),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          languages
                                              ? Icons.translate
                                              : Icons
                                                    .collections_bookmark_outlined,
                                          color: tint,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 9),
                                        Flexible(
                                          child: Text(
                                            readerLabel(groups[selected].title),
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                        const Icon(
                                          Icons.expand_more,
                                          color: Colors.white70,
                                          size: 19,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if(!web && chapters.isNotEmpty)
                                IconButton(tooltip:'Ir al capítulo',color:Colors.white,
                                  icon:const Icon(Icons.manage_search),
                                  onPressed:()async{
                                    final i=await pickChapter(context,chapters,resumeAt??-1);
                                    if(mounted && i!=null && widget.group==selected)widget.read(i);
                                  }),
                              IconButton(
                                tooltip: 'Invertir orden',
                                color: Colors.white70,
                                onPressed: () =>
                                    setState(() => descending = !descending),
                                icon: Icon(
                                  descending ? Icons.north : Icons.south,
                                ),
                              ),
                              IconButton(
                                tooltip: compact
                                    ? 'Ver cuadrícula'
                                    : 'Ver lista',
                                color: Colors.white70,
                                onPressed: () =>
                                    setState(() => compact = !compact),
                                icon: Icon(
                                  compact
                                      ? Icons.grid_view_rounded
                                      : Icons.view_list_rounded,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (widget.busy)
                        const LinearProgressIndicator()
                      else if (widget.failed)
                        TextButton(
                          onPressed: () => widget.select(selected),
                          child: const Text(
                            'No se pudieron cargar los capítulos. Reintentar',
                          ),
                        )
                      else if (chapters.isEmpty)
                        const Text(
                          'Sin capítulos disponibles en esta edición.',
                          style: TextStyle(color: Colors.white70),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, inset, 48),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: compact
                        ? box.maxWidth
                        : mobile
                        ? 200
                        : 264,
                    mainAxisExtent:
                        62 *
                        MediaQuery.textScalerOf(context).scale(1).clamp(1, 3),
                    mainAxisSpacing: 9,
                    crossAxisSpacing: 10,
                  ),
                  itemCount: chapters.length,
                  itemBuilder: (context, row) {
                    final i = descending ? chapters.length - 1 - row : row;
                    final ep = chapters[i];
                    final label = ep.name.replaceFirst(
                      RegExp(r'^Chapter\s+', caseSensitive: false),
                      'Capítulo ',
                    );
                    final active = i == resumeAt;
                    return Tooltip(
                      message: [
                        label,
                        if(ReaderPlan.owners[ep]!=null) ReaderPlan.owners[ep]!.name,
                        if (ep.title != null && ep.title != label) ep.title!,
                      ].join(' · '),
                      child: Material(
                        color: active
                            ? Color.alphaBlend(
                                tint.withValues(alpha: .15),
                                surface,
                              )
                            : surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: active ? tint : Colors.white10,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => widget.read(i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      if (ep.title != null &&
                                          ep.title != ep.name)
                                        Text(
                                          ep.title!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white60,
                                            fontSize: 12,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  active ? Icons.bookmark : Icons.chevron_right,
                                  size: 18,
                                  color: active ? tint : Colors.white38,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    ));
  }
}
