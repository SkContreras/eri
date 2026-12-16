import 'dart:async';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'package:jiruhub/services/community/links.dart';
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
    rows = widget.draft.rows;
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
            draft.rows = rows = result;
            final ids = result.map((m) => m['id']).toSet();
            _incoming.removeWhere((id, _) => !ids.contains(id));
            _seen.removeWhere((id) => !ids.contains(id));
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
                    itemBuilder: (context, i) {
                      final row = rows![rows!.length - 1 - i];
                      final mine = row['mine'] == true;
                      final link = EriLink.parse(row['text'] as String);
                      final time = DateTime.tryParse(
                        row['at'] as String,
                      )?.toLocal();
                      return Align(
                        key: mine
                            ? null
                            : _incoming.putIfAbsent(
                                row['id'] as int,
                                () => GlobalKey(),
                              ),
                        alignment: mine
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: .87,
                          alignment: mine
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Align(
                            alignment: mine
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(17),
                                color: mine
                                    ? scheme.primaryContainer
                                    : scheme.surfaceContainerHighest,
                              ),
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if ((row['text'] as String).startsWith(ExtensionShare.prefix))
                                    SharedExtensionCard(
                                      key: ValueKey(row['text']),
                                      wire: row['text'] as String,
                                      es: widget.es,
                                      mine: mine,
                                    )
                                  else if (link?.kind == EriDestination.anime)
                                    SharedAnimeCard(
                                      link: link!,
                                      es: widget.es,
                                      mine: mine,
                                      open: () => Navigator.pop(context, link),
                                    )
                                  else if (link?.kind != EriDestination.post)
                                    SelectableText(
                                      row['text'] as String,
                                      style: TextStyle(
                                        color: mine
                                            ? scheme.onPrimaryContainer
                                            : scheme.onSurface,
                                        height: 1.35,
                                      ),
                                    ),
                                  if (link?.kind == EriDestination.post)
                                    TextButton.icon(
                                      onPressed: () =>
                                          Navigator.pop(context, link),
                                      icon: const Icon(
                                        Icons.open_in_new,
                                        size: 18,
                                      ),
                                      label: Text(
                                        t('Ver publicación', 'View post'),
                                      ),
                                    ),
                                  if (time != null)
                                    Text(
                                      TimeOfDay.fromDateTime(
                                        time,
                                      ).format(context),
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
