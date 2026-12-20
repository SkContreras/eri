import 'dart:io';

import 'package:extended_image/extended_image.dart' show cacheImageFolderName;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/views/dialogs/review_extension_import.dart';
import 'package:jiruhub/services/community/extension_share.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart' show newPartyKey;
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/image_request_identity.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';

import 'forum_actions.dart' show forumError;
import 'profile_art.dart';

/// OS links only select a digest in the bundled official catalog. The shared
/// card verifies those bytes and asks for confirmation before installing.
Future<void> openCatalogExtension(
  BuildContext context,
  String reference, {
  required bool es,
}) async {
  final wire = await ExtensionShare.catalogWire(reference);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(es ? 'Extensiones de Eri' : 'Eri extensions'),
      content: SizedBox(
        width: 352,
        child: wire == null
            ? Text(
                es
                    ? 'Esta versión no está en el catálogo de tu aplicación. Actualiza Eri o importa el archivo descargado.'
                    : 'This version is missing from your catalog. Update Eri or import the downloaded file.',
              )
            : SharedExtensionCard(wire: wire, es: es, mine: false),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(es ? 'Cerrar' : 'Close'),
        ),
      ],
    ),
  );
}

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
        'Revisa que la extensión esté aprobada, use un sitio HTTPS público y no supere 512 KiB.',
        'Check that the extension is approved, uses a public HTTPS site and is at most 512 KiB.',
      ),
    );
    return;
  }
  if (!context.mounted || owner != c.code) return;
  final script = card.attachedScript;
  final target = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(t('Compartir extensión', 'Share extension')),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
          child: SizedBox(
            width: 352,
            child: _Preview(
              card: card.attachment == null ? card : null,
              draft: card.attachment,
              es: es,
              mine: true,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 4, 22, 10),
          child: Text(
            card.attachment != null
                ? t(
                    'Al elegir un amigo enviarás el archivo JavaScript completo. Comprueba que tienes permiso y que no incluye claves, contraseñas ni enlaces privados.',
                    'Selecting a friend sends the entire JavaScript file. Check that you have permission and it contains no keys, passwords or private links.',
                  )
                : t(
                    'Se enviarán el nombre y esta dirección pública. Comprueba que puedas compartirla.',
                    'The name and public address will be sent. Check that you can share this address.',
                  ),
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
        ),
        if (script != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: ExtensionCodePreview(script: script, es: es),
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
  if (!context.mounted || target == null || owner != c.code) return;
  try {
    if (owner != c.code || !c.friends.any((f) => f['code'] == target)) {
      throw const SyncFailure('inactive');
    }
    if (script == null) {
      await c.thread(target, send: card.message, clientId: newPartyKey());
    } else {
      await c.sendExtension(
        target,
        message: card.message,
        script: script,
        clientId: newPartyKey(),
      );
    }
    notice(t('Extensión compartida', 'Extension shared'));
  } catch (e) {
    notice(forumError(e, es));
  }
}

/// Read only the existing disk cache for a locally verified catalog entry.
/// A name or URL supplied by a sender must never choose a logo.
class _CatalogLogo extends StatefulWidget {
  const _CatalogLogo(this.card, this.size);
  final ExtensionShare card;
  final double size;
  @override
  State<_CatalogLogo> createState() => _CatalogLogoState();
}

class _CatalogLogoState extends State<_CatalogLogo> {
  late final _file = _cached();

  Future<File?> _cached() async {
    final ext = widget.card.extension;
    final url = ext.icon;
    if (url == null || url.isEmpty || SourceIcon.local(ext.package)) {
      return null;
    }
    try {
      final file = File(
        path.join(
          (await getTemporaryDirectory()).path,
          cacheImageFolderName,
          imageRequestCacheKey(url, null),
        ),
      );
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file &&
          await file.length() <= 1024 * 1024) {
        return file;
      }
    } catch (_) {
      // A cache miss or cleanup leaves the built-in symbol available.
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final ext = widget.card.extension;
    final local = SourceIcon(
      ext.name,
      null,
      enabled: false,
      webSite: ext.webSite,
      size: widget.size,
    );
    return FutureBuilder<File?>(
      future: _file,
      builder: (_, snapshot) {
        final file = snapshot.data;
        if (file == null) return local;
        return Image.file(
          file,
          fit: BoxFit.contain,
          cacheWidth: 120,
          errorBuilder: (_, _, _) => local,
        );
      },
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    this.card,
    this.draft,
    required this.es,
    required this.mine,
    this.time,
    this.footer,
  });
  final ExtensionShare? card;
  final ExtensionAttachment? draft;
  final bool es, mine;
  final String? time;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ext = card?.extension;
    final catalog = card != null && card!.source == null;
    final accent = mine ? colors.primary : colors.secondary;
    final title = ext?.name ?? draft!.name;
    final label = catalog
        ? (es ? 'Extensión del catálogo' : 'Catalog extension')
        : draft != null
        ? (es ? 'Extensión compartida' : 'Shared extension')
        : (es ? 'Fuente personalizada' : 'Custom source');
    final version = catalog ? ext!.version : draft?.version;
    final subtitle = draft != null
        ? '${draft!.host} · JS · ${(draft!.size / 1024).ceil()} KiB'
        : card!.source?.toString() ??
              Uri.tryParse(ext!.webSite)?.host ??
              ext!.package;
    return Container(
      constraints: const BoxConstraints(maxWidth: 352),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: .30)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              accent.withValues(alpha: mine ? .15 : .10),
              colors.surfaceContainerHigh,
            ),
            colors.surfaceContainerHigh,
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.extension_rounded, size: 16, color: accent),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (time != null) ...[
                const SizedBox(width: 6),
                Text(
                  time!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final small = constraints.maxWidth < 245;
              final size = small ? 42.0 : 52.0;
              return Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(size / 4),
                    child: Container(
                      width: size,
                      height: size,
                      color: Color.alphaBlend(
                        accent.withValues(alpha: .12),
                        colors.surface,
                      ),
                      child: catalog
                          ? _CatalogLogo(card!, size)
                          : Icon(
                              Icons.language_rounded,
                              size: size * .6,
                              color: accent,
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: small ? 16 : 19,
                                height: 1.18,
                                color: colors.onSurface,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (version != null)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.onSurface.withValues(
                                    alpha: .09,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    version,
                                    textDirection: TextDirection.ltr,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          textDirection: TextDirection.ltr,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
          if (footer != null) ...[const SizedBox(height: 13), footer!],
        ],
      ),
    );
  }
}

class SharedExtensionCard extends StatefulWidget {
  const SharedExtensionCard({
    super.key,
    required this.wire,
    required this.es,
    required this.mine,
    this.time,
    this.community,
    this.target,
    this.messageId,
    this.importer = const UrlSourceImporter(),
  });
  final String wire;
  final bool es, mine;
  final String? time;
  final UrlSourceImporter importer;
  final Community? community;
  final String? target;
  final int? messageId;

  @override
  State<SharedExtensionCard> createState() => _SharedExtensionCardState();
}

class _SharedExtensionCardState extends State<SharedExtensionCard> {
  late Future<ExtensionShare?> _preview = ExtensionShare.read(widget.wire);
  DiscoverCancellation? _request;
  String? _error;
  String t(String a, String b) => widget.es ? a : b;

  @override
  void didUpdateWidget(SharedExtensionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wire != widget.wire ||
        oldWidget.mine != widget.mine ||
        oldWidget.community != widget.community ||
        oldWidget.target != widget.target ||
        oldWidget.messageId != widget.messageId) {
      _request?.cancel();
      _request = null;
      _error = null;
      _preview = ExtensionShare.read(widget.wire);
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  Future<void> _install(
    ExtensionShare? card,
    ExtensionAttachment? draft, {
    bool inspect = false,
  }) async {
    if (_request != null || widget.mine) return;
    final community = widget.community;
    final target = widget.target;
    final messageId = widget.messageId;
    final owner = community?.code;
    final request = DiscoverCancellation(
      isCurrent: () =>
          mounted &&
          (draft == null ||
              (community?.code == owner &&
                  community != null &&
                  community.friends.any((friend) => friend['code'] == target))),
    );
    setState(() {
      _request = request;
      _error = null;
    });
    try {
      if (draft != null) {
        if (community == null ||
            owner == null ||
            target == null ||
            messageId == null) {
          throw const SyncFailure('unavailable');
        }
        await draft.install(
          cancellation: request,
          download: () => community.readExtension(target, messageId),
          // Only the explicit Install button grants consent for this digest.
          // Preview is optional and cannot authorize a later, different file.
          review: (script) => !inspect
              ? Future.value(true)
              : reviewExtensionImport(
                  context,
                  package: draft.identifier,
                  script: script,
                  installed: false,
                  shared: true,
                ),
        );
      } else {
        await card!.install(cancellation: request, importer: widget.importer);
      }
    } catch (error) {
      if (request.cancelled) return;
      _error = switch (error) {
        UrlSourceImportException(
          code: 'empty_catalog' || 'no_episodes' || 'unsupported',
        ) =>
          t(
            'Eri no pudo extraer el catálogo. Revisa la dirección.',
            'Eri could not read the catalog. Check the address.',
          ),
        UrlSourceImportException(code: 'blocked') => t(
          'El sitio ha bloqueado la consulta.',
          'The site blocked this request.',
        ),
        SyncFailure(reason: 'unavailable' || 'not_friends') => t(
          'El archivo ya no está disponible. Pide que te lo reenvíen.',
          'The file is no longer available. Ask the sender to share it again.',
        ),
        FormatException() => t(
          'La copia no coincide con la versión compartida. No se instaló.',
          'The copy did not match the shared version. Nothing was installed.',
        ),
        ExtensionAlreadyInstalled() => t(
          'Ya existe una copia en este equipo.',
          'A copy already exists on this device.',
        ),
        _ => t(
          'No se pudo instalar. Revisa la fuente e inténtalo de nuevo.',
          'Installation failed. Check the source and try again.',
        ),
      };
    } finally {
      if (mounted && identical(_request, request)) {
        setState(() => _request = null);
      }
    }
  }

  Widget _actions(
    ExtensionShare? card,
    ExtensionAttachment? draft,
  ) => ValueListenableBuilder<int>(
    valueListenable: ExtensionUtils.runtimeChanges,
    builder: (context, _, child) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final package = card?.extension.package ?? draft!.identifier;
      if (ExtensionUtils.alreadyInstalled(package)) {
        final matches = ExtensionUtils.matchesInstalledScript(
          package,
          draft?.digest ?? card!.scriptDigest,
        );
        final active = matches && ExtensionUtils.isEnabled(package);
        return Row(
          children: [
            Icon(
              !matches
                  ? Icons.info_outline_rounded
                  : active
                  ? Icons.check_circle_rounded
                  : Icons.pause_circle_outline,
              color: colors.secondary,
              size: 18,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                !matches
                    ? t(
                        'Ya tienes otra copia de esta extensión. Se conserva tu archivo.',
                        'You have a different copy of this extension. Your file is unchanged.',
                      )
                    : active
                    ? t('Ya instalada', 'Installed')
                    : t(
                        'Ya instalada. Actívala en Extensiones.',
                        'Installed. Enable it in Extensions.',
                      ),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.secondary,
                ),
              ),
            ),
          ],
        );
      }
      final busy = _request != null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (draft != null) ...[
            Text(
              t(
                'JavaScript sin verificar. Puede enviar datos por Internet o bloquear Eri. Instala solo si confías en su origen.',
                'Unverified JavaScript can send data over the internet or freeze Eri. Install only if you trust its source.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => _install(card, draft, inspect: true),
              child: Text(t('Revisar código', 'Review code')),
            ),
          ],
          if (card?.source != null) ...[
            Text(
              t(
                'Instala solo si confías en este sitio. Eri comprobará el catálogo.',
                'Only install if you trust this site. Eri will check its catalog.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (_error != null) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
            ),
            const SizedBox(height: 8),
          ],
          FilledButton.icon(
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
              minimumSize: const Size(0, 40),
            ),
            onPressed: busy ? null : () => _install(card, draft),
            icon: busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_rounded, size: 19),
            label: Text(
              busy
                  ? t('Comprobando…', 'Checking…')
                  : _error == null
                  ? t('Instalar', 'Install')
                  : t('Reintentar instalación', 'Retry installation'),
            ),
          ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<ExtensionShare?>(
    future: _preview,
    builder: (context, snapshot) {
      final draft = ExtensionAttachment.read(widget.wire);
      if (draft == null && snapshot.connectionState != ConnectionState.done) {
        return const SizedBox(
          width: 352,
          height: 94,
          child: Center(child: CircularProgressIndicator()),
        );
      }
      final card = draft == null ? snapshot.data : null;
      if (card == null && draft == null) {
        return Container(
          constraints: const BoxConstraints(maxWidth: 352),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Icon(Icons.extension_off_rounded, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  t(
                    'No se pudo verificar la extensión. Pide que te la vuelvan a compartir desde Eri actualizada.',
                    'Unable to verify this extension. Ask the sender to share it again from an updated Eri.',
                  ),
                ),
              ),
              if (widget.time != null)
                Text(
                  widget.time!,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
            ],
          ),
        );
      }
      return _Preview(
        card: card,
        draft: draft,
        es: widget.es,
        mine: widget.mine,
        time: widget.time,
        footer: widget.mine ? null : _actions(card, draft),
      );
    },
  );
}
