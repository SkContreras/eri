import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart' show newPartyKey;
import 'discord_share.dart';
import 'profile_art.dart';
import 'profile_editor.dart';
import 'text_limit.dart';

String forumError(Object error, bool es) {
  final reason = error is SyncFailure ? error.reason : '';
  return switch (reason) {
    'missing' =>
      es
          ? 'Este contenido ya no está disponible.'
          : 'This content is unavailable.',
    'denied' =>
      es ? 'No tienes permiso para esa acción.' : 'Permission denied.',
    'slow' =>
      es ? 'Espera un minuto antes de continuar.' : 'Try again in a minute.',
    'invalid' =>
      es
          ? 'Revisa los datos o la versión del servicio de Comunidad.'
          : 'Check the input and Community service version.',
    'login' || 'inactive' || 'revoked' =>
      es ? 'Vuelve a entrar en Comunidad.' : 'Sign in to Community again.',
    _ =>
      es
          ? 'No se pudo conectar. Vuelve a intentarlo.'
          : 'Unable to connect. Try again.',
  };
}

/// Ownership and retry keys stay with the draft until the server confirms it.
class ForumComposer extends StatefulWidget {
  const ForumComposer({
    super.key,
    required this.community,
    required this.es,
    required this.topic,
    this.parent,
    this.onSent,
    this.onCancel,
  });
  final Community community;
  final bool es;
  final String topic;
  final int? parent;
  final VoidCallback? onSent, onCancel;
  @override
  State<ForumComposer> createState() => _ForumComposerState();
}

class _ForumComposerState extends State<ForumComposer> {
  final text = TextEditingController();
  late final String? owner;
  String? attempt, issue;
  Uint8List? picture;
  bool busy = false;
  bool spoiler = false;
  int get limit => spoiler ? 1490 : 1500;

  String t(String es, String en) => widget.es ? es : en;
  bool get feed => widget.topic == 'feed';
  @override
  void initState() {
    super.initState();
    owner = widget.community.code;
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      final data = await pickProfilePicture(false, meme: true);
      if (data != null && mounted)
        setState(() {
          picture = data;
          attempt = null;
        });
    } catch (_) {
      if (mounted)
        setState(
          () => issue = t(
            'Elige una imagen JPG, PNG o WebP de hasta 12 MB.',
            'Choose a JPG, PNG or WebP up to 12 MB.',
          ),
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _send() async {
    final body = text.text.trim();
    if (body.isEmpty || body.runes.length > limit || busy) return;
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      if (owner == null || owner != widget.community.code)
        throw const SyncFailure('inactive');
      await widget.community.forum('publish', {
        'topic': widget.topic,
        if (widget.parent != null) 'parent': widget.parent,
        'text': spoiler ? '[spoiler] $body' : body,
        'clientId': attempt ??= newPartyKey(),
        if (picture != null) 'image': 'png:${base64Encode(picture!)}',
      });
      if (!mounted) return;
      if (widget.onSent != null) {
        widget.onSent!();
      } else {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted)
        setState(() {
          issue = forumError(e, widget.es);
          busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.onSent == null)
          Text(
            t(
              'Tu texto y tu apodo serán visibles para toda la comunidad.',
              'Your text and display name will be visible to everyone in Community.',
            ),
          ),
        if (widget.onSent == null) const SizedBox(height: 16),
        TextField(
          controller: text,
          enabled: !busy,
          autofocus: true,
          minLines: widget.onSent == null ? 3 : 2,
          maxLines: 7,
          inputFormatters: [CodePointLimit(limit)],
          maxLength: limit,
          buildCounter: codePointCounter(text),
          maxLengthEnforcement: MaxLengthEnforcement.none,
          onChanged: (_) => setState(() => attempt = null),
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            isDense: widget.onSent != null,
            hintText: t('Escribe aquí…', 'Write here…'),
            helperText: widget.onSent == null
                ? null
                : t('Comentario público', 'Public comment'),
          ),
        ),
        if (!feed)
          FilterChip(
            avatar: const Icon(Icons.visibility_off_outlined, size: 16),
            label: Text(t('Contiene spoilers', 'Contains spoilers')),
            selected: spoiler,
            onSelected: busy
                ? null
                : (value) => setState(() {
                    spoiler = value;
                    attempt = null;
                  }),
          ),
        if (feed && picture == null)
          TextButton.icon(
            onPressed: busy ? null : _pick,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(t('Adjuntar imagen o meme', 'Add an image or meme')),
          ),
        if (picture != null)
          Row(
            children: [
              Expanded(
                child: Image.memory(picture!, fit: BoxFit.contain, height: 132),
              ),
              IconButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        picture = null;
                        attempt = null;
                      }),
                icon: const Icon(Icons.delete_outline),
                tooltip: t('Quitar imagen', 'Remove image'),
              ),
            ],
          ),
        if (issue != null && widget.onSent == null)
          Text(
            issue!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (busy) const LinearProgressIndicator(),
      ],
    );
    final actions = [
      TextButton(
        onPressed: busy
            ? null
            : widget.onCancel ?? () => Navigator.pop(context),
        child: Text(t('Cancelar', 'Cancel')),
      ),
      FilledButton(
        onPressed:
            busy ||
                text.text.trim().isEmpty ||
                text.text.trim().runes.length > limit
            ? null
            : _send,
        child: Text(t('Publicar', 'Publish')),
      ),
    ];
    if (widget.onSent != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            form,
            Wrap(alignment: WrapAlignment.end, children: actions),
            if (issue != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  issue!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      );
    }
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          feed
              ? t('Nueva publicación', 'New post')
              : widget.parent == null
              ? t('Comentar', 'Comment')
              : t('Responder', 'Reply'),
        ),
        content: SizedBox(width: 460, child: form),
        actions: actions,
      ),
    );
  }
}

Future<void> shareCommunityLink(
  BuildContext context,
  Community c,
  EriLink link,
  bool es,
) async {
  final owner = c.code;
  final url = link.shareUrl;
  String t(String a, String b) => es ? a : b;
  final target = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(t('Compartir', 'Share')),
      children: [
        ListTile(
          leading: const Icon(Icons.link_rounded),
          title: Text(t('Copiar enlace', 'Copy link')),
          onTap: () => Navigator.pop(ctx, ''),
        ),
        if (link.kind == EriDestination.anime)
          ListTile(
            leading: const Icon(Icons.discord),
            title: Text(t('Compartir por Discord', 'Share via Discord')),
            onTap: () => Navigator.pop(ctx, 'discord'),
          ),
        if (c.linked && link.kind == EriDestination.anime)
          ListTile(
            leading: const Icon(Icons.account_circle_outlined),
            title: Text(t('Compartir en mi bio', 'Add to my bio')),
            onTap: () => Navigator.pop(ctx, 'bio'),
          ),
        if (c.friends.isNotEmpty) ...[
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Text(t('Enviar por chat', 'Send in chat')),
          ),
          for (final person in c.friends)
            ListTile(
              leading: ProfileArt(person),
              title: Text(person['name'] as String),
              subtitle: person['alias'] == null
                  ? null
                  : Text('@${person['alias']}'),
              trailing: const Icon(Icons.send_outlined),
              onTap: () => Navigator.pop(ctx, person['code']),
            ),
        ],
      ],
    ),
  );
  if (target == null || !context.mounted) return;
  if (target == 'discord') {
    final notice = await shareViaDiscord(
      context,
      message: url,
      animeTitle: link.value,
      es: es,
    );
    if (context.mounted && notice != null) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(notice)));
    }
    return;
  }
  if (target == 'bio') {
    if (c.code != owner) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 550,
          height: 710,
          child: Column(
            children: [
              ListTile(
                title: Text(t('Compartir en mi bio', 'Add to my bio')),
                trailing: IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  tooltip: t('Cerrar', 'Close'),
                  icon: const Icon(Icons.close),
                ),
              ),
              Expanded(
                child: ProfileEditor(
                  community: c,
                  es: es,
                  suggestedAnime: link,
                  onSaved: () => Navigator.pop(ctx),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return;
  }
  String notice;
  try {
    if (target.isEmpty) {
      await Clipboard.setData(ClipboardData(text: url));
      notice = t('Enlace copiado', 'Link copied');
    } else {
      if (c.code != owner) throw const SyncFailure('inactive');
      await c.thread(target, send: url, clientId: newPartyKey());
      notice = t('Enlace enviado', 'Link sent');
    }
  } catch (e) {
    notice = forumError(e, es);
  }
  if (context.mounted)
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(notice)));
}
