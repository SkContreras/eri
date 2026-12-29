import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/news_extension.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/community/wall.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/community/forum.dart';
import 'package:jiruhub/views/community/forum_actions.dart';
import 'package:jiruhub/views/community/welcome.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';

/// One feed with independent cursors for the public forum and each publisher.
class NewsPage extends StatefulWidget {
  const NewsPage({super.key, this.community, this.sources, this.fetch, this.bannerBuilder, this.clock});
  final DateTime Function()? clock;
  final Community? community;
  final Widget Function(Uri)? bannerBuilder;
  final List<NewsExtension>? sources;
  final Future<NewsBatch> Function(NewsExtension, int)? fetch;
  @override
  State<NewsPage> createState() => _NewsPageState();
}

class _NewsPageState extends State<NewsPage> with WidgetsBindingObserver {
  static const _interval = Duration(minutes: 15);
  static const _returnAge = Duration(minutes: 5);
  Timer? _timer;
  bool _visible = false, _foreground = true;
  DateTime get _now => widget.clock?.call() ?? DateTime.now();
  late final c = widget.community ?? Community.shared;
  final client = Dio(BaseOptions(connectTimeout: const Duration(seconds: 9),
      receiveTimeout: const Duration(seconds: 12)));
  final scroll = ScrollController();
  final search = TextEditingController();
  final tokens = <NewsFeed, CancelToken>{};
  final posts = <int, WallPost>{};
  List<NewsFeed> feeds = [];
  late WallPrefs prefs;
  NewsExtension? only;
  WallFilter filter = WallFilter.all;
  int generation = 0;
  bool ready = false, reading = false, more = false, forumFailed = false;
  bool? supportsAuthors;
  String _friends = '';
  bool _reloadFriends = false;
  String get _friendList => (c.friends.map((row) => row['code'])
      .whereType<String>().toList()..sort()).join(',');
  bool get es => Localizations.localeOf(context).languageCode == 'es';
  String t(String a, String b) => es ? a : b;
  ColorScheme get colors => Theme.of(context).colorScheme;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    prefs = WallPrefs(c.code);
    c.addListener(_identity);
    scroll.addListener(_nearEnd);
    _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // RetainedTabs keeps the widget mounted but mutes its TickerMode.
    _visible = TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);
    _syncRefresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncRefresh();
  }

  void _syncRefresh() {
    if (!_visible || !_foreground) {
      _timer?.cancel();
      _timer = null;
    } else if (_timer == null) {
      _timer = Timer.periodic(_interval, (_) => _refreshDue());
      _refreshDue();
    }
  }

  void _refreshDue() {
    if (!mounted || !ready || !_visible || !_foreground) return;
    final now = _now;
    for (final f in visibleSources) {
      final last = f.lastAttempt;
      if (last == null || now.isBefore(last) || now.difference(last) >= _returnAge) {
        unawaited(_load(f, refresh: last != null, automatic: true));
      }
    }
  }

  void _identity() {
    if (c.code == prefs.owner) {
      final friends = _friendList;
      if (_friends == friends) return;
      _friends = friends;
      if (!ready || !c.linked) return;
      // Only membership changes require a refresh. Ignore presence, unread
      // counts and ordering changes. Coalesce changes during an active read.
      if (reading) {
        _reloadFriends = true;
      } else {
        unawaited(_social());
      }
      return;
    }
    prefs = WallPrefs(c.code);
    search.clear();
    _start();
  }

  Future<void> _start() async {
    final token = ++generation;
    _friends = _friendList;
    _reloadFriends = false;
    for (final request in tokens.values) { request.cancel(); }
    tokens.clear();
    setState(() {
      posts.clear();
      feeds = [];
      filter = WallFilter.all;
      only = null;
      ready = false;
      reading = more = forumFailed = false;
      supportsAuthors = null;
    });
    List<NewsExtension> sources;
    try {
      sources = widget.sources ?? await NewsExtension.installed();
    } catch (_) {
      sources = [];
    }
    if (!mounted || generation != token) return;
    final next = WallPrefs(c.code);
    try {
      next.restore(JiruHubStorage.settings.get(next.key), sources);
    } catch (_) { /* An unavailable local preference never blocks the feed. */ }
    setState(() {
      prefs = next;
      feeds = sources.map(NewsFeed.new).toList();
      ready = true;
    });
    _refreshDue();
    if (c.linked) unawaited(_social());
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save() async {
    final current = prefs;
    try {
      await JiruHubStorage.settings.put(current.key, current.toJson());
    } catch (_) {
      if (mounted && current == prefs) {
        _notice(t('No se pudo guardar en este dispositivo.', 'Could not save on this device.'));
      }
    }
  }

  Future<void> _social({bool next = false}) async {
    if (!c.linked || reading || (next && (!more || posts.isEmpty))) return;
    final token = generation;
    setState(() { reading = true; forumFailed = false; });
    try {
      final result = await c.forum('discuss', {
        'topic': 'feed', if (next) 'before': posts.keys.last,
      });
      if (!mounted || generation != token) return;
      final page = (result['entries'] as List).whereType<Json>()
          .where(WallPost.valid).map(WallPost.new).toList();
      setState(() {
        if (!next) posts.clear();
        final before = posts.length;
        for (final p in page) { posts[p.id] = p; }
        more = result['more'] == true && posts.length > before;
        supportsAuthors = result['feedVersion'] == 2 || page.any((p) => p.authorKey != null);
      });
    } catch (_) {
      if (mounted && generation == token) setState(() => forumFailed = true);
    } finally {
      if (mounted && generation == token) {
        setState(() => reading = false);
        if (_reloadFriends) {
          _reloadFriends = false;
          unawaited(_social());
        }
      }
    }
  }

  bool get _holdPosition => !_visible || !_foreground || search.text.isNotEmpty ||
      (scroll.hasClients && scroll.offset > 0);

  Future<void> _load(NewsFeed f, {bool refresh = false, bool automatic = false}) async {
    if (f.loading || !prefs.enabled(f.source) || !feeds.contains(f)) return;
    final token = tokens[f] = CancelToken();
    final result = f.advance((n) => widget.fetch?.call(f.source, n) ??
        f.source.fetch(client, n, token), refresh: refresh, clock: widget.clock,
        defer: automatic ? () => _holdPosition : null);
    setState(() {});
    await result;
    tokens.remove(f);
    if (mounted && feeds.contains(f)) {
      setState(() {
        if (refresh && !f.failed && !_holdPosition) prefs.resumeOrder();
      });
    }
  }

  Iterable<NewsFeed> get visibleSources => feeds.where((f) =>
      prefs.enabled(f.source) && (only == null || only == f.source) &&
      (filter == WallFilter.all || filter == WallFilter.news));
  bool get social => c.linked && filter != WallFilter.news && only == null;
  bool get busy => (social && reading) || visibleSources.any((f) => f.loading);
  bool get hasMore => (social && more && !forumFailed) ||
      visibleSources.any((f) => f.hasNext && !f.failed);

  void _nearEnd() {
    if (_visible && _foreground && scroll.hasClients && scroll.position.extentAfter < 220 &&
        scroll.position.pixels > 0 && search.text.isEmpty && !busy && hasMore) {
      _advance();
    }
  }

  void _advance({bool refresh = false}) {
    if (refresh) _acceptUpdates();
    if (social && (refresh || more && !forumFailed)) {
      unawaited(_social(next: !refresh));
    }
    for (final f in visibleSources.where((f) => refresh || f.hasNext && !f.failed)) {
      unawaited(_load(f, refresh: refresh));
    }
  }

  void _acceptUpdates() {
    setState(() {
      prefs.resumeOrder();
      for (final feed in visibleSources) { feed.acceptUpdates(); }
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void _select(WallFilter next, [NewsExtension? source]) {
    setState(() { filter = next; only = source; });
    _acceptUpdates();
    _refreshDue();
  }

  void _toggle(NewsFeed f) {
    if (!feeds.contains(f)) return;
    setState(() {
      final host = f.source.home.host;
      if (!prefs.disabled.remove(host)) {
        prefs.disabled.add(host);
        tokens.remove(f)?.cancel();
        feeds[feeds.indexOf(f)] = NewsFeed(f.source);
        if (only == f.source) only = null;
      } else {
        unawaited(_load(f));
      }
    });
    unawaited(_save());
  }

  Future<void> _compose() async {
    if (!c.linked) { await welcome(context, es: es); return; }
    final owner = c.code;
    final sent = await showDialog<bool>(context: context, barrierDismissible: false,
        builder: (_) => ForumComposer(community: c, es: es, topic: 'feed'));
    if (!mounted || owner != c.code || sent != true) return;
    search.clear();
    _select(WallFilter.all);
    await _social();
  }

  Future<void> _thread([EriLink? link]) async {
    final owner = c.code;
    await showForum(context, link: link, spanish: es);
    if (mounted && c.linked && c.code == owner) await _social();
  }

  void _mark(NewsStory s, {bool read = true}) {
    if (prefs.hasRead(s) == read) return;
    setState(() {
      prefs.holdOrder();
      prefs.markRead(s, read: read);
    });
    unawaited(_save());
  }

  Future<void> _original(NewsStory s) async {
    final owner = prefs;
    final opened = await ExternalBrowserService.open(s.url);
    if (!mounted || owner != prefs) return;
    if (opened) {
      _mark(s);
    } else {
      _notice(t('No se pudo abrir el enlace.', 'Could not open link.'));
    }
  }

  Future<void> _copy(NewsStory s) async {
    try {
      await Clipboard.setData(ClipboardData(text: s.url.toString()));
      if (mounted) _notice(t('Enlace copiado para compartir.', 'Link copied for sharing.'));
    } catch (_) {
      if (mounted) _notice(t('No se pudo copiar el enlace.', 'Could not copy link.'));
    }
  }

  Future<void> _reader(NewsStory s) async {
    final owner = prefs;
    final cancel = CancelToken();
    final request = s.source.read(client, s.url, cancel)
        .onError((Object _, StackTrace _) => const <String>[])
        .then((paragraphs) {
          if (mounted && owner == prefs && !cancel.isCancelled && paragraphs.isNotEmpty) {
            _mark(s);
          }
          return paragraphs;
        });
    try {
      await showDialog<void>(context: context, builder: (ctx) => Dialog(
        child: SizedBox(width: 700, child: Column(children: [
          ListTile(title: Text(s.source.name), trailing: const CloseButton()),
          const Divider(height: 1),
          Expanded(child: SingleChildScrollView(padding: const EdgeInsets.all(22),
            child: SelectionArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.title, style: Theme.of(ctx).textTheme.headlineSmall),
              const SizedBox(height: 16),
              FutureBuilder<List<String>>(future: request, builder: (_, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
                final paragraphs = snapshot.data ?? const [];
                if (paragraphs.isEmpty) return Text(t(
                    'El medio no ofrece texto legible aquí. Abre la fuente original.',
                    'No readable text available here. Open the original article.'));
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final paragraph in paragraphs)
                    Padding(padding: const EdgeInsets.only(bottom: 16),
                      child: Text(paragraph, style: const TextStyle(fontSize: 16, height: 1.65))),
                ]);
              }),
            ])))),
          SafeArea(top: false, child: Padding(padding: const EdgeInsets.all(12),
            child: _action(Icons.open_in_new, t('Fuente original', 'Original article'), () => _original(s)))),
        ])),
      ));
    } finally { cancel.cancel(); }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_identity);
    for (final token in tokens.values) { token.cancel(); }
    client.close(force: true);
    scroll.dispose();
    search.dispose();
    super.dispose();
  }

  String _time(DateTime? when, {bool dayOnly = false}) {
    if (when == null) return '';
    final delta = _now.difference(when);
    if (dayOnly || delta.isNegative || delta.inHours >= 24) {
      return MaterialLocalizations.of(context).formatShortDate(when.toLocal());
    }
    if (delta.inMinutes == 0) return t('Ahora', 'Now');
    final n = delta.inHours > 0 ? delta.inHours : delta.inMinutes;
    final unit = delta.inHours > 0 ? 'h' : 'min';
    return es ? 'Hace $n $unit' : '$n $unit ago';
  }

  Widget _panel(Widget child, {EdgeInsets padding = const EdgeInsets.all(18)}) => Container(
    margin: const EdgeInsets.only(bottom: 16),
    decoration: BoxDecoration(
      color: colors.surfaceContainer.withValues(alpha: .78),
      border: Border.all(color: colors.outlineVariant.withValues(alpha: .46)),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Material(type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(18), clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child)));

  Widget _action(IconData icon, String label, VoidCallback run, {bool active = false}) =>
      TextButton.icon(onPressed: run,
        style: TextButton.styleFrom(foregroundColor: active ? colors.primary : colors.onSurface,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13)),
        icon: Icon(icon, size: 17), label: Text(label));

  Widget _author(Widget avatar, String name, String detail, Widget? end) => Row(children: [
    avatar, const SizedBox(width: 10),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
      if (detail.isNotEmpty)
        Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
    ])),
    if (end != null) end,
  ]);

  Widget _actions(List<Widget> children) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(alignment: WrapAlignment.spaceBetween, runAlignment: WrapAlignment.center,
      spacing: 4, children: children));

  Widget _story(NewsStory s) {
    final enabled = prefs.enabled(s.source);
    final read = prefs.hasRead(s);
    final saved = prefs.savedNews.containsKey(s.url);
    final image = s.image;
    return _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _author(SourceIcon(s.source.name, s.source.resolve(s.source.icon, image: true)?.toString(),
        size: 36, enabled: enabled), s.source.name,
        [if (read) t('Leída','Read'), s.source.home.host, _time(s.date, dayOnly: s.dayOnly), s.category]
            .where((s) => s.isNotEmpty).join('  ·  '),
        PopupMenuButton<String>(
          onSelected: (v) {
            if (v == 'read') {
              _mark(s, read: !read);
            } else if (v == 'copy') {
              unawaited(_copy(s));
            } else {
              unawaited(_original(s));
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'read', child: Text(read
                ? t('Marcar como no leída', 'Mark as unread') : t('Marcar como leída', 'Mark as read'))),
            PopupMenuItem(value: 'copy', child: Text(t('Copiar enlace', 'Copy link'))),
            PopupMenuItem(value: 'open', child: Text(t('Fuente original', 'Original article'))),
          ],
        )),
      const SizedBox(height: 14),
      InkWell(onTap: () => _reader(s), child: Text(s.title,
        style: TextStyle(fontSize: 19, fontWeight: read ? FontWeight.w500 : FontWeight.w700,
            color: read ? colors.onSurfaceVariant : colors.onSurface, height: 1.26))),
      if (s.summary.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(s.summary,
          maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(color: colors.onSurfaceVariant, height: 1.45))),
      if (image != null && enabled)
        Padding(padding: const EdgeInsets.only(top: 14),
          child: ClipRRect(borderRadius: BorderRadius.circular(12),
            child: AspectRatio(aspectRatio: 2.12, child: InkWell(
              onTap: () => _reader(s), child: widget.bannerBuilder?.call(image) ?? CacheNetWorkImagePic(image.toString(),
              placeholder: ColoredBox(color: colors.surfaceContainerHighest),
              fallback: ColoredBox(color: colors.surfaceContainerHighest,
                child: const Center(child: Icon(Icons.newspaper_rounded, size: 42)))))))),
      _actions([
        _action(saved ? Icons.bookmark : Icons.bookmark_border, saved ? t('Guardada','Saved') : t('Guardar','Save'), () {
          setState(() {
            if (saved) { prefs.savedNews.remove(s.url); } else { prefs.savedNews[s.url] = s; }
          });
          unawaited(_save());
        }, active: saved),
        _action(Icons.menu_book_outlined, t('Leer', 'Read'), () => _reader(s)),
        _action(Icons.share_outlined, t('Compartir', 'Share'), () => _copy(s)),
        _action(Icons.open_in_new, t('Fuente original', 'Original article'), () => _original(s)),
      ]),
    ]), padding: const EdgeInsets.fromLTRB(16, 14, 16, 6));
  }

  Widget _post(WallPost p) {
    final follow = prefs.follows(p), key = p.authorKey;
    final saved = prefs.savedPosts.contains(p.id);
    final link = EriLink(EriDestination.post, p.id.toString());
    return _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _author(CircleAvatar(radius: 18, backgroundColor: colors.primaryContainer,
        child: Text(p.author.characters.take(1).toString().toUpperCase(),
          style: TextStyle(color: colors.onPrimaryContainer))), p.author,
        [if (p.mine) t('Tú','You') else if (p.friend) t('Amigo','Friend') else t('Comunidad','Community'),
          _time(DateTime.tryParse(p.row['created']?.toString() ?? ''))].where((s) => s.isNotEmpty).join('  ·  '),
        p.mine || key == null ? null : TextButton(
          onPressed: () {
            setState(() {
              if (follow) { prefs.following.remove(key); } else { prefs.following[key] = p.author; }
            });
            unawaited(_save());
          },
          child: Text(follow ? t('Siguiendo','Following') : t('Seguir','Follow')))),
      const SizedBox(height: 14),
      SelectableText(p.text, style: const TextStyle(fontSize: 16, height: 1.42)),
      if (p.row['media'] == true)
        Align(alignment: Alignment.centerLeft, child: _action(Icons.image_outlined,
          t('Ver imagen y debate', 'View image and discussion'), () => _thread(link))),
      _actions([
        _action(Icons.chat_bubble_outline, t('Comentarios', 'Comments') + ' · ' +
            (p.row['replies'] ?? 0).toString(), () => _thread(link)),
        _action(saved ? Icons.bookmark : Icons.bookmark_border, saved ? t('Guardada','Saved') : t('Guardar','Save'), () {
          setState(() {
            if (saved) { prefs.savedPosts.remove(p.id); } else { prefs.savedPosts.add(p.id); }
          });
          unawaited(_save());
        }, active: saved),
        _action(Icons.share_outlined, t('Compartir', 'Share'), () => shareCommunityLink(context, c, link, es)),
      ]),
    ]), padding: const EdgeInsets.fromLTRB(16, 14, 16, 6));
  }

  String _checked(DateTime value) {
    final local = value.toLocal();
    final formats = MaterialLocalizations.of(context);
    final time = formats.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true);
    final day = DateUtils.isSameDay(local, _now.toLocal()) ? '' : '${formats.formatShortDate(local)} · ';
    return '${t('Actualizado', 'Updated')} · $day$time';
  }

  Widget _sourceList([StateSetter? update]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final f in feeds)
        SwitchListTile.adaptive(
          dense: true, contentPadding: EdgeInsets.zero,
          title: Text(f.source.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          subtitle: f.lastSuccess == null ? null : Text(_checked(f.lastSuccess!)),
          secondary: SourceIcon(f.source.name, f.source.resolve(f.source.icon, image: true)?.toString(),
              size: 24, enabled: prefs.enabled(f.source)),
          value: prefs.enabled(f.source),
          onChanged: (_) { _toggle(f); update?.call(() {}); }),
      if (feeds.isEmpty) TextButton(onPressed: _start, child: Text(t('Reintentar', 'Retry'))),
    ]);

  Future<void> _manage() async {
    final owner = prefs;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (_, update) => AlertDialog(
        title: Text(t('Gestionar fuentes', 'Manage sources')),
        content: SizedBox(width: 390, child: SingleChildScrollView(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t('Activa los medios que quieres ver en el muro.', 'Choose which outlets appear in the feed.')),
            _sourceList(update),
            if (owner == prefs && prefs.following.isNotEmpty) ...[
              const Divider(),
              Text(t('Siguiendo en este dispositivo', 'Following on this device')),
              for (final e in prefs.following.entries)
                ListTile(contentPadding: EdgeInsets.zero, title: Text(e.value), trailing: IconButton(
                  tooltip: t('Dejar de seguir', 'Unfollow'), icon: const Icon(Icons.person_remove_outlined),
                  onPressed: () {
                    if (owner != prefs) return;
                    setState(() => prefs.following.remove(e.key));
                    update(() {});
                    unawaited(_save());
                  })),
            ],
          ]))),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(t('Listo','Done')))],
      )));
  }

  Widget _filters() => Wrap(spacing: 8, runSpacing: 6, children: [
    for (final f in WallFilter.values)
      ChoiceChip(showCheckmark: false,
        label: Text(switch (f) {
          WallFilter.all => t('Todo','All'),
          WallFilter.following => t('Siguiendo','Following'),
          WallFilter.friends => t('Amigos','Friends'),
          WallFilter.news => t('Noticias','News'),
          WallFilter.saved => t('Guardados','Saved'),
        }), selected: filter == f && only == null, onSelected: (_) => _select(f)),
    if (visibleSources.isNotEmpty)
      FilterChip(label: Text(t('Priorizar sin leer', 'Unread first')), selected: prefs.unreadFirst,
        onSelected: (on) {
          prefs.unreadFirst = on;
          _acceptUpdates();
          unawaited(_save());
        }),
    for (final feed in feeds.where((f) => prefs.enabled(f.source)))
      ChoiceChip(showCheckmark: false, label: Text(feed.source.name),
        avatar: SourceIcon(feed.source.name, feed.source.resolve(feed.source.icon, image: true)?.toString(), size: 20),
        selected: only == feed.source,
        onSelected: (on) => _select(WallFilter.news, on ? feed.source : null)),
    if (feeds.any((f) => !prefs.enabled(f.source)))
      ActionChip(avatar: const Icon(Icons.add, size: 17),
          label: Text(t('Añadir fuentes', 'Add sources')), onPressed: _manage),
  ]);

  Widget _header(bool wide) {
    DateTime? latest;
    for (final feed in visibleSources) {
      final date = feed.lastSuccess;
      if (date != null && (latest == null || date.isAfter(latest))) latest = date;
    }
    final title = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionHeading(t('Comunidad y noticias','Community and news'), compact: true),
      const SizedBox(height: 4),
      Text(latest != null ? _checked(latest) :
          t('Tu gente y la actualidad del anime y manga.', 'People you follow and the latest in anime and manga.'),
          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13)),
    ]);
    final controls = Row(children: [
      Expanded(child: TextField(controller: search, onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: t('Buscar en el muro','Search the feed'),
          hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
          prefixIcon: const Icon(Icons.search, size: 19),
          isDense: true, filled: true, border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          suffixIcon: search.text.isEmpty ? null : IconButton(icon: const Icon(Icons.close, size: 18),
            onPressed: () => setState(search.clear))))),
      const SizedBox(width: 6),
      if (wide)
        OutlinedButton.icon(onPressed: _manage, icon: const Icon(Icons.tune, size: 17),
            label: Text(t('Gestionar fuentes','Manage sources')))
      else
        IconButton(tooltip: t('Gestionar fuentes','Manage sources'), onPressed: _manage, icon: const Icon(Icons.tune)),
      IconButton(tooltip: t('Actualizar','Refresh'), onPressed: busy ? null : () => _advance(refresh: true),
          icon: const Icon(Icons.refresh)),
    ]);
    return Padding(padding: const EdgeInsets.only(top: 20, bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (wide) Row(children: [Expanded(child: title), const SizedBox(width: 12),
          SizedBox(width: 468, child: controls)])
        else ...[title, const SizedBox(height: 12), controls],
        const SizedBox(height: 14),
        _filters(),
        const SizedBox(height: 14),
        if (busy) const LinearProgressIndicator(minHeight: 2) else const Divider(height: 2),
      ]));
  }

  Widget _socialActions() => _panel(Wrap(spacing: 10, runSpacing: 8, children: [
    FilledButton.tonalIcon(onPressed: c.linked && reading ? null : _compose,
      icon: Icon(c.linked ? Icons.edit_outlined : Icons.person_add_alt, size: 17),
      label: Text(c.linked ? t('Publicar', 'Post') : t('Entrar en Comunidad','Join Community'))),
    if (c.linked)
      TextButton.icon(onPressed: () => _thread(), icon: const Icon(Icons.forum_outlined, size: 18),
        label: Text(t('Debates y tendencias', 'Discussions and trends'))),
  ]), padding: const EdgeInsets.all(10));

  Widget _topicList(List<String> topics) => _panel(Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t('Temas del muro', 'Feed topics'), style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final tag in topics)
          ActionChip(label: Text(tag), onPressed: () {
            search.text = tag;
            _select(WallFilter.all);
          }),
      ]),
    ]));

  Widget _rail(List<String> topics) => ListView(primary: false, children: [
    _panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t('Fuentes de noticias','News sources'), style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      _sourceList(),
      TextButton.icon(onPressed: _manage, icon: const Icon(Icons.tune, size: 18),
          label: Text(t('Gestionar fuentes', 'Manage sources'))),
    ])),
    if (topics.isNotEmpty) _topicList(topics),
    if (c.linked) _panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t('Tu comunidad','Your community'), style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      TextButton.icon(onPressed: () => _select(WallFilter.friends), icon: const Icon(Icons.people_outline),
          label: Text(t('Amigos','Friends') + '  ·  ' + c.friends.length.toString())),
      TextButton.icon(onPressed: () => _select(WallFilter.following), icon: const Icon(Icons.person_add_alt),
          label: Text(t('Siguiendo','Following') + '  ·  ' + prefs.following.length.toString())),
    ])),
  ]);

  Widget _intro(bool wide, List<String> topics, bool empty) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!wide) _header(false),
      if (filter != WallFilter.news) _socialActions(),
      if (!wide && topics.isNotEmpty && filter == WallFilter.all && search.text.isEmpty)
        _topicList(topics),
      if (social && forumFailed)
        _action(Icons.refresh, t('Reintentar publicaciones', 'Retry posts'), () => _social()),
      for (final f in visibleSources.where((f) => f.failed))
        _action(Icons.refresh, t('Reintentar · ', 'Retry · ') + f.source.name, () => _load(f)),
      if (feeds.isEmpty && widget.sources == null)
        _action(Icons.refresh, t('Recargar medios','Reload news sources'), _start),
      if (empty && !busy)
        _panel(Text(search.text.isNotEmpty
          ? t('Sin coincidencias entre los elementos cargados.', 'No matches among loaded items.')
          : switch (filter) {
            WallFilter.following || WallFilter.friends when !c.linked =>
              t('Vincula tu perfil para ver publicaciones.', 'Link your profile to see posts.'),
            WallFilter.following || WallFilter.friends when supportsAuthors == false =>
              t('El servidor aún no distingue autores y amistades.', 'The server does not yet identify authors and friends.'),
            WallFilter.following when prefs.following.isEmpty =>
              t('Pulsa Seguir junto al autor de una publicación.', 'Choose Follow on a post to see it here.'),
            WallFilter.saved => t('Guarda artículos y publicaciones para volver a ellos aquí.', 'Save posts and news to revisit here.'),
            WallFilter.news when visibleSources.isEmpty => t('Activa un medio en Gestionar fuentes.', 'Enable a news source.'),
            _ => t('Aún no hay publicaciones en esta selección.', 'No posts in this selection yet.'),
          })),
      if (filter == WallFilter.saved && search.text.isEmpty)
        for (final id in prefs.savedPosts.where((id) => !posts.containsKey(id)))
          ListTile(title: Text(t('Publicación guardada','Saved post') + ' #$id'),
            onTap: () => _thread(EriLink(EriDestination.post, id.toString())),
            trailing: IconButton(tooltip: t('Quitar de guardados', 'Unsave'), icon: const Icon(Icons.bookmark_remove_outlined),
              onPressed: () {
                setState(() => prefs.savedPosts.remove(id));
                unawaited(_save());
              })),
    ]);

  @override
  Widget build(BuildContext context) {
    if (!ready) return const Center(child: CircularProgressIndicator());
    final all = prefs.mix(posts.values, feeds, WallFilter.all, '', null);
    final topics = prefs.topics(all);
    final items = filter == WallFilter.all && search.text.isEmpty ? all :
        prefs.mix(posts.values, feeds, filter, search.text, only);
    return Material(type: MaterialType.transparency, child: Align(
      alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: LayoutBuilder(builder: (_, box) {
          final wide = box.maxWidth >= 940 && box.maxHeight >= 540 &&
              MediaQuery.textScalerOf(context).scale(14) < 19;
          final list = ListView.builder(
            controller: scroll, itemCount: items.length + 2,
            itemBuilder: (_, i) {
              if (i == 0) return _intro(wide, topics, items.isEmpty &&
                  !(filter == WallFilter.saved && search.text.isEmpty && prefs.savedPosts.isNotEmpty));
              if (i > items.length) return Padding(padding: const EdgeInsets.only(bottom: 34),
                child: Center(child: busy ? const CircularProgressIndicator() : hasMore
                  ? OutlinedButton.icon(onPressed: () => _advance(), icon: const Icon(Icons.expand_more),
                      label: Text(t('Cargar más','Load more'))) : const SizedBox.shrink()));
              final item = items[i - 1];
              return item is NewsStory ? _story(item) : _post(item as WallPost);
            });
          final timeline = Stack(fit: StackFit.expand, children: [
            list,
            if (visibleSources.any((f) => f.hasUpdates))
              Positioned(top: 8, left: 0, right: 0, child: Center(child: FilledButton.icon(
                onPressed: _acceptUpdates, icon: const Icon(Icons.arrow_upward, size: 18),
                label: Text(t('Ver noticias nuevas', 'Show new stories'))))),
          ]);
          return Padding(padding: EdgeInsets.symmetric(horizontal: wide ? 24 : 12),
            child: wide ? Column(children: [
              _header(true),
              Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: timeline), const SizedBox(width: 18), SizedBox(width: 294, child: _rail(topics)),
              ])),
            ]) : timeline);
        }))));
  }
}
