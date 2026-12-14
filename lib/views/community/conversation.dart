import 'dart:async';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'profile_art.dart';

class Conversation extends StatefulWidget {
  const Conversation({
    super.key,
    required this.community,
    required this.es,
    required this.target,
    required this.openProfile,
  });
  final Community community;
  final bool es;
  final Json target;
  final VoidCallback openProfile;
  @override
  State<Conversation> createState() => _ConversationState();
}

class _ConversationState extends State<Conversation>
    with WidgetsBindingObserver {
  final input = TextEditingController();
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
    if (sending || send != null && send.trim().isEmpty) return;
    _timer?.cancel();
    final version = ++_epoch;
    if (send != null) setState(() => sending = true);
    try {
      final result = await widget.community.thread(
        widget.target['code'] as String,
        send: send,
      );
      if (!mounted || version != _epoch) return;
      if (send != null) {
        if (input.text == send) input.clear();
        focus.requestFocus();
      }
      if (issue != null ||
          send != null ||
          rows == null ||
          result.lastOrNull?['id'] != rows!.lastOrNull?['id']) {
        setState(() {
          rows = result;
          issue = null;
        });
      }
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
          _timer = Timer(Duration(seconds: issue == null ? 4 : 15), _load);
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
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  itemCount: rows!.length,
                  itemBuilder: (context, i) {
                    final row = rows![rows!.length - 1 - i];
                    final mine = row['mine'] == true;
                    final time = DateTime.tryParse(
                      row['at'] as String,
                    )?.toLocal();
                    return Align(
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
                                SelectableText(
                                  row['text'] as String,
                                  style: TextStyle(
                                    color: mine
                                        ? scheme.onPrimaryContainer
                                        : scheme.onSurface,
                                    height: 1.35,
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
                  onSubmitted: (s) => _load(send: s),
                  decoration: InputDecoration(
                    hintText: t('Escribe un mensaje', 'Write a message'),
                    filled: true,
                    counterText: '',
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
