import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'forum_actions.dart';
import 'welcome.dart';

Future<void> showForum(
  BuildContext context, {
  EriLink? link,
  bool? spanish,
}) async {
  final c = Community.shared;
  final es = spanish ?? Localizations.localeOf(context).languageCode == 'es';
  await c.waitForIdentity();
  if (!context.mounted) return;
  final target = await showDialog<ScenePlaybackDestination?>(
    context: context,
    builder: (_) => CommunityForum(community: c, es: es, link: link),
  );
  if (target == null || !context.mounted) return;
  await DetailPage.open(
    context,
    package: target.package,
    url: target.url,
    scene: target.intent.episode == null ? null : target.intent,
  );
}

enum _Section { discussion, rankings, reports }

typedef _View = ({EriLink? link, int? parent, _Section section});

class CommunityForum extends StatefulWidget {
  const CommunityForum({
    super.key,
    required this.community,
    required this.es,
    this.link,
  });
  final Community community;
  final bool es;
  final EriLink? link;
  @override
  State<CommunityForum> createState() => _CommunityForumState();
}

class _CommunityForumState extends State<CommunityForum> {
  Community get c => widget.community;
  String t(String a, String b) => widget.es ? a : b;
  final history = <_View>[];
  _View get view => history.last;
  EriLink? get link => view.link;
  String get topic => link?.topic ?? 'feed';
  bool get feed => link == null && view.section == _Section.discussion;
  bool get reports => view.section == _Section.reports;
  bool get rankings => view.section == _Section.rankings;
  bool get title => link?.kind == EriDestination.anime;
  Json? data;
  List<Json> rows = [];
  bool busy = false;
  String? error, owner;
  int generation = 0;
  final scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    history.add((
      link: widget.link,
      parent: null,
      section: _Section.discussion,
    ));
    owner = c.code;
    c.addListener(_identity);
    _load();
  }

  @override
  void dispose() {
    c.removeListener(_identity);
    scroll.dispose();
    super.dispose();
  }

  void _identity() {
    if (owner == c.code) return;
    owner = c.code;
    history.removeRange(1, history.length);
    _load();
  }

  void _go({
    EriLink? link,
    int? parent,
    _Section section = _Section.discussion,
  }) {
    if (history.length >= 32) history.removeAt(1);
    history.add((link: link, parent: parent, section: section));
    _load();
  }

  void _back() {
    if (history.length == 1) {
      Navigator.pop(context);
      return;
    }
    history.removeLast();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    final token = ++generation;
    if (!more && scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      if (!more) {
        data = null;
        rows = [];
      }
      busy = c.linked;
      error = null;
    });
    if (!c.linked) return;
    try {
      final result = await c.forum(
        reports
            ? 'reports'
            : rankings
            ? 'rankings'
            : 'discuss',
        {
          if (!reports && !rankings) 'topic': topic,
          if (view.parent != null) 'parent': view.parent,
          if (more) 'before': rows.last['id'],
        },
      );
      if (!mounted || token != generation) return;
      final page = (result['entries'] as List?)?.cast<Json>() ?? const <Json>[];
      setState(() {
        data = result;
        rows = [...rows, ...page];
      });
    } catch (e) {
      if (mounted && token == generation)
        setState(() => error = forumError(e, widget.es));
    } finally {
      if (mounted && token == generation) setState(() => busy = false);
    }
  }

  Future<void> _change(String action, Json args) async {
    final token = generation;
    if (action == 'withdraw' || action == 'report') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            action == 'withdraw'
                ? t('¿Eliminar este contenido?', 'Delete this content?')
                : t('¿Reportar este contenido?', 'Report this content?'),
          ),
          content: Text(
            action == 'withdraw'
                ? t(
                    'El texto y la imagen se eliminarán de forma permanente.',
                    'Text and images will be permanently deleted.',
                  )
                : t(
                    'Se ocultará para ti y pasará a revisión.',
                    'It will be hidden for you and sent for review.',
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('Cancelar', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('Confirmar', 'Confirm')),
            ),
          ],
        ),
      );
      if (!mounted || confirm != true || token != generation) return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await c.forum(action, args);
      if (!mounted || token != generation) return;
      if ((action == 'withdraw' || action == 'report') &&
          (args['id'] == data?['post']?['id'] || args['id'] == view.parent)) {
        _back();
      } else {
        await _load();
      }
    } catch (e) {
      if (mounted && token == generation)
        setState(() {
          error = forumError(e, widget.es);
          busy = false;
        });
    }
  }

  Future<void> _compose() async {
    final token = generation;
    final sent = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ForumComposer(
        community: c,
        es: widget.es,
        topic: topic,
        parent: view.parent,
      ),
    );
    if (sent == true && mounted && token == generation) await _load();
  }

  Future<void> _openTitle() async {
    final token = generation;
    final anime = link!;
    bool current() =>
        mounted &&
        token == generation &&
        ModalRoute.of(context)?.isCurrent == true;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      // Only the user's installed sources can resolve a destination. An
      // external URL never selects a package, opens a stream or carries auth.
      final target = await AnimeScenePlayback.resolve(
        SceneMatch(
          anilistId: anime.animeId!,
          title: anime.value,
          romaji: anime.value,
          episode: anime.episode?.toString(),
          from: 0,
          to: 0,
          similarity: 1,
        ),
        current: current,
      );
      if (!mounted || !current()) return;
      if (target != null) {
        Navigator.pop(context, target);
        return;
      }
    } catch (_) {
      /* Offer a normal catalogue search below. */
    }
    if (!mounted || !current()) return;
    setState(() {
      busy = false;
      error = t(
        'No se encontró una fuente compatible.',
        'No matching source found.',
      );
    });
  }

  Widget _stars(Json rating) {
    final mine = rating['mine'] as int? ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t('Valoración pública', 'Public rating'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          '${rating['average'] ?? '—'} / 5   ·   ${rating['votes']} ${t('votos', 'votes')}',
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                tooltip: t('Dar $i de 5', 'Rate $i out of 5'),
                color: Theme.of(context).colorScheme.primary,
                onPressed: busy ? null : () => _rate(i),
                icon: Icon(
                  i <= mine ? Icons.star_rounded : Icons.star_outline_rounded,
                ),
              ),
            if (mine > 0)
              TextButton(
                onPressed: busy ? null : () => _rate(0),
                child: Text(t('Quitar mi voto', 'Remove vote')),
              ),
          ],
        ),
      ],
    );
  }

  void _rate(int n) => _change('rate', {
    'anime': link!.animeId,
    'title': link!.value,
    'stars': n,
  });

  Widget _board(String key, String label) {
    final items = (data?[key] as List?)?.cast<Json>() ?? const <Json>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(label, style: Theme.of(context).textTheme.titleMedium),
        ),
        if (items.isEmpty) Text(t('Todavía faltan votos.', 'No ratings yet.')),
        for (final row in items)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(child: Text('${row['average']}')),
            title: Text(row['title'] as String),
            subtitle: Text(
              key == 'trending'
                  ? t(
                      "${row['recent']} votos esta semana",
                      "${row['recent']} votes this week",
                    )
                  : t("${row['votes']} votos", "${row['votes']} votes"),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final item = EriLink.title(
                row['anime'] as int,
                row['title'] as String,
              );
              if (item != null) _go(link: item);
            },
          ),
      ],
    );
  }

  Widget _entry(Json row, {bool heading = false}) {
    final id = row['id'] as int;
    final post = row['topic'] == 'feed'
        ? EriLink(EriDestination.post, '$id')
        : null;
    final removed = row['name'] == null;
    final mine = row['mine'] == true;
    final mod = data?['moderator'] == true;
    final date = DateTime.tryParse(row['created'] as String? ?? '')?.toLocal();
    final material = MaterialLocalizations.of(context);
    final picture = row['image'] as String?;
    final embedded = EriLink.parse(row['text'] as String);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    removed
                        ? t('Comentario eliminado', 'Deleted comment')
                        : '${row['name']}${mine ? t(' · Tú', ' · You') : ''}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (date != null)
                  Text(
                    material.formatShortDate(date),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                if (!removed)
                  PopupMenuButton<String>(
                    enabled: !busy,
                    onSelected: (action) => _change(action, {'id': id}),
                    itemBuilder: (_) => [
                      if (reports)
                        PopupMenuItem(
                          value: 'resolve',
                          child: Text(t('Descartar reporte', 'Dismiss report')),
                        ),
                      if (!mine && !reports && !mod)
                        PopupMenuItem(
                          value: 'report',
                          child: Text(
                            t('Reportar y ocultar', 'Report and hide'),
                          ),
                        ),
                      if (mine || mod)
                        PopupMenuItem(
                          value: 'withdraw',
                          child: Text(t('Eliminar', 'Delete')),
                        ),
                    ],
                  ),
              ],
            ),
            if (!removed) SelectableText(row['text'] as String),
            if (embedded != null && embedded.content)
              TextButton.icon(
                onPressed: () => _go(link: embedded),
                icon: const Icon(Icons.link),
                label: Text(t('Abrir enlace', 'Open link')),
              ),
            if (picture != null)
              Image.memory(
                base64Decode(picture),
                height: 256,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.broken_image_outlined),
              ),
            if (!heading)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (!reports || post != null)
                    TextButton.icon(
                      icon: Icon(
                        row['media'] == true
                            ? Icons.image_outlined
                            : Icons.forum_outlined,
                        size: 18,
                      ),
                      onPressed: busy
                          ? null
                          : () => post != null
                                ? _go(link: post)
                                : _go(link: link, parent: id),
                      label: Text(
                        post != null
                            ? t(
                                "Abrir debate · ${row['replies']}",
                                "Open discussion · ${row['replies']}",
                              )
                            : t(
                                "Respuestas · ${row['replies']}",
                                "Replies · ${row['replies']}",
                              ),
                      ),
                    ),
                  if (post != null)
                    IconButton(
                      tooltip: t('Compartir publicación', 'Share post'),
                      icon: const Icon(Icons.share_outlined),
                      onPressed: () =>
                          shareCommunityLink(context, c, post, widget.es),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = reports
        ? t('Reportes', 'Reports')
        : rankings
        ? t('Tendencias', 'Trending')
        : feed
        ? t('Comunidad', 'Community')
        : title
        ? link!.value
        : t('Publicación', 'Post');
    final canWrite =
        data != null &&
        !reports &&
        !rankings &&
        (view.parent == null || data!['parent']?['name'] != null);
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 640,
        height: 720,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 8),
              child: Row(
                children: [
                  if (history.length > 1) BackButton(onPressed: _back),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (link != null)
                    IconButton(
                      tooltip: t('Compartir', 'Share'),
                      icon: const Icon(Icons.share_outlined),
                      onPressed: () =>
                          shareCommunityLink(context, c, link!, widget.es),
                    ),
                  if (c.linked)
                    IconButton(
                      tooltip: t('Actualizar', 'Refresh'),
                      onPressed: busy ? null : () => _load(),
                      icon: const Icon(Icons.refresh),
                    ),
                  CloseButton(onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            if (busy)
              const LinearProgressIndicator()
            else
              const Divider(height: 1),
            Expanded(
              child: ListView(
                controller: scroll,
                padding: const EdgeInsets.all(16),
                children: [
                  if (title && view.parent == null) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: busy ? null : _openTitle,
                          icon: Icon(
                            link!.episode == null
                                ? Icons.movie_outlined
                                : Icons.play_arrow,
                          ),
                          label: Text(
                            link!.episode == null
                                ? t('Abrir ficha', 'Open details')
                                : t(
                                    'Ver episodio ${link!.episode}',
                                    'Watch episode ${link!.episode}',
                                  ),
                          ),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () {
                                  final anime = link!;
                                  Navigator.pop(context);
                                  SearchPage.openWork(
                                    anime.value,
                                    type: ExtensionType.bangumi,
                                    mediaId: anime.animeId,
                                  );
                                },
                          child: Text(t('Buscar fuentes', 'Find sources')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (!c.linked) ...[
                    Text(
                      t(
                        'Activa Comunidad para leer, comentar y valorar.',
                        'Enable Community to read, comment and rate.',
                      ),
                    ),
                    TextButton(
                      onPressed: () => welcome(context, es: widget.es),
                      child: Text(t('Entrar en Comunidad', 'Join Community')),
                    ),
                  ],
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (data != null) ...[
                    if (feed)
                      Wrap(
                        spacing: 8,
                        children: [
                          ActionChip(
                            avatar: const Icon(Icons.trending_up, size: 18),
                            label: Text(
                              t(
                                'Tendencias y recomendaciones',
                                'Trending and recommended',
                              ),
                            ),
                            onPressed: () => _go(section: _Section.rankings),
                          ),
                          if (data!['moderator'] == true)
                            ActionChip(
                              label: Text(t('Reportes', 'Reports')),
                              onPressed: () => _go(section: _Section.reports),
                            ),
                        ],
                      ),
                    if (rankings) ...[
                      _board(
                        'trending',
                        t(
                          'Tendencias · últimos 7 días',
                          'Trending · last 7 days',
                        ),
                      ),
                      _board(
                        'recommended',
                        t('Recomendaciones de la comunidad', 'Community picks'),
                      ),
                    ] else ...[
                      if (data?['rating'] case final Json rating)
                        _stars(rating),
                      if (view.parent == null && data?['post'] is Json)
                        _entry(data!['post'] as Json, heading: true),
                      if (data?['parent'] case final Json parent)
                        _entry(parent, heading: true),
                      const SizedBox(height: 12),
                      if (rows.isEmpty)
                        Center(
                          child: Text(
                            reports
                                ? t(
                                    'Sin reportes pendientes.',
                                    'No open reports.',
                                  )
                                : feed
                                ? t(
                                    'Abre el primer debate.',
                                    'Start the first discussion.',
                                  )
                                : t(
                                    'Todavía no hay comentarios.',
                                    'No comments yet.',
                                  ),
                          ),
                        ),
                      for (final row in rows) _entry(row),
                      if (data?['more'] == true)
                        TextButton(
                          onPressed: busy ? null : () => _load(more: true),
                          child: Text(t('Ver más', 'Load more')),
                        ),
                    ],
                  ],
                ],
              ),
            ),
            if (canWrite)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: busy ? null : _compose,
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(
                      feed
                          ? t('Nueva publicación', 'New post')
                          : view.parent == null
                          ? t('Comentar', 'Comment')
                          : t('Responder', 'Reply'),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
