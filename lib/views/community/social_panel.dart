import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'profile_art.dart';
import 'profile_editor.dart';
import 'shared_anime_card.dart';
import 'conversation.dart';

enum SocialPage { me, alerts, inbox, friends, person, edit, chat }

class SocialPanel extends StatefulWidget {
  const SocialPanel({
    super.key,
    required this.community,
    required this.es,
    required this.initial,
    this.target,
  });
  final Community community;
  final bool es;
  final SocialPage initial;
  final String? target;
  @override
  State<SocialPanel> createState() => _SocialPanelState();
}

typedef _Location = ({SocialPage page, Json? data});

class _SocialPanelState extends State<SocialPanel> {
  Community get c => widget.community;
  late final _owner = c.code;
  final _drafts = <String, ChatDraft>{};
  final _lookup = TextEditingController();
  late final List<_Location> _history = [(page: widget.initial, data: null)];
  SocialPage get page => _history.last.page;
  Json get person => _history.last.data!;
  String t(String es, String en) => widget.es ? es : en;
  String? _notice;
  bool _loading = false;
  int _version = 0;
  @override
  void initState() {
    super.initState();
    if (widget.target != null) {
      _lookup.text = widget.target!;
      _profile(widget.target!);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!c.busy) unawaited(c.refresh());
    });
  }

  @override
  void dispose() {
    _lookup.dispose();
    super.dispose();
  }

  void _push(SocialPage next, [Json? data]) {
    setState(() {
      _notice = null;
      _version++;
      _loading = false;
      if (page == SocialPage.person &&
          next == page &&
          person['code'] == data?['code']) {
        _history.last = (page: next, data: data);
        return;
      }
      if (_history.length >= 12) _history.removeAt(1);
      _history.add((page: next, data: data));
    });
  }

  void _back() {
    if (_history.length < 2) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _version++;
      _loading = false;
      _notice = null;
      _history.removeLast();
    });
  }

  Future<void> _profile(String input) async {
    final version = ++_version;
    _loading = false;
    final target = EriLink.friendTarget(input);
    if (target == null) {
      setState(
        () => _notice = t(
          'Escribe un alias o un enlace de perfil válido.',
          'Enter a valid alias or profile link.',
        ),
      );
      return;
    }
    if (target == _owner || c.alias != null && target == '@${c.alias}') {
      _push(SocialPage.me);
      return;
    }
    setState(() {
      _loading = true;
      _notice = null;
    });
    try {
      final result = await c.profile(target);
      if (mounted && version == _version) _push(SocialPage.person, result);
    } catch (e) {
      if (mounted && version == _version) {
        setState(() {
          _loading = false;
          _notice = contactProblem(
            e is SyncFailure ? e.reason : null,
            widget.es,
          );
        });
      }
    }
  }

  Future<void> _share() async {
    if (c.alias == null) {
      _push(SocialPage.edit);
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: c.shareUrl!));
      if (mounted) {
        setState(
          () =>
              _notice = t('Enlace de perfil copiado.', 'Profile link copied.'),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _notice = c.shareUrl);
    }
  }

  Future<void> _act(String action, Json target) async {
    if (c.busy) return;
    if (action == 'remove' &&
        target['kind'] == 'friend' &&
        !await CommunitySettings(es: widget.es).confirm(
          context,
          t('¿Eliminar a ${target['name']}?', 'Remove ${target['name']}?'),
          t(
            'La conversación y las invitaciones entre ambos se eliminarán.',
            'The conversation and invitations between you will be deleted.',
          ),
        )) {
      return;
    }
    if (!mounted || _owner != c.code) return;
    setState(() => _notice = null);
    if (await c.act(action, {
          'target': target['code'],
          if (action == 'remove') 'kind': target['kind'],
          if (action == 'dismiss') 'room': target['room'],
        }) &&
        mounted) {
      setState(
        () => _notice = switch (action) {
          'request' => t('Solicitud enviada.', 'Request sent.'),
          'accept' => t('¡Ya son amigos!', 'You are now friends!'),
          'remove' => t('Contacto retirado.', 'Contact removed.'),
          _ => null,
        },
      );
    }
  }

  String get _title => switch (page) {
    SocialPage.me => t('Mi perfil', 'My profile'),
    SocialPage.alerts => t('Notificaciones', 'Notifications'),
    SocialPage.inbox => t('Mensajes', 'Messages'),
    SocialPage.friends => t('Amigos', 'Friends'),
    SocialPage.person => t('Perfil', 'Profile'),
    SocialPage.edit => t('Editar perfil', 'Edit profile'),
    SocialPage.chat => t('Conversación', 'Conversation'),
  };

  Widget _heading(String name) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 9),
    child: Text(
      name,
      style: Theme.of(
        context,
      ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
  Widget _empty(IconData icon, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 8),
    child: Column(
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary, size: 36),
        const SizedBox(height: 10),
        Text(
          text,
          style: Theme.of(context).textTheme.bodyLarge,
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );

  Widget _tile(
    Json data, {
    String? subtitle,
    bool message = false,
    bool linked = true,
    Widget? actions,
  }) {
    final unread = data['unread'] as int? ?? 0;
    final online = data['online'];
    final alias = data['alias'];
    final status =
        subtitle ??
        [
          if (alias != null) '@$alias',
          if (online is bool)
            online ? t('En línea', 'Online') : t('Sin conexión', 'Offline'),
        ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => message
              ? _push(SocialPage.chat, data)
              : _profile(data['code'] as String),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                Badge(
                  isLabelVisible: online == true,
                  backgroundColor: const Color(0xff67e4bf),
                  alignment: Alignment.bottomRight,
                  smallSize: 10,
                  child: ProfileArt(data),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data['name'] as String,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (status.isNotEmpty)
                        Text(
                          status,
                          style: Theme.of(context).textTheme.bodySmall,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (actions != null)
                  actions
                else if (linked)
                  Badge.count(
                    count: unread,
                    isLabelVisible: unread > 0,
                    child: IconButton(
                      tooltip: t('Enviar mensaje', 'Send a message'),
                      icon: const Icon(Icons.send_outlined, size: 20),
                      onPressed: () => _push(SocialPage.chat, data),
                    ),
                  )
                else
                  const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _request(Json data) => _tile(
    data,
    subtitle: t('Quiere ser tu amigo', 'Sent you a friend request'),
    actions: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: c.busy ? null : () => _act('accept', data),
          tooltip: t('Aceptar', 'Accept'),
          icon: const Icon(
            Icons.check_circle_outline,
            color: Color(0xff73dbc3),
          ),
        ),
        IconButton(
          onPressed: c.busy ? null : () => _act('remove', data),
          tooltip: t('Rechazar', 'Decline'),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );

  final _activityKeys = <String, GlobalKey>{};
  final _peopleKey = GlobalKey();
  bool _scheduled = false;
  void _markVisibleActivity() {
    if (_scheduled || c.busy || c.problem != null || page != SocialPage.alerts)
      return;
    _scheduled = true;
    final displayed = c.contacts;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted ||
          page != SocialPage.alerts ||
          c.code != _owner ||
          !identical(displayed, c.contacts) ||
          c.busy ||
          c.problem != null ||
          ModalRoute.of(context)?.isCurrent != true)
        return;
      final viewport =
          _peopleKey.currentContext?.findRenderObject() as RenderBox?;
      if (viewport == null || !viewport.hasSize) return;
      c.markSeen(
        c.accepted.where((row) {
          final box =
              _activityKeys[row['code']]?.currentContext?.findRenderObject()
                  as RenderBox?;
          if (box == null || !box.attached || !box.hasSize) return false;
          final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
          return top < viewport.size.height && top + box.size.height > 0;
        }),
      );
    });
  }

  Widget _people() {
    final inbox = page == SocialPage.inbox;
    final alerts = page == SocialPage.alerts;
    if (alerts) _markVisibleActivity();
    final sent = c.contacts.where((e) => e['kind'] == 'sent');
    final friends = c.friends.toList();
    if (inbox) {
      friends.sort(
        (a, b) =>
            (b['unread'] as int? ?? 0).compareTo(a['unread'] as int? ?? 0),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (_) {
        _markVisibleActivity();
        return false;
      },
      child: ListView(
        key: _peopleKey,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
        children: [
          if (!alerts && !inbox) ...[
            Text(
              t('Añadir amigo', 'Add a friend'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _lookup,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: _profile,
              decoration: InputDecoration(
                hintText: t(
                  '@alias o enlace de perfil',
                  '@alias or profile link',
                ),
                filled: true,
                prefixIcon: const Icon(Icons.alternate_email_rounded),
                suffixIcon: IconButton(
                  tooltip: t('Buscar perfil', 'Find profile'),
                  onPressed: _loading ? null : () => _profile(_lookup.text),
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _share,
                icon: const Icon(Icons.link),
                label: Text(
                  c.alias == null
                      ? t('Crear mi enlace', 'Create my link')
                      : t('Compartir mi perfil', 'Share my profile'),
                ),
              ),
            ),
          ],
          if (!inbox) ...[
            if (c.invitations.isNotEmpty)
              _heading(t('Invitaciones a salas', 'Room invitations')),
            for (final invite in c.invitations)
              _tile(
                invite,
                subtitle: t(
                  'Te invita a ver anime',
                  'Invited you to watch together',
                ),
                actions: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: t('Unirme', 'Join'),
                      icon: const Icon(Icons.play_circle_fill_rounded),
                      onPressed: () => Navigator.pop(
                        context,
                        EriLink(EriDestination.room, 'ERI2.${invite['room']}'),
                      ),
                    ),
                    IconButton(
                      tooltip: t('Descartar', 'Dismiss'),
                      icon: const Icon(Icons.close),
                      onPressed: c.busy ? null : () => _act('dismiss', invite),
                    ),
                  ],
                ),
              ),
            if (c.requests.isNotEmpty) _heading(t('Solicitudes', 'Requests')),
            for (final item in c.requests) _request(item),
            if (alerts) ...[
              if (c.unread > 0) _heading(t('Mensajes nuevos', 'New messages')),
              for (final item in friends.where(
                (v) => (v['unread'] as int? ?? 0) > 0,
              ))
                _tile(item, message: true),
              if (c.accepted.isNotEmpty) _heading(t('Actividad', 'Activity')),
              for (final item in c.accepted)
                KeyedSubtree(
                  key: _activityKeys.putIfAbsent(
                    item['code'] as String,
                    () => GlobalKey(),
                  ),
                  child: _tile(
                    item,
                    subtitle: t('Aceptó tu solicitud', 'Accepted your request'),
                  ),
                ),
              if (c.invitations.isEmpty &&
                  c.requests.isEmpty &&
                  c.accepted.isEmpty &&
                  c.unread == 0)
                _empty(
                  Icons.notifications_none_rounded,
                  t(
                    'Estás al día. Aquí verás tus invitaciones y solicitudes.',
                    'All caught up. Invitations and requests appear here.',
                  ),
                ),
            ],
            if (!alerts && sent.isNotEmpty) ...[
              _heading(t('Enviadas', 'Sent')),
              for (final item in sent)
                _tile(
                  item,
                  subtitle: t('Pendiente', 'Pending'),
                  actions: IconButton(
                    tooltip: t('Cancelar solicitud', 'Cancel request'),
                    icon: const Icon(Icons.close),
                    onPressed: c.busy ? null : () => _act('remove', item),
                  ),
                ),
            ],
          ],
          if (!alerts) ...[
            _heading(
              inbox
                  ? t('Conversaciones', 'Conversations')
                  : t(
                      'Mis amigos · ${friends.length}',
                      'Friends · ${friends.length}',
                    ),
            ),
            if (friends.isEmpty) ...[
              _empty(
                Icons.people_outline_rounded,
                t(
                  'Añade a tu primer amigo para chatear y ver anime juntos.',
                  'Add a friend to start a chat and watch together.',
                ),
              ),
              if (inbox)
                OutlinedButton(
                  onPressed: () => _push(SocialPage.friends),
                  child: Text(t('Añadir amigo', 'Add a friend')),
                ),
            ],
            for (final item in friends) _tile(item, message: inbox),
          ],
        ],
      ),
    );
  }

  Widget _profilePage() {
    final me = page == SocialPage.me;
    final card = me ? c.card : person;
    final contact = c.contacts
        .where((e) => e['code'] == card['code'])
        .firstOrNull;
    final favorites = (card['favorites'] as List? ?? const []).cast<String>();
    final bio = card['bio'] as String? ?? '';
    final network = me
        ? c.friends
        : (card['connections'] as List? ?? const []).cast<Json>();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        ProfileHeader(card),
        const SizedBox(height: 8),
        Text(
          card['name'] as String,
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        if (card['alias'] != null)
          SelectableText(
            '@${card['alias']}',
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
        if (bio.isNotEmpty)
          for (final line in bio.split('\n'))
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 3),
              child: switch (EriLink.parse(line.trim())) {
                final link? when link.kind == EriDestination.anime =>
                  SharedAnimeCard(
                    link: link,
                    es: widget.es,
                    mine: me,
                    inBio: true,
                    open: () => Navigator.pop(context, link),
                  ),
                _ => Text(line, style: const TextStyle(height: 1.4)),
              },
            ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (me) ...[
              FilledButton.icon(
                onPressed: () => _push(SocialPage.edit),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(t('Editar perfil', 'Edit profile')),
              ),
              OutlinedButton.icon(
                onPressed: _share,
                icon: const Icon(Icons.link),
                label: Text(
                  c.alias == null
                      ? t('Crear enlace', 'Create link')
                      : t('Copiar enlace', 'Copy link'),
                ),
              ),
            ] else if (contact == null)
              FilledButton.icon(
                onPressed: c.busy ? null : () => _act('request', card),
                icon: const Icon(Icons.person_add_alt),
                label: Text(t('Enviar solicitud', 'Send request')),
              )
            else ...[
              if (contact['kind'] == 'friend')
                FilledButton.icon(
                  onPressed: () => _push(SocialPage.chat, contact),
                  icon: const Icon(Icons.send_outlined),
                  label: Text(t('Mensaje', 'Message')),
                ),
              if (contact['kind'] == 'received')
                FilledButton(
                  onPressed: c.busy ? null : () => _act('accept', contact),
                  child: Text(t('Aceptar solicitud', 'Accept request')),
                ),
              TextButton(
                onPressed: c.busy ? null : () => _act('remove', contact),
                child: Text(switch (contact['kind']) {
                  'sent' => t('Cancelar solicitud', 'Cancel request'),
                  'received' => t('Rechazar', 'Decline'),
                  _ => t('Eliminar amistad', 'Remove friend'),
                }),
              ),
            ],
          ],
        ),
        if (me || favorites.isNotEmpty) ...[
          _heading(t('Animes favoritos', 'Favorite anime')),
          if (favorites.isEmpty)
            Text(
              t(
                'Elige hasta ocho títulos al editar tu perfil.',
                'Pick up to eight shows when editing your profile.',
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final item in favorites)
                ActionChip(
                  avatar: const Icon(Icons.favorite_rounded, size: 15),
                  label: Text(item, overflow: TextOverflow.ellipsis),
                  onPressed: () => Navigator.pop(
                    context,
                    EriLink(EriDestination.anime, item),
                  ),
                ),
            ],
          ),
        ],
        if (me || card['discoverable'] == true) ...[
          _heading(
            t('Amigos · ${network.length}', 'Friends · ${network.length}'),
          ),
          if (network.isEmpty)
            Text(
              me
                  ? t(
                      'Aún no tienes amistades confirmadas.',
                      'No confirmed friends yet.',
                    )
                  : t('Sin conexiones visibles.', 'No visible connections.'),
            ),
          for (final item in network) _tile(item, linked: me),
          if (me)
            TextButton.icon(
              onPressed: () => _push(SocialPage.friends),
              icon: const Icon(Icons.group_add_outlined),
              label: Text(t('Gestionar amigos', 'Manage friends')),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    backgroundColor: Theme.of(context).colorScheme.surface,
    clipBehavior: Clip.antiAlias,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 610, maxHeight: 740),
      child: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          if (c.code != _owner || !c.linked) {
            return Center(
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('Volver a entrar', 'Sign in again')),
              ),
            );
          }
          final error = c.problem;
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 10, 10),
                child: Row(
                  children: [
                    if (_history.length > 1) BackButton(onPressed: _back),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (page != SocialPage.edit && page != SocialPage.chat)
                      IconButton(
                        tooltip: t('Actualizar', 'Refresh'),
                        onPressed: c.busy
                            ? null
                            : page == SocialPage.person
                            ? () => _profile(person['code'] as String)
                            : c.refresh,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    CloseButton(onPressed: () => Navigator.pop(context)),
                  ],
                ),
              ),
              if (_loading || c.busy)
                const LinearProgressIndicator(minHeight: 2),
              if (_notice != null || error != null && page != SocialPage.edit)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                  child: SelectableText(
                    _notice ?? contactProblem(error, widget.es),
                    style: TextStyle(
                      color: _notice == null
                          ? Theme.of(context).colorScheme.error
                          : Theme.of(context).colorScheme.secondary,
                    ),
                  ),
                ),
              Expanded(
                child: KeyedSubtree(
                  key: ValueKey((page, _history.length)),
                  child: switch (page) {
                    SocialPage.me || SocialPage.person => _profilePage(),
                    SocialPage.edit => ProfileEditor(
                      es: widget.es,
                      community: c,
                      onSaved: () {
                        _back();
                        setState(
                          () =>
                              _notice = t('Perfil guardado.', 'Profile saved.'),
                        );
                      },
                    ),
                    SocialPage.chat =>
                      c.friends.any((e) => e['code'] == person['code'])
                          ? Conversation(
                              community: c,
                              es: widget.es,
                              target: c.friends.firstWhere(
                                (e) => e['code'] == person['code'],
                              ),
                              draft: _drafts.putIfAbsent(
                                person['code'] as String,
                                ChatDraft.new,
                              ),
                              openProfile: () =>
                                  _profile(person['code'] as String),
                            )
                          : _empty(
                              Icons.person_off_outlined,
                              t(
                                'Esta amistad ya no está disponible.',
                                'This friendship is no longer active.',
                              ),
                            ),
                    _ => _people(),
                  },
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
