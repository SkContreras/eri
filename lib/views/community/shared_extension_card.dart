import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/services/community/extension_share.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart' show newPartyKey;
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/views/dialogs/add_url_source_dialog.dart'
    show urlSourceErrorMessage;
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
  _Preview(ExtensionShare card, {required this.es})
    : name = card.extension.name,
      detail =
          card.source?.toString() ??
          '${card.extension.package} · ${card.extension.version}',
      custom = card.source != null,
      website = card.extension.webSite;

  _Preview.catalog(SharedCatalogDraft draft, {required this.es})
    : name = draft.identifier,
      detail = draft.version,
      custom = false,
      website = null;

  final String name, detail;
  final String? website;
  final bool custom;
  final bool es;

  @override
  Widget build(BuildContext context) {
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
          SourceIcon(name, null, enabled: false, webSite: website, size: 44),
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
                name,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                detail,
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
    this.importer = const UrlSourceImporter(),
  });
  final String wire;
  final bool es, mine;
  final UrlSourceImporter importer;

  @override
  State<SharedExtensionCard> createState() => _SharedExtensionCardState();
}

class _SharedExtensionCardState extends State<SharedExtensionCard> {
  late final _draft = SharedCatalogDraft.read(widget.wire);
  late final _preview = ExtensionShare.read(widget.wire);
  DiscoverCancellation? _request;
  String? _error, _installedPackage;
  String t(String a, String b) => widget.es ? a : b;

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  Future<String?> _review() async {
    var address = '';
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(t('Instalar una fuente', 'Install a source')),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              t(
                'Escribe la URL de un catálogo que tengas permiso para usar. Eri comprobará sus episodios con el lector local.',
                'Enter the URL of a catalog you have permission to use. Eri will check its episodes using the local reader.',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              autofocus: true,
              autocorrect: false,
              keyboardType: TextInputType.url,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: t('URL pública del catálogo', 'Public catalog URL'),
                hintText: 'https://…',
              ),
              onChanged: (value) => address = value.trim(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('Cancelar', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, address),
            child: Text(t('Comprobar e instalar', 'Check and install')),
          ),
        ],
      ),
    );
  }

  Future<void> _install(ExtensionShare? card) async {
    if (_request != null || widget.mine) return;
    final draft = _draft;
    final address = draft == null ? null : await _review();
    if (!mounted || _request != null || (draft != null && address == null)) {
      return;
    }
    final request = DiscoverCancellation(isCurrent: () => mounted);
    setState(() {
      _request = request;
      _error = null;
    });
    try {
      if (draft != null) {
        _installedPackage = await draft.install(
          address!,
          cancellation: request,
          importer: widget.importer,
        );
      } else {
        await card!.install(cancellation: request, importer: widget.importer);
      }
    } on UrlSourceImportException catch (error) {
      _error = urlSourceErrorMessage(error.code);
    } on FormatException {
      _error = t(
        'Comprueba la dirección HTTPS del catálogo.',
        'Check the catalog HTTPS address.',
      );
    } catch (_) {
      _error = t(
        'No se pudo instalar. Comprueba la fuente y si ya existe una copia.',
        'Installation failed. Check the site and any existing copy.',
      );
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
      final draft = _draft;
      if (card == null && draft == null) {
        return Text(
          t(
            'Extensión no disponible o sin verificar.',
            'Unavailable or unverified extension.',
          ),
        );
      }
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      return Container(
        constraints: const BoxConstraints(maxWidth: 340),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (draft != null)
              _Preview.catalog(draft, es: widget.es)
            else
              _Preview(card!, es: widget.es),
            if (!widget.mine) ...[
              const Divider(height: 22),
              ValueListenableBuilder<int>(
                valueListenable: ExtensionUtils.runtimeChanges,
                builder: (context, _, child) {
                  final package = card?.extension.package ?? _installedPackage;
                  if (package != null &&
                      ExtensionUtils.alreadyInstalled(package)) {
                    return Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          size: 18,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(child: Text(t('Ya instalada', 'Installed'))),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (draft != null || card?.source != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            draft != null
                                ? t(
                                    'Esta edición requiere una URL que tú elijas.',
                                    'Choose your own URL in this edition.',
                                  )
                                : t(
                                    'Instala solo si confías en el sitio.',
                                    'Only install if you trust this site.',
                                  ),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            _error!,
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                      FilledButton.icon(
                        onPressed: _request == null
                            ? () => _install(card)
                            : null,
                        icon: _request == null
                            ? const Icon(Icons.download_rounded, size: 19)
                            : const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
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
