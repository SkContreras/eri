import 'dart:async';
import 'package:jiruhub/services/accounts/account_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/profiles/profile_book.dart';
import 'package:jiruhub/services/profiles/profile_sync.dart';
import 'package:jiruhub/views/widgets/settings/settings_category_layout.dart';

const profileColors = [
  Color(0xff6344be),
  Color(0xff166381),
  Color(0xff167056),
  Color(0xffa63b64),
  Color(0xff98511f),
  Color(0xff334260),
];

Widget _avatar(LocalProfile profile, {double radius = 23}) => CircleAvatar(
  radius: radius,
  backgroundColor: profileColors[profile.color],
  child: Text(
    profile.name.characters.first.toUpperCase(),
    style: TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.w700,
      fontSize: radius * .85,
    ),
  ),
);

Future<String> chooseEriProfile(List<LocalProfile> choices) {
  final result = Completer<String>();
  final es =
      WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'es';
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: profileColors[0],
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xff101322),
      ),
      home: ProfilePicker(
        choices: choices,
        es: es,
        onSelect: (id) {
          if (!result.isCompleted) result.complete(id);
        },
      ),
    ),
  );
  return result.future;
}

class ProfilePicker extends StatelessWidget {
  const ProfilePicker({
    super.key,
    required this.choices,
    required this.es,
    required this.onSelect,
  });
  final List<LocalProfile> choices;
  final bool es;
  final ValueChanged<String> onSelect;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  es ? '¿Quién va a ver anime?' : 'Who’s watching?',
                  style: Theme.of(context).textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 28),
                Wrap(
                  spacing: 10,
                  runSpacing: 14,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final item in choices)
                      TextButton(
                        key: ValueKey(item.id),
                        onPressed: () => onSelect(item.id),
                        style: TextButton.styleFrom(
                          foregroundColor: Theme.of(
                            context,
                          ).colorScheme.onSurface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        child: SizedBox(
                          width: 108,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _avatar(item, radius: 38),
                              const SizedBox(height: 12),
                              Text(
                                item.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class ProfileSettings extends StatelessWidget {
  const ProfileSettings({super.key, required this.es});
  final bool es;
  ProfileSync get sync => ProfileSync.shared;
  String t(String spanish, String english) => es ? spanish : english;
  String get _warning => t(
    'Quien tenga tu código puede leer, modificar o borrar la copia en la nube. Guárdalo en privado. Eri no puede recuperarlo.',
    'Anyone with your code can read, edit or delete the cloud copy. Keep it private. Eri cannot recover it.',
  );
  String get _scope => t(
    'Eri cifra tu perfil, favoritos, historial y avance. Las descargas se quedan en este equipo. Gestiona tus ajustes en Cuentas vinculadas.',
    'Eri encrypts your profile, favorites, history and progress. Downloads stay here. Manage settings in Linked accounts.',
  );
  Future<void> _edit(BuildContext context, {required bool add}) async {
    final current = sync.book.active;
    var color = add
        ? (current.color + 1) % profileColors.length
        : current.color;
    var name = add ? '' : current.name;
    final save = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(
            add
                ? t('Nuevo perfil', 'New profile')
                : t('Editar perfil', 'Edit profile'),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                initialValue: name,
                autofocus: true,
                decoration: InputDecoration(labelText: t('Nombre', 'Name')),
                maxLength: 32,
                onChanged: (value) => update(() => name = value),
              ),
              const SizedBox(height: 8),
              Wrap(
                children: [
                  for (var i = 0; i < profileColors.length; i++)
                    IconButton(
                      tooltip: 'Color ${i + 1}',
                      onPressed: () => update(() => color = i),
                      icon: CircleAvatar(
                        radius: 16,
                        backgroundColor: profileColors[i],
                        child: color == i
                            ? const Icon(
                                Icons.check,
                                size: 18,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
              if (add)
                Text(
                  t(
                    'Al volver a abrir Eri podrás elegirlo. Empezará con una biblioteca vacía.',
                    'Choose it when you reopen Eri. Its library starts empty.',
                  ),
                ),
            ],
          ),
          actions: [
            _cancel(dialog),
            FilledButton(
              onPressed: LocalProfile.validName(name)
                  ? () => Navigator.pop(dialog, true)
                  : null,
              child: Text(t('Guardar', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (save == true) await sync.edit(name, color, add: add);
  }

  Widget _cancel(BuildContext context) => TextButton(
    onPressed: () => Navigator.pop(context),
    child: Text(t('Cancelar', 'Cancel')),
  );

  Future<void> _connect(BuildContext context, {required bool link}) async {
    String value = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(
            link
                ? t('Vincular con código', 'Link with code')
                : t('Activar sincronización', 'Enable sync'),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_scope),
              const SizedBox(height: 12),
              Text(_warning),
              if (link) ...[
                const SizedBox(height: 14),
                Text(
                  t(
                    'Se combinarán ambas bibliotecas, incluidas las eliminaciones. Se usará el nombre de la nube. Para mantenerlas separadas, vincula un perfil nuevo.',
                    'Both libraries will merge, including deletions. The cloud name will be used. To keep them separate, link a new profile.',
                  ),
                ),
                TextField(
                  autocorrect: false,
                  enableSuggestions: false,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: t('Código privado', 'Private code'),
                  ),
                  onChanged: (v) => update(() => value = v.trim()),
                ),
              ],
            ],
          ),
          actions: [
            _cancel(dialog),
            FilledButton(
              onPressed: link && value.isEmpty
                  ? null
                  : () => Navigator.pop(dialog, true),
              child: Text(
                link
                    ? t('Combinar y vincular', 'Merge and link')
                    : t('Activar', 'Enable'),
              ),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await sync.connect(existing: link ? value : null);
  }

  Future<void> _showCode(BuildContext context) async {
    final code = await sync.pairCode();
    if (code == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(t('Código privado', 'Private code')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_warning),
            if (sync.managed)
              Text(
                t(
                  'De un solo uso. Generar otro código invalida el anterior.',
                  'Single use. Generating a new code replaces the previous one.',
                ),
              ),
            const SizedBox(height: 16),
            SelectableText(
              code,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (dialog.mounted) Navigator.pop(dialog);
            },
            icon: const Icon(Icons.copy),
            label: Text(t('Copiar código', 'Copy code')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('Cerrar', 'Close')),
          ),
        ],
      ),
    );
  }

  Future<void> _disconnect(BuildContext context, {required bool erase}) async {
    final title = erase
        ? t('Borrar copia de la nube', 'Delete cloud copy')
        : t('Desvincular', 'Unlink');
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(
          erase
              ? t(
                  'Se borrarán la copia y el perfil social asociado, con sus contactos, imágenes y mensajes, en todos los dispositivos. El código dejará de funcionar. Cada dispositivo conservará su biblioteca local.',
                  'This deletes the cloud copy and its linked social profile, contacts, pictures and messages on all devices and invalidates the code. Each device keeps its local library.',
                )
              : t(
                  'Guarda el código antes de continuar. Este dispositivo lo olvidará y conservará su biblioteca. La copia en la nube seguirá disponible con el código.',
                  'Save your code first. This device will forget it and keep its library. The code will still work for the cloud copy.',
                ),
        ),
        actions: [
          _cancel(dialog),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            style: erase
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(dialog).colorScheme.error,
                    foregroundColor: Theme.of(dialog).colorScheme.onError,
                  )
                : null,
            child: Text(title),
          ),
        ],
      ),
    );
    if (ok == true) await sync.disconnect(erase: erase);
  }

  Future<void> _manage(BuildContext context, Map<String, dynamic> d) async {
    final mine = d['mine'] == true;
    String value = d['label'] as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(
            mine
                ? t('Nombre del dispositivo', 'Device name')
                : t('Revocar acceso', 'Revoke access'),
          ),
          content: mine
              ? TextFormField(
                  initialValue: value,
                  maxLength: 40,
                  onChanged: (v) => update(() => value = v.trim()),
                )
              : Text(
                  t(
                    '«$value» perderá el acceso a la biblioteca compartida y al perfil social asociado. Se conservarán sus archivos locales. También se invalidará el código pendiente.',
                    '“$value” will lose access to the shared library and associated contacts. Local files remain. Any pending code will expire.',
                  ),
                ),
          actions: [
            _cancel(dialog),
            FilledButton(
              onPressed: value.isEmpty
                  ? null
                  : () => Navigator.pop(dialog, true),
              child: Text(mine ? t('Guardar', 'Save') : t('Revocar', 'Revoke')),
            ),
          ],
        ),
      ),
    );
    if (ok == true)
      await sync.refreshDevices(
        rename: mine ? value : null,
        revoke: mine ? null : d['id'] as String,
      );
  }

  String _error(String reason) => switch (reason) {
    'backup' => t(
      'Genera y guarda un código antes de desvincular el último dispositivo.',
      'Generate and save a code before unlinking your last device.',
    ),
    'revoked' => t(
      'Acceso revocado. Desvincula este dispositivo para conectarlo de nuevo.',
      'Access revoked. Unlink this device before reconnecting.',
    ),
    'expired' => t(
      'El código ya se usó o fue reemplazado. Genera otro en un dispositivo conectado.',
      'Code already used or replaced. Generate a new one on a linked device.',
    ),
    'devices_full' => t(
      'Máximo de 12 dispositivos. Desvincula uno para continuar.',
      'Limit of 12 devices. Unlink one first.',
    ),
    'missing_device' => t(
      'El dispositivo ya no está vinculado. Actualiza la lista.',
      'Device already unlinked. Refresh the list.',
    ),
    'secure' => t(
      'Desbloquea el almacén seguro del dispositivo y reintenta.',
      'Unlock the device keychain and retry.',
    ),
    'cleanup' => t(
      'Desvinculado. No se pudo quitar el código del almacén seguro.',
      'Unlinked. Could not remove the code from the keychain.',
    ),
    'invalid' => t('Revisa el código completo.', 'Check the full code.'),
    'missing' => t(
      'No se encontró la copia. Revisa el código o desvincula el perfil.',
      'Cloud copy not found. Check the code or unlink the profile.',
    ),
    'capacity' => t(
      'Se alcanzó el límite de perfiles en la nube.',
      'The cloud profile limit has been reached.',
    ),
    'size' => t(
      'La biblioteca supera el límite de sincronización.',
      'Library exceeds the sync limit.',
    ),
    'conflict' => t(
      'Otro dispositivo hizo cambios. Sincroniza de nuevo.',
      'Changes on another device. Sync again.',
    ),
    'corrupt' => t(
      'No se pudo verificar la biblioteca. Sincronización en pausa.',
      'Could not verify library. Sync paused.',
    ),
    'offline' => t(
      'Sin conexión con la nube. Se conservan tus datos locales.',
      'Cannot reach the cloud. Local data is preserved.',
    ),
    _ => t(
      'No se pudo completar la operación local.',
      'Could not complete the local operation.',
    ),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([sync, AccountLibrary.shared]),
    builder: (context, _) {
      final library = AccountLibrary.shared;
      final book = sync.book;
      final active = book.active;
      final last = sync.lastSync;
      final colors = Theme.of(context).colorScheme;
      final status = sync.busy
          ? t('Procesando…', 'Working…')
          : !sync.enabled
          ? t('Solo en este dispositivo', 'On this device only')
          : sync.pending
          ? t('Cambios por sincronizar', 'Sync pending')
          : last == null
          ? t('Vinculado', 'Linked')
          : '${t("Última sincronización", "Last sync")} · ${MaterialLocalizations.of(context).formatShortDate(last)} · ${TimeOfDay.fromDateTime(last).format(context)}';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSection(
            leading: _avatar(active),
            title: active.name,
            subTitle: t(
              'Perfil activo. Si tienes varios, podrás elegir al abrir Eri.',
              'Active profile. Choose between profiles when you open Eri.',
            ),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (book.profiles.length > 1)
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final item in book.profiles)
                        Chip(
                          avatar: _avatar(item, radius: 12),
                          label: Text(
                            item.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      onPressed: sync.busy
                          ? null
                          : () => _edit(context, add: false),
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(t('Editar', 'Edit')),
                    ),
                    TextButton.icon(
                      onPressed: sync.busy
                          ? null
                          : () => _edit(context, add: true),
                      icon: const Icon(Icons.person_add_alt),
                      label: Text(t('Nuevo perfil', 'New profile')),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (library.bound)
            SettingsSection(
              icon: library.active && library.problem == null
                  ? Icons.cloud_done_outlined
                  : Icons.cloud_off_outlined,
              title: t('Biblioteca de tu cuenta', 'Account library'),
              subTitle: library.mismatch
                  ? t(
                      'Este perfil pertenece a otra cuenta. Crea un perfil para la nueva sesión.',
                      'This profile belongs to another account. Create a profile for the new session.',
                    )
                  : !library.active
                  ? t(
                      'Inicia sesión con la misma cuenta en Cuentas vinculadas.',
                      'Sign in with the same account under Linked accounts.',
                    )
                  : library.problem != null
                  ? (library.problem == 'size' || library.problem == 'corrupt'
                        ? _error(library.problem!)
                        : t(
                            'Cambios pendientes. Eri volverá a intentarlo.',
                            'Changes pending. Eri will retry.',
                          ))
                  : library.pending || library.busy
                  ? t('Actualizando…', 'Updating…')
                  : t('Al día', 'Up to date'),
              content: Text(
                t(
                  'Tus favoritos, historial y progreso se recuperan al iniciar sesión. Las descargas solo están en este dispositivo.',
                  'Favorites, history and progress are restored on sign-in. Downloads stay on this device.',
                ),
              ),
            )
          else
            SettingsSection(
              icon: sync.enabled
                  ? Icons.cloud_done_outlined
                  : Icons.cloud_outlined,
              title: t('Biblioteca cifrada', 'Encrypted library'),
              subTitle: status,
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (sync.busy) const LinearProgressIndicator(),
                  if (!sync.enabled)
                    Text(
                      t(
                        'Inicia sesión en Cuentas vinculadas para guardar tu biblioteca automáticamente. Los códigos son opcionales.',
                        'Sign in under Linked accounts to restore your library automatically. Codes are optional for profiles without an account.',
                      ),
                    ),
                  else
                    Text(_scope),
                  if (sync.enabled && sync.code != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        t(
                          'Usa «Ver código» para vincular otro dispositivo. Cada código nuevo sustituye al anterior.',
                          'Use “Show code” to link another device. Each new code replaces the previous one.',
                        ),
                      ),
                    ),
                  if (sync.problem != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _error(sync.problem!),
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!sync.ready)
                        TextButton(
                          onPressed: sync.busy ? null : sync.start,
                          child: Text(t('Reintentar', 'Retry')),
                        )
                      else if (!sync.enabled) ...[
                        FilledButton(
                          onPressed: sync.busy
                              ? null
                              : () => _connect(context, link: false),
                          child: Text(
                            t('Activar sincronización', 'Enable sync'),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: sync.busy
                              ? null
                              : () => _connect(context, link: true),
                          child: Text(
                            t('Vincular con código', 'Link with code'),
                          ),
                        ),
                      ] else ...[
                        if (sync.problem != null)
                          FilledButton(
                            onPressed: sync.busy ? null : () => sync.syncNow(),
                            child: Text(t('Reintentar', 'Retry')),
                          ),
                        if (sync.code != null)
                          OutlinedButton(
                            onPressed: sync.busy
                                ? null
                                : () => _showCode(context),
                            child: Text(t('Ver código', 'Show code')),
                          ),
                        TextButton(
                          onPressed: sync.busy
                              ? null
                              : () => _disconnect(context, erase: false),
                          child: Text(t('Desvincular', 'Unlink')),
                        ),
                        if (sync.canErase)
                          TextButton(
                            onPressed: sync.busy
                                ? null
                                : () => _disconnect(context, erase: true),
                            style: TextButton.styleFrom(
                              foregroundColor: colors.error,
                            ),
                            child: Text(
                              t('Borrar copia de la nube', 'Delete cloud copy'),
                            ),
                          ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          if (sync.managed) ...[
            const SizedBox(height: 12),
            SettingsSection(
              icon: Icons.devices_outlined,
              title: t('Dispositivos', 'Devices'),
              subTitle: t(
                'Conexiones a esta biblioteca. Revocar acceso conserva los archivos descargados en ese equipo.',
                'Devices linked to this library. Revoking access keeps files downloaded on that device.',
              ),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OutlinedButton.icon(
                    onPressed: sync.busy ? null : () => sync.refreshDevices(),
                    icon: const Icon(Icons.refresh),
                    label: Text(t('Ver dispositivos', 'Show devices')),
                  ),
                  for (final d in sync.devices)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        (d['label'] as String) +
                            (d['mine'] == true
                                ? t(' · Este equipo', ' · This device')
                                : ''),
                      ),
                      subtitle: Text(
                        DateTime.parse(
                          d['seen'] as String,
                        ).toLocal().toString().split('.').first,
                      ),
                      trailing: IconButton(
                        tooltip: d['mine'] == true
                            ? t('Renombrar', 'Rename')
                            : t('Revocar acceso', 'Revoke access'),
                        onPressed: sync.busy ? null : () => _manage(context, d),
                        icon: Icon(
                          d['mine'] == true
                              ? Icons.edit_outlined
                              : Icons.link_off,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}
