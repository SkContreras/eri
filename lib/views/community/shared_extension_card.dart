import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/services/community/extension_share.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart' show newPartyKey;
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';

import 'forum_actions.dart' show forumError;
import 'profile_art.dart';

Future<void> shareExtension(
  BuildContext context,
  String package, {
  Community? community,
}) async {
  final c = community ?? Community.shared;
  final owner = c.code;
  final es = Localizations.localeOf(context).languageCode == 'es';
  String t(String a, String b) => es ? a : b;
  void notice(String text) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(text)));
  }

  if (!c.linked || c.friends.isEmpty) {
    notice(
      t(
        'Agrega un amigo en Comunidad para compartir extensiones.',
        'Add a friend in Community to share extensions.',
      ),
    );
    return;
  }
  late final ExtensionShare card;
  try {
    card = await ExtensionShare.fromInstalled(package);
  } catch (_) {
    notice(
      t(
        'Solo puedes compartir extensiones del catálogo o fuentes HTTPS creadas en Eri. No se envían scripts ni direcciones privadas.',
        'Only built-in extensions and HTTPS sources created in Eri can be shared. Scripts and private addresses are blocked.',
      ),
    );
    return;
  }
  if (!context.mounted || owner != c.code) return;
  final target = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(t('Compartir extensión', 'Share extension')),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
          child: _Preview(card, es: es),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 10),
          child: Text(
            card.source == null
                ? t(
                    'Tu amigo recibirá una referencia al catálogo. Tus cuentas y ajustes son privados.',
                    'Your friend will receive a catalog reference. Accounts and settings stay private.',
                  )
                : t(
                    'Se enviarán el nombre y esta dirección pública. Comprueba que puedas compartirla.',
                    'The name and public address will be sent. Check that you can share this address.',
                  ),
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
        ),
        const Divider(),
        for (final friend in c.friends)
          ListTile(
            leading: ProfileArt(friend),
            title: Text(friend['name'] as String),
            subtitle: friend['alias'] == null
                ? null
                : Text('@${friend['alias']}'),
            trailing: const Icon(Icons.send_outlined),
            onTap: () => Navigator.pop(ctx, friend['code']),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('Cancelar', 'Cancel')),
          ),
        ),
      ],
    ),
  );
  if (!context.mounted || target == null) return;
  try {
    if (owner != c.code || !c.friends.any((f) => f['code'] == target)) {
      throw const SyncFailure('inactive');
    }
    await c.thread(target, send: card.message, clientId: newPartyKey());
    notice(t('Extensión compartida', 'Extension shared'));
  } catch (e) {
    notice(forumError(e, es));
  }
}

class _Preview extends StatelessWidget {
  const _Preview(this.card, {required this.es});
  final ExtensionShare card;
  final bool es;

  @override
  Widget build(BuildContext context) {
    final ext = card.extension;
    final custom = card.source != null;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (custom)
          // The sender controls the alias. It must not select the icon of a
          // catalog entry or trigger a remote favicon request.
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.language_rounded,
              color: theme.colorScheme.onSecondaryContainer,
            ),
          )
        else
          SourceIcon(
            ext.name,
            null,
            enabled: false,
            webSite: ext.webSite,
            size: 44,
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                custom
                    ? (es ? 'Fuente personalizada' : 'Custom source')
                    : (es ? 'Extensión del catálogo' : 'Catalog extension'),
                style: theme.textTheme.labelMedium,
              ),
              const SizedBox(height: 3),
              Text(
                ext.name,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                card.source?.toString() ?? '${ext.package} · ${ext.version}',
                textDirection: TextDirection.ltr,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class SharedExtensionCard extends StatefulWidget {
  const SharedExtensionCard({
    super.key,
    required this.wire,
    required this.es,
    required this.mine,
  });
  final String wire;
  final bool es, mine;

  @override
  State<SharedExtensionCard> createState() => _SharedExtensionCardState();
}

class _SharedExtensionCardState extends State<SharedExtensionCard> {
  late final _preview = ExtensionShare.read(widget.wire);
  DiscoverCancellation? _request;
  bool failed = false;
  String t(String a, String b) => widget.es ? a : b;

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  Future<void> _install(ExtensionShare card) async {
    if (_request != null) return;
    final request = DiscoverCancellation(isCurrent: () => mounted);
    setState(() {
      _request = request;
      failed = false;
    });
    try {
      await card.install(cancellation: request);
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ExtensionShare?>(
    future: _preview,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      final card = snapshot.data;
      if (card == null) {
        return Text(
          t(
            'Extensión no disponible o sin verificar.',
            'Unavailable or unverified extension.',
          ),
        );
      }
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 365),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Preview(card, es: widget.es),
            if (!widget.mine) ...[
              const SizedBox(height: 10),
              if (card.source != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    t(
                      'Al instalar se comprobará este sitio con el lector de Eri. Úsalo solo si confías en el sitio.',
                      'Installation checks this website with the built-in reader. Only use sites you trust.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ValueListenableBuilder<int>(
                valueListenable: ExtensionUtils.runtimeChanges,
                builder: (context, _, child) {
                  if (ExtensionUtils.alreadyInstalled(card.extension.package)) {
                    return Row(
                      children: [
                        const Icon(Icons.check_circle_outline, size: 18),
                        const SizedBox(width: 6),
                        Flexible(child: Text(t('Ya instalada', 'Installed'))),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (failed)
                        Text(
                          t(
                            'No se pudo instalar. Comprueba la fuente y si ya existe una copia.',
                            'Installation failed. Check the site and any existing copy.',
                          ),
                        ),
                      FilledButton.tonalIcon(
                        onPressed: _request == null
                            ? () => _install(card)
                            : null,
                        icon: const Icon(Icons.extension_outlined, size: 18),
                        label: Text(
                          _request == null
                              ? t('Instalar', 'Install')
                              : t('Comprobando…', 'Checking…'),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      );
    },
  );
}
