import 'dart:io' show Platform;

import 'package:jiruhub/services/community/links.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/accounts/account_preferences.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/widgets/settings/settings_category_layout.dart';
import 'package:jiruhub/views/community/profile_now_playing.dart';
import 'link_tv_dialog.dart';
import 'profile_settings.dart' show profileColors;

String contactProblem(String? key, bool es) {
  String t(String a, String b) => es ? a : b;
  return switch (key) {
    'unknown' => t(
      'No se encontró ese perfil. Revisa el alias o el enlace.',
      'Profile not found. Check the alias or link.',
    ),
    'taken' => t(
      'Ese alias ya está en uso. Prueba otro.',
      'This alias is taken. Try another one.',
    ),
    'invalid' => t(
      'Revisa los datos e inténtalo de nuevo.',
      'Check the information and try again.',
    ),
    'conflict' => t(
      'Tu perfil cambió en otro dispositivo. Vuelve a abrir el editor para revisar los cambios.',
      'Your profile changed on another device. Reopen the editor to review changes.',
    ),
    'crossed' => t(
      'Ya recibiste una solicitud de esta persona. Actualiza para aceptarla.',
      'This person already sent a request. Refresh to accept it.',
    ),
    'changed' => t(
      'El contacto o la invitación cambió. Actualiza la lista.',
      'Contact or invitation changed. Refresh the list.',
    ),
    'slow' => t(
      'Espera unos segundos antes de reintentar.',
      'Wait a few seconds before trying again.',
    ),
    'not_friends' => t(
      'Solo puedes invitar a amistades confirmadas.',
      'Invite accepted friends only.',
    ),
    'capacity' => t(
      'Se alcanzó el límite de contactos.',
      'Contact limit reached.',
    ),
    'provider' => t(
      'Este proveedor aún no está habilitado en Eri.',
      'This provider is not yet enabled in Eri.',
    ),
    'inactive' => t(
      'Activa tu perfil social para continuar.',
      'Enable your social profile to continue.',
    ),
    'login' => t(
      'La sesión ha caducado. Inicia sesión de nuevo.',
      'Session expired. Sign in again.',
    ),
    'revoked' => t(
      'Se revocó el acceso desde otro dispositivo.',
      'Access was revoked on another device.',
    ),
    'ended' => t('La sala ya terminó.', 'This room has ended.'),
    'secure_storage' => t(
      'Eri no pudo acceder al llavero del sistema. Desbloquéalo y vuelve a abrir Eri desde el menú de aplicaciones.',
      'Eri could not access the system keyring. Unlock it and reopen Eri from your applications menu.',
    ),
    'login_listener' => t(
      'No se pudo recibir la respuesta del navegador. Cierra otros intentos de inicio de sesión en Eri y vuelve a intentarlo.',
      'Could not listen for the browser response. Close any other sign-in attempts in Eri and try again.',
    ),
    'browser' => t(
      'No se pudo abrir el navegador.',
      'Could not open the browser.',
    ),
    _ => t(
      'No se pudo completar la solicitud. Vuelve a intentarlo.',
      'Could not complete the request. Try again.',
    ),
  };
}

enum CommunityPanel { all, account, friends }

class CommunitySettings extends StatelessWidget {
  const CommunitySettings({
    super.key,
    required this.es,
    this.panel = CommunityPanel.all,
  });
  final CommunityPanel panel;
  final bool es;
  Community get c => Community.shared;
  String t(String a, String b) => es ? a : b;
  Future<bool> confirm(
    BuildContext context,
    String title,
    String details,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(details),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(t('Cancelar', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: Text(t('Confirmar', 'Confirm')),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> request(BuildContext context) async {
    var code = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(t('Añadir amigo', 'Add friend')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                t(
                  'El destinatario podrá consultar tu perfil social.',
                  'The recipient will be able to view your social profile.',
                ),
              ),
              TextField(
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                maxLength: 140,
                decoration: InputDecoration(
                  labelText: t('Alias, enlace o código', 'Alias, link or code'),
                ),
                onChanged: (v) =>
                    update(() => code = EriLink.friendTarget(v) ?? ''),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(t('Cancelar', 'Cancel')),
            ),
            FilledButton(
              onPressed: code.isNotEmpty && code != c.code
                  ? () => Navigator.pop(d, true)
                  : null,
              child: Text(t('Enviar solicitud', 'Send request')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await c.act('request', {'target': code});
  }

  Future<void> remove(BuildContext context, Json person) async {
    if (person['kind'] == 'friend' &&
        !await confirm(
          context,
          t('Eliminar amistad', 'Remove friend'),
          t(
            'Se borrarán la conversación y las invitaciones entre ambos.',
            'Your conversation and invitations will be removed for both of you.',
          ),
        )) {
      return;
    }
    await c.act('remove', {'target': person['code'], 'kind': person['kind']});
  }

  Widget row(BuildContext context, Json person) {
    final kind = person['kind'];
    final state = kind == 'sent'
        ? t('Solicitud enviada', 'Request sent')
        : kind == 'received'
        ? t('Quiere ser tu amigo', 'Wants to be friends')
        : switch (person['online']) {
            true => t('En línea', 'Online'),
            false => t('Sin conexión', 'Offline'),
            _ => t('Amigo', 'Friend'),
          };
    final name = person['name'] as String;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: profileColors[person['color'] as int],
                child: Text(
                  name.characters.first.toUpperCase(),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      state,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: person['online'] == true
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              if (kind == 'received')
                IconButton(
                  tooltip: t('Aceptar', 'Accept'),
                  onPressed: c.busy
                      ? null
                      : () => c.act('accept', {'target': person['code']}),
                  icon: const Icon(Icons.check_circle_outline),
                ),
              IconButton(
                tooltip: kind == 'friend'
                    ? t('Eliminar amistad', 'Remove friend')
                    : kind == 'sent'
                    ? t('Cancelar', 'Cancel')
                    : t('Rechazar', 'Decline'),
                onPressed: c.busy ? null : () => remove(context, person),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          if (person['room'] != null) ...[
            Text(
              t(
                'Abre la campana de la barra superior para unirte a la sala.',
                'Open the bell in the top bar to join the room.',
              ),
            ),
            TextButton(
              onPressed: c.busy
                  ? null
                  : () => c.act('dismiss', {
                      'target': person['code'],
                      'room': person['room'],
                    }),
              child: Text(t('Descartar', 'Dismiss')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _automatic(BuildContext context, String owner) {
    final service = AccountPreferences.shared;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          service.otherOwner || service.failed
              ? Icons.cloud_off_outlined
              : Icons.cloud_done_outlined,
        ),
        title: Text(t('Guardado automático', 'Automatic saving')),
        subtitle: Text(
          service.otherOwner
              ? t(
                  'Este perfil pertenece a otra cuenta. Crea otro en Ajustes → Perfiles para usar esta sesión.',
                  'This profile belongs to another account. Create a new one under Profiles.',
                )
              : service.failed
              ? t(
                  'No se pudo actualizar. Eri volverá a intentarlo automáticamente.',
                  'Could not update. Eri will retry automatically.',
                )
              : service.paused
              ? t(
                  'Has pausado los ajustes y servicios. Tu biblioteca se sigue guardando.',
                  'Preferences and services are paused. Your library is still saved.',
                )
              : t(
                  'Tus ajustes, servicios vinculados y extensiones oficiales se guardan en tu cuenta. Las descargas se quedan en este equipo.',
                  'Preferences, linked services and official extensions are saved to your account. Downloads stay on this device.',
                ),
        ),
        trailing: service.paused && !service.otherOwner
            ? TextButton(
                onPressed: () => service.enable(owner),
                child: Text(t('Reanudar', 'Resume')),
              )
            : null,
      ),
    );
  }

  Widget _account(BuildContext context) => SettingsSection(
    icon: Icons.account_circle_outlined,
    title: t('Cuenta de Eri', 'Eri account'),
    subTitle: c.provider == null
        ? t(
            'Al iniciar sesión se guardan tu biblioteca, ajustes y extensiones. Los accesos a AniList, TMDB y AnimeThemes se cifran en Supabase Vault y estarán disponibles en tus dispositivos. Las descargas se quedan en este equipo.',
            'Signing in saves your library, preferences and extensions. AniList, TMDB and AnimeThemes access is encrypted in Supabase Vault for your devices. Downloads stay here.',
          )
        : t(
            'Sesión con ${c.provider}. La actividad de Discord se configura por separado.',
            'Signed in with ${c.provider}. Discord activity has its own settings.',
          ),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (c.busy) const LinearProgressIndicator(),
        if (c.accountId case final id?) _automatic(context, id),
        if (c.problem != null)
          Text(
            contactProblem(c.problem, es),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (c.signingIn)
              TextButton(
                onPressed: c.cancel,
                child: Text(t('Cancelar inicio de sesión', 'Cancel sign-in')),
              )
            else if (c.provider == null) ...[
              for (final p in ['Google', 'Discord'])
                OutlinedButton(
                  onPressed: c.busy ? null : () => c.login(p.toLowerCase()),
                  child: Text(t('Entrar con $p', 'Sign in with $p')),
                ),
            ] else
              TextButton(
                onPressed: c.busy ? null : c.logout,
                child: Text(t('Cerrar sesión', 'Sign out')),
              ),
            if (!c.signingIn &&
                (Platform.isLinux || Platform.isWindows || Platform.isMacOS))
              OutlinedButton.icon(
                icon: const Icon(Icons.tv_rounded),
                label: Text(t('Vincular TV', 'Link TV')),
                onPressed: c.busy
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        barrierDismissible: false,
                        builder: (_) => LinkTvDialog(es: es),
                      ),
              ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) => panel == CommunityPanel.account
        ? _account(context)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (panel == CommunityPanel.all) ...[
                _account(context),
                const SizedBox(height: 12),
              ],
              SettingsSection(
                icon: Icons.people_outline,
                title: t('Amigos', 'Friends'),
                subTitle: !c.available
                    ? t(
                        'Inicia sesión en Cuentas vinculadas o activa la sincronización en Perfiles.',
                        'Sign in under Linked accounts or enable sync under Profiles.',
                      )
                    : c.linked
                    ? t(
                        'Comparte el enlace de tu perfil. El código privado de sincronización da acceso a tu biblioteca.',
                        'Share your profile link. Keep the private library pairing code to yourself.',
                      )
                    : t(
                        'Al activar tu perfil social se guardan tu nombre y color en la nube. Solo tus contactos aceptados pueden invitarte a una sala.',
                        'Enabling your social profile saves your name and color in the cloud. Only accepted friends can invite you to a room.',
                      ),
                content: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (panel == CommunityPanel.friends && c.busy)
                      const LinearProgressIndicator(),
                    if (panel == CommunityPanel.friends && c.problem != null)
                      Text(
                        contactProblem(c.problem, es),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    if (!c.available)
                      Text(
                        t(
                          'La visibilidad está desactivada por defecto.',
                          'Visibility is off by default.',
                        ),
                      )
                    else if (!c.linked)
                      FilledButton(
                        onPressed: c.busy ? null : c.enable,
                        child: Text(
                          t('Activar perfil social', 'Enable social profile'),
                        ),
                      )
                    else ...[
                      Text(
                        c.name!,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SelectableText(
                            c.shareUrl!,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 18,
                              letterSpacing: 1,
                            ),
                          ),
                          IconButton(
                            tooltip: t(
                              'Copiar enlace de amistad',
                              'Copy friend link',
                            ),
                            onPressed: () => Clipboard.setData(
                              ClipboardData(text: c.shareUrl!),
                            ),
                            icon: const Icon(Icons.copy_outlined),
                          ),
                          IconButton(
                            tooltip: t('Actualizar', 'Refresh'),
                            onPressed: c.busy ? null : c.refresh,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: c.visible,
                        onChanged: c.busy
                            ? null
                            : (v) => c.act('visible', {'show': v}),
                        title: Text(t('Mostrarme en línea', 'Show me online')),
                        subtitle: Text(
                          t(
                            'Solo para amigos. El estado caduca al dejar de usar Eri.',
                            'Friends only. Your status expires when you stop using Eri.',
                          ),
                        ),
                      ),
                      if (c.activity.bound)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.graphic_eq_rounded),
                          title: Text(t('Mi actividad', 'My activity')),
                          subtitle: Text(t(
                            'Elige si tus amigos ven el anime o la música que reproduces.',
                            'Choose if friends see the anime or music you play.',
                          )),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => showActivitySettings(context, c, es),
                        ),
                      FilledButton.icon(
                        onPressed: c.busy ? null : () => request(context),
                        icon: const Icon(Icons.person_add_alt),
                        label: Text(t('Añadir amigo', 'Add friend')),
                      ),
                      for (final item in c.contacts) row(context, item),
                      const Divider(),
                      TextButton(
                        onPressed: c.busy ? null : c.enable,
                        child: Text(
                          t(
                            'Actualizar nombre y color',
                            'Update name and color',
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: c.busy
                            ? null
                            : () async {
                                if (await confirm(
                                  context,
                                  t(
                                    'Eliminar perfil social',
                                    'Delete social profile',
                                  ),
                                  t(
                                    'Se borrarán tus fotos de perfil, amistades, solicitudes, invitaciones y conversaciones. Tu biblioteca se conservará.',
                                    'Deletes your profile photos, friends, requests, invitations and conversations. Your library will be retained.',
                                  ),
                                )) {
                                  await c.act('delete_card');
                                }
                              },
                        child: Text(
                          t('Eliminar perfil social', 'Delete social profile'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
  );
}
