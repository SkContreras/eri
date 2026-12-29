import 'dart:async';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/community/chat_web_link.dart';
import 'chat_web_card.dart';
import 'profile_art.dart';
import 'shared_anime_card.dart';
import 'shared_extension_card.dart';
import 'package:jiruhub/services/community/extension_share.dart';
import 'text_limit.dart';
import 'package:jiruhub/services/watch_party/protocol.dart' show newPartyKey;

class ChatDraft {
  String text = '';
  String? attempt, body;
  List<Json>? rows;
  String? stamp;
}

class Conversation extends StatefulWidget {
  const Conversation({
    super.key,
    required this.community,
    required this.es,
    required this.target,
    required this.openProfile,
    required this.draft,
  });
  final Community community;
  final bool es;
  final Json target;
  final ChatDraft draft;
  final VoidCallback openProfile;
  @override
  State<Conversation> createState() => _ConversationState();
}

class _ConversationState extends State<Conversation>
    with WidgetsBindingObserver {
  late final input = TextEditingController(text: widget.draft.text);
  final _viewport = GlobalKey();
  final _incoming = <int, GlobalKey>{};
  final _seen = <int>{};
  final _positions = <int, int>{};

  void _setRows(List<Json>? messages) {
    rows = messages;
    _positions.clear();
    if (messages == null) return;
    for (var i = 0; i < messages.length; i++) {
      _positions[messages[i]['id'] as int] = messages.length - 1 - i;
    }
    _incoming.removeWhere((id, _) => !_positions.containsKey(id));
    _seen.removeWhere((id) => !_positions.containsKey(id));
  }

  bool _checking = false, _scheduled = false;
  int _quiet = 0;
  String get target => widget.target['code'] as String;

  void _afterPaint() {
    if (_scheduled || !_visible || _checking) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _scheduled = false;
      if (!mounted || !_visible || ModalRoute.of(context)?.isCurrent != true)
        return;
      final viewport =
          _viewport.currentContext?.findRenderObject() as RenderBox?;
      if (viewport == null || !viewport.hasSize) return;
      final visible = <int>[];
      for (final entry in _incoming.entries) {
        if (_seen.contains(entry.key)) continue;
        final box =
            entry.value.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize || !box.attached) continue;
        final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (top < viewport.size.height && top + box.size.height > 0)
          visible.add(entry.key);
      }
      if (visible.isEmpty) return;
      _checking = true;
      try {
        await widget.community.acknowledge(target, visible);
        _seen.addAll(visible);
      } catch (_) {
        // Retry on the next poll while these rows are still visible.
        return;
      } finally {
        _checking = false;
      }
      if (mounted) _afterPaint();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  final focus = FocusNode();
  Timer? _timer;
  List<Json>? rows;
  bool sending = false, _visible = true;
  int _epoch = 0;
  String? issue;
  String t(String es, String en) => widget.es ? es : en;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _visible = state == null || state == AppLifecycleState.resumed;
    _setRows(widget.draft.rows);
    input.addListener(() => widget.draft.text = input.text);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (!_visible) {
      _timer?.cancel();
    } else if (!sending) {
      _load();
    }
  }

  Future<void> _load({String? send}) async {
    if (sending ||
        send != null && (send.trim().isEmpty || send.runes.length > 1000))
      return;
    _timer?.cancel();
    final version = ++_epoch;
    final draft = widget.draft;
    if (send != null) {
      if (draft.body != send) {
        draft.body = send;
        draft.attempt = newPartyKey();
      }
      setState(() => sending = true);
    }
    try {
      final response = await widget.community.thread(
        target,
        send: send,
        clientId: draft.attempt,
        stamp: draft.stamp,
      );
      if (!mounted || version != _epoch) return;
      final result = (response['messages'] as List?)?.cast<Json>();
      final delivered =
          send != null ||
          draft.attempt != null &&
              result?.any(
                    (m) => m['mine'] == true && m['clientId'] == draft.attempt,
                  ) ==
                  true;
      if (delivered) {
        if (input.text == draft.body) input.clear();
        draft.body = draft.attempt = null;
        if (send != null) focus.requestFocus();
      }
      draft.stamp = response['stamp'] as String?;
      _quiet = result == null ? (_quiet + 1).clamp(0, 4) : 0;
      if (issue != null || result != null) {
        setState(() {
          if (result != null) {
            draft.rows = result;
            _setRows(result);
          }
          issue = null;
        });
      }
      _afterPaint();
    } catch (e) {
      if (mounted && version == _epoch) {
        setState(
          () => issue = contactProblem(
            e is SyncFailure ? e.reason : null,
            widget.es,
          ),
        );
      }
    } finally {
      if (mounted && version == _epoch) {
        if (sending) setState(() => sending = false);
        if (_visible) {
          _timer = Timer(
            Duration(seconds: issue == null ? 4 + _quiet * 3 : 15),
            _load,
          );
        }
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  Iterable<Widget> _message(
    String message,
    bool mine,
    ColorScheme scheme,
    String? time,
    int id,
  ) sync* {
    Widget plain(String text) => SelectableText(
      text,
      style: TextStyle(
        color: mine ? scheme.onPrimaryContainer : scheme.onSurface,
        height: 1.35,
      ),
    );
    final text = message.trim();
    if (ExtensionShare.isReference(text)) {
      yield SharedExtensionCard(
        key: ValueKey((id, text, widget.community.code)),
        community: widget.community,
        target: target,
        messageId: id,
        wire: text,
        time: time,
        es: widget.es,
        mine: mine,
      );
      return;
    }
    final destination = EriLink.parseChat(text);
    if (destination != null) {
      yield SharedLinkCard(link: destination, mine: mine, es: widget.es);
      return;
    }
    // Typed destinations always take precedence. Unknown scripts, invalid
    // invitations and arbitrary schemes stay selectable text.
    var offset = 0;
    final webLinks = <Uri>{};
    for (final token in RegExp(r'\S+').allMatches(message)) {
      var value = token[0]!;
      if (!value.startsWith('https://') && !value.startsWith('sameeri://')) {
        continue;
      }
      var link = EriLink.parseChat(value);
      var extension = ExtensionShare.isReference(value);
      if (link == null && !extension) {
        // A trailing comma or full stop is often part of the caption.
        final trimmed = value.replaceFirst(RegExp(r'[.,!;]+$'), '');
        if (trimmed != value) {
          link = EriLink.parseChat(trimmed);
          extension = ExtensionShare.isReference(trimmed);
          if (link != null || extension || !value.contains(RegExp(r'[?#]'))) {
            value = trimmed;
          }
        }
      }
      final Widget card;
      if (link != null) {
        card = SharedLinkCard(link: link, mine: mine, es: widget.es);
      } else if (extension) {
        card = SharedExtensionCard(
          key: ValueKey((id, token.start, value)),
          wire: value,
          mine: mine,
          es: widget.es,
        );
      } else {
        final web = ChatWebLink.parse(value);
        if (web == null || webLinks.length >= 3 || !webLinks.add(web.uri)) {
          continue;
        }
        card = ChatWebCard(
          key: ValueKey((widget.community.code, target, id, web.uri)),
          link: web,
          es: widget.es,
        );
      }
      final before = message.substring(offset, token.start).trim();
      if (before.isNotEmpty) yield plain(before);
      yield Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: card,
      );
      offset = token.start + value.length;
    }
    final rest = offset == 0 ? message : message.substring(offset).trim();
    if (rest.isNotEmpty) yield plain(rest);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final friend = widget.target;
    return Column(
      children: [
        ListTile(
          leading: ProfileArt(friend),
          title: Text(friend['name'] as String),
          subtitle: Text(
            t('Últimos 100 mensajes · 30 días', 'Last 100 messages · 30 days'),
          ),
          onTap: widget.openProfile,
          trailing: const Icon(Icons.chevron_right),
        ),
        const Divider(height: 1),
        Expanded(
          child: rows == null
              ? Center(
                  child: issue == null
                      ? const CircularProgressIndicator()
                      : const Icon(Icons.cloud_off),
                )
              : rows!.isEmpty
              ? Center(
                  child: Text(
                    t(
                      'Saluda a ${friend['name']}.',
                      'Say hi to ${friend['name']}.',
                    ),
                  ),
                )
              : NotificationListener<ScrollNotification>(
                  onNotification: (_) {
                    _afterPaint();
                    return false;
                  },
                  child: ListView.builder(
                    key: _viewport,
                    reverse: true,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    itemCount: rows!.length,
                    // New messages shift every visible index in a reversed list.
                    // Preserve pending installations and previews by message ID.
                    findChildIndexCallback: (key) =>
                        key is ValueKey<int> ? _positions[key.value] : null,
                    itemBuilder: (context, i) {
                      final row = rows![rows!.length - 1 - i];
                      final mine = row['mine'] == true;
                      final message = row['text'] as String;
                      final time = DateTime.tryParse(
                        row['at'] as String,
                      )?.toLocal();
                      final extension = ExtensionShare.isReference(
                        message.trim(),
                      );
                      final clock = time == null
                          ? null
                          : TimeOfDay.fromDateTime(time).format(context);
                      return Align(
                        key: ValueKey(row['id'] as int),
                        alignment: mine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: FractionallySizedBox(
                          key: mine
                              ? null
                              : _incoming.putIfAbsent(
                                  row['id'] as int,
                                  () => GlobalKey(),
                                ),
                          widthFactor: .87,
                          alignment: mine
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Align(
                            alignment: mine
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              decoration: extension
                                  ? null
                                  : BoxDecoration(
                                      borderRadius: BorderRadius.circular(17),
                                      color: mine
                                          ? scheme.primaryContainer
                                          : scheme.surfaceContainerHighest,
                                    ),
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: extension
                                  ? EdgeInsets.zero
                                  : const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 9,
                                    ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  ..._message(
                                    message,
                                    mine,
                                    scheme,
                                    clock,
                                    row['id'] as int,
                                  ),
                                  if (!extension && clock != null)
                                    Text(
                                      clock,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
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
        ),
        if (issue != null) Text(issue!, style: TextStyle(color: scheme.error)),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: input,
                  focusNode: focus,
                  autofocus: true,
                  textInputAction: TextInputAction.send,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 1000,
                  inputFormatters: const [CodePointLimit(1000)],
                  buildCounter: codePointCounter(input),
                  onSubmitted: (s) => _load(send: s),
                  decoration: InputDecoration(
                    hintText: t('Escribe un mensaje', 'Write a message'),
                    filled: true,

                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: t('Enviar', 'Send'),
                onPressed: sending ? null : () => _load(send: input.text),
                icon: sending
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The containing community dialog hands the validated destination to
/// SocialBar. No URL launcher or room code is needed in the presentation.
class SharedLinkCard extends StatelessWidget {
  const SharedLinkCard({
    super.key,
    required this.link,
    required this.mine,
    required this.es,
    this.inviter,
    this.trailing,
  });

  final EriLink link;
  final bool mine, es;
  final String? inviter;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    String t(String a, String b) => es ? a : b;
    void open() => Navigator.pop(context, link);
    if (link.kind == EriDestination.anime) {
      return SharedAnimeCard(link: link, es: es, mine: mine, open: open);
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (icon, label, title, action) = switch (link.kind) {
      EriDestination.room when link.value.isEmpty => (
        Icons.live_tv_rounded,
        t('Ver juntos', 'Watch together'),
        t('Salas de Eri', 'Eri rooms'),
        t('Ver salas', 'View rooms'),
      ),
      EriDestination.room => (
        Icons.live_tv_rounded,
        mine
            ? t('Invitación enviada', 'Invitation sent')
            : t('Invitación recibida', 'Invitation received'),
        inviter == null
            ? t('Sala privada', 'Private room')
            : t('Sala de $inviter', 'Room with $inviter'),
        mine ? t('Abrir sala', 'Open room') : t('Unirse a sala', 'Join room'),
      ),
      EriDestination.friend => (
        Icons.account_circle_outlined,
        t('Perfil compartido', 'Shared profile'),
        link.value,
        t('Ver perfil', 'View profile'),
      ),
      EriDestination.friends => (
        Icons.people_outline_rounded,
        t('Comunidad', 'Community'),
        t('Amigos de Eri', 'Eri friends'),
        t('Ver amigos', 'View friends'),
      ),
      EriDestination.music => (
        Icons.library_music_rounded,
        mine
            ? t('Compartiste una canción', 'You shared a track')
            : t('Canción compartida', 'Shared track'),
        link.value,
        t('Abrir en Música', 'Open in Music'),
      ),
      EriDestination.post => (
        Icons.forum_outlined,
        t('Foro de Eri', 'Eri forum'),
        t('Publicación compartida', 'Shared post'),
        t('Ver publicación', 'View post'),
      ),
      EriDestination.catalog ||
      EriDestination.accounts ||
      EriDestination.discordGuild ||
      EriDestination.anime => throw StateError('Not a chat destination'),
    };
    final accent = mine ? colors.primary : colors.tertiary;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Material(
        color: colors.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(color: accent.withValues(alpha: .26)),
        ),
        child: InkWell(
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: accent,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (trailing != null) trailing!,
                  ],
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: open,
                  style: FilledButton.styleFrom(
                    backgroundColor: accent.withValues(alpha: .14),
                    foregroundColor: accent,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon: Icon(
                    link.kind == EriDestination.room
                        ? Icons.meeting_room_outlined
                        : Icons.arrow_forward_rounded,
                    size: 18,
                  ),
                  label: Text(action, textAlign: TextAlign.center),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
