import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/news_extension.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';

class NewsPage extends StatefulWidget {
  const NewsPage({super.key});
  @override
  State<NewsPage> createState() => _NewsPageState();
}

class _NewsPageState extends State<NewsPage> {
  final client = Dio(BaseOptions(connectTimeout: const Duration(seconds: 9),
      receiveTimeout: const Duration(seconds: 12)));
  final scroll = ScrollController();
  final cancel = CancelToken();
  List<NewsFeed>? feeds;
  NewsFeed? selected;
  String filter = '';
  String t(String es, String en) =>
      Localizations.localeOf(context).languageCode == 'es' ? es : en;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final installed = await NewsExtension.installed();
      if (!mounted) return;
      setState(() => feeds = installed.map(NewsFeed.new).toList());
      for (final feed in feeds!) {
        unawaited(_load(feed));
      }
    } catch (_) {
      if (mounted) setState(() => feeds = []);
    }
  }

  Future<void> _load(NewsFeed feed, {bool refresh = false}) async {
    if (feed.loading) return;
    final future = feed.advance((page) => feed.source.fetch(client, page, cancel),
        refresh: refresh);
    setState(() {});
    await future;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    cancel.cancel();
    client.close(force: true);
    scroll.dispose();
    super.dispose();
  }

  Future<void> _open(Uri url) async {
    if (!await ExternalBrowserService.open(url) && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(t('No se pudo abrir la noticia.', 'Could not open article.'))));
    }
  }

  void _select(NewsFeed? feed) {
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() => selected = feed);
  }

  Widget _card(NewsStory story) {
    final color = Theme.of(context).colorScheme;
    final fallback = ColoredBox(color: color.surfaceContainerHigh,
      child: Center(child: Icon(Icons.newspaper, size: 44, color: color.primary)));
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(story.url),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: story.image == null ? fallback :
            CacheNetWorkImagePic(story.image.toString(), fallback: fallback, placeholder: fallback)),
          Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8), child: Row(children: [
            Expanded(child: Text(story.source.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w700, color: color.primary))),
            if (story.date != null)
              Text(MaterialLocalizations.of(context).formatShortDate(story.date!.toLocal())),
            const SizedBox(width: 8),
            Icon(Icons.open_in_new, size: 16, semanticLabel: t('Abrir en navegador','Open in browser')),
          ])),
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(story.title, maxLines: 3, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16, height: 1.3))),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = feeds;
    if (all == null) return const Center(child: CircularProgressIndicator());
    if (all.isEmpty) return Center(child: TextButton(onPressed: _start,
      child: Text(t('Recargar extensiones de noticias', 'Reload news extensions'))));
    final shown = all.where((f) => selected == null || f == selected).toList();
    final items = <NewsStory>[];
    // Alternate providers in publisher order, even when dates are absent.
    final queues = shown.map((f) => f.items.iterator).toList();
    while (queues.isNotEmpty) {
      for (final it in queues.toList()) {
        if (!it.moveNext()) {
          queues.remove(it);
        } else if (it.current.title.toLowerCase().contains(filter)) {
          items.add(it.current);
        }
      }
    }
    final busy = shown.any((f) => f.loading);
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return Material(type: MaterialType.transparency, child: CustomScrollView(
      controller: scroll,
      slivers: [
        SliverPadding(padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          sliver: SliverToBoxAdapter(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: SectionHeading(t('Noticias', 'News'))),
              IconButton(tooltip: t('Actualizar', 'Refresh'), icon: const Icon(Icons.refresh),
                onPressed: busy ? null : () {
                  for (final f in shown) {
                    unawaited(_load(f, refresh: true));
                  }
                }),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              ChoiceChip(label: Text(t('Todas', 'All')), selected: selected == null,
                onSelected: (_) => _select(null)),
              for (final f in all)
                ChoiceChip(label: Text(f.source.name),
                  avatar: SourceIcon(f.source.name, f.source.resolve(f.source.icon, image: true)?.toString(), size: 20),
                  selected: selected == f, onSelected: (_) => _select(f)),
              SizedBox(width: 260, child: TextField(
                onChanged: (v) => setState(() => filter = v.trim().toLowerCase()),
                decoration: InputDecoration(isDense: true,
                  hintText: t('Filtrar titulares', 'Filter headlines'),
                  prefixIcon: const Icon(Icons.search), border: const OutlineInputBorder()),
              )),
            ]),
            if (busy) const Padding(padding: EdgeInsets.only(top: 14), child: LinearProgressIndicator()),
            for (final f in shown.where((f) => f.failed))
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(f.source.name + t(' no respondió.', ' is unavailable.')),
                TextButton(onPressed: () => _load(f), child: Text(t('Reintentar', 'Retry'))),
                TextButton(onPressed: () => _open(f.source.home),
                    child: Text(t('Abrir sitio', 'Visit site'))),
              ]),
            if (items.isEmpty && !busy && shown.any((f) => !f.failed))
              Text(t('Sin coincidencias en los titulares cargados.', 'No matching headlines loaded.')),
          ]))),
        SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 24),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420, mainAxisExtent: 194 + 104 * scale,
              mainAxisSpacing: 16, crossAxisSpacing: 16),
            itemCount: items.length, itemBuilder: (_, i) => _card(items[i]))),
        SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(20),
          child: Wrap(alignment: WrapAlignment.center, spacing: 12, runSpacing: 8, children: [
            for (final f in shown.where((f) => f.hasNext && !f.failed))
              OutlinedButton.icon(onPressed: f.loading ? null : () => _load(f),
                icon: const Icon(Icons.expand_more), label: Text(t('Más de ', 'More from ') + f.source.name)),
          ]))),
      ],
    ));
  }
}
