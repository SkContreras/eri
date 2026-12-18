import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/extension_repository.dart';

/// Attachments were matched against the message and package. They still
/// need a fresh decision on the receiving device.
Future<bool> reviewExtensionImport(
  BuildContext context, {
  required String package,
  required String script,
  required bool installed,
  bool shared = false,
  bool activation = false,
  bool editing = false,
  Uri? origin,
}) async {
  final fingerprint = sha256.convert(utf8.encode(script)).toString();
  final assets = await ExtensionRepository.fromAssets();
  final row = assets.entries
      .where(
        (r) => (r['package'] as String).toLowerCase() == package.toLowerCase(),
      )
      .firstOrNull;
  if (!context.mounted) return false;
  if (!shared &&
      row != null &&
      row['package'] == package &&
      row['sha256'] == fingerprint) {
    return true;
  }

  final reserved =
      !editing &&
      !shared &&
      (row != null || package.toLowerCase().startsWith('urlsource.'));
  final es = Localizations.localeOf(context).languageCode == 'es';
  String t(String a, String b) => es ? a : b;
  final confirmChange = installed || activation || editing;
  bool reviewed = false;
  return await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            scrollable: true,
            icon: Icon(
              reserved ? Icons.gpp_bad_outlined : Icons.shield_outlined,
              color: reserved ? Theme.of(context).colorScheme.error : null,
            ),
            title: Text(
              reserved
                  ? t('Identificador protegido', 'Protected package')
                  : t('Código sin verificar', 'Unverified code'),
            ),
            content: SizedBox(
              width: 430,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    package,
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    shared
                        ? t('Adjunto del chat', 'Chat attachment')
                        : origin?.host ?? t('Archivo local', 'Local file'),
                    textDirection: TextDirection.ltr,
                  ),
                  const SizedBox(height: 16),
                  if (reserved)
                    Text(
                      t(
                        'Este archivo intenta usar el identificador de una extensión del catálogo o de un lector integrado. Instálala desde el catálogo o agrega el sitio con su dirección.',
                        'This file uses the ID of a catalog extension or built-in reader. Install it from the catalog or add the website by address.',
                      ),
                    )
                  else ...[
                    Text(
                      t(
                        'Esta extensión ejecuta JavaScript y puede enviar datos por Internet o bloquear la aplicación. Confirma su origen y revisa el código antes de instalarla.',
                        'This extension runs JavaScript and can send data over the internet or freeze the app. Check the source and review the code before installing it.',
                      ),
                    ),
                    if (installed) ...[
                      const SizedBox(height: 12),
                      Text(
                        t(
                          'Reemplazará la copia instalada.',
                          'It will replace your installed copy.',
                        ),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      'SHA-256',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    SelectableText(
                      fingerprint,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                    ExtensionCodePreview(script: script, es: es),
                    if (confirmChange)
                      CheckboxListTile(
                        key: const ValueKey('extension-reviewed'),
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(
                          t(
                            'Revisé el código y confío en su origen.',
                            'I reviewed the code and trust its source.',
                          ),
                        ),
                        value: reviewed,
                        onChanged: (v) => update(() => reviewed = v == true),
                      ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(
                  reserved ? t('Cerrar', 'Close') : t('Cancelar', 'Cancel'),
                ),
              ),
              if (!reserved)
                FilledButton(
                  key: const ValueKey('extension-install-manual'),
                  onPressed: !confirmChange || reviewed
                      ? () => Navigator.pop(dialog, true)
                      : null,
                  child: Text(
                    activation
                        ? t('Activar', 'Enable')
                        : editing
                        ? t('Guardar', 'Save')
                        : t('Instalar', 'Install'),
                  ),
                ),
            ],
          ),
        ),
      ) ??
      false;
}

class ExtensionCodePreview extends StatelessWidget {
  const ExtensionCodePreview({
    super.key,
    required this.script,
    required this.es,
  });
  final String script;
  final bool es;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text(es ? 'Ver código' : 'View code'),
    children: [
      SizedBox(
        height: 220,
        width: double.infinity,
        child: SingleChildScrollView(
          child: SelectableText(
            script,
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
      ),
    ],
  );
}
