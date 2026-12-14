import 'dart:async';
import 'dart:io';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart'
    show contactProblem;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/views/pages/settings/profile_settings.dart'
    show profileColors;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class WatchPartyButton extends StatelessWidget {
  const WatchPartyButton({super.key, required this.session});
  final PartySession session;

  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: session.changes,
    builder: (context, _) {
      final problem = const {
        PartyPhase.mismatch,
        PartyPhase.reconnecting,
        PartyPhase.failed,
        PartyPhase.unavailable,
        PartyPhase.full,
        PartyPhase.capacity,
      }.contains(session.phase);
      return Material(
        type: MaterialType.transparency,
        child: IconButton(
          tooltip: 'Watch Party',
          icon: Icon(
            problem ? Icons.sync_problem_rounded : Icons.groups_rounded,
            color: problem
                ? Colors.amber
                : session.active
                ? const Color(0xff74e4ce)
                : Colors.white,
          ),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => WatchPartyDialog(
              session: session,
              es: JiruHubStorage.getSetting(SettingKey.language) == 'es',
            ),
          ),
        ),
      );
    },
  );
}

enum _Mode { internet, local, join, remote }

class WatchPartyDialog extends StatefulWidget {
  const WatchPartyDialog({super.key, required this.session, required this.es});
  final PartySession session;
  final bool es;
  @override
  State<WatchPartyDialog> createState() => _WatchPartyDialogState();
}

class _WatchPartyDialogState extends State<WatchPartyDialog> {
  PartySession get room => widget.session;
  _Mode mode = partyOnline ? _Mode.internet : _Mode.local;
  final input = TextEditingController();
  List<InternetAddress>? networks;
  InternetAddress? chosen;
  String? warning;
  bool copied = false, reveal = false, shareProfile = false;
  String t(String es, String en) => widget.es ? es : en;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> createLocal() async {
    if (networks == null) {
      setState(() {
        networks = [];
        warning = null;
      });
      List<InternetAddress> found;
      try {
        found = await PartySession.networks();
      } catch (_) {
        found = [];
      }
      if (!mounted || mode != _Mode.local || room.active) return;
      if (found.isEmpty) {
        setState(() {
          networks = null;
          warning = t(
            'Conéctate a una red local y vuelve a intentarlo.',
            'Connect to a local network and try again.',
          );
        });
        return;
      }
      setState(() {
        networks = found;
        chosen = found.first;
      });
      if (found.length > 1) return;
    }
    if (chosen != null) await room.host(address: chosen);
  }

  void submit() {
    if (room.active) return;
    setState(() {
      warning = null;
      copied = false;
      reveal = false;
    });
    if (!room.canStart) {
      setState(
        () => warning = t(
          'Abre un episodio identificable y espera a que cargue.',
          'Open an identifiable episode and wait for playback to load.',
        ),
      );
      return;
    }
    final profile = JiruHubDirectory.profiles?.active;
    room.badge = shareProfile && profile != null
        ? PartyBadge(profile.name, profile.color)
        : null;
    switch (mode) {
      case _Mode.internet:
        unawaited(room.hostOnline());
      case _Mode.local:
        unawaited(createLocal());
      case _Mode.join:
        final invite = PartyInvite.parse(input.text);
        if (invite != null && invite.online && !partyOnline) {
          setState(
            () => warning = t(
              'Esta versión no tiene configuradas las salas de Internet.',
              'Online rooms are not configured in this build.',
            ),
          );
          return;
        }
        if (invite == null) {
          setState(
            () => warning = t(
              'Pega el código completo de Eri.',
              'Paste the complete Eri code.',
            ),
          );
          return;
        }
        unawaited(room.join(input.text));
      case _Mode.remote:
        final uri = PartyInvite.server(input.text.trim());
        if (uri == null || uri.scheme != 'wss') {
          setState(
            () => warning = t(
              'Usa una dirección wss:// con la ruta /party.',
              'Use a wss:// address ending in /party.',
            ),
          );
          return;
        }
        unawaited(room.host(relay: uri));
    }
  }

  String status() => switch (room.phase) {
    PartyPhase.hosting => t('Eres el anfitrión', 'You are the host'),
    PartyPhase.connecting => t('Conectando…', 'Connecting…'),
    PartyPhase.waiting => t(
      'Esperando al reproductor…',
      'Waiting for playback…',
    ),
    PartyPhase.synced => t(
      'En sincronía con el anfitrión',
      'In sync with the host',
    ),
    PartyPhase.reconnecting => t(
      'Se perdió la conexión. Reconectando…',
      'Connection lost. Reconnecting…',
    ),
    PartyPhase.ended => t(
      'El anfitrión cerró la sala.',
      'The host ended the room.',
    ),
    PartyPhase.capacity => t(
      'El servicio de Internet está lleno. Intenta más tarde.',
      'The online service is full. Try later.',
    ),
    PartyPhase.full => t(
      'La sala ya tiene 10 invitados.',
      'The room already has 10 guests.',
    ),
    PartyPhase.failed => t(
      'No se pudo conectar. Revisa el código y la red.',
      'Could not connect. Check the code and your network.',
    ),
    PartyPhase.unavailable => t(
      'La sala no existe o ha terminado.',
      'The room was not found or has ended.',
    ),
    PartyPhase.mismatch => t(
      'No se encontró una versión compatible. Sal de la sala, abre el mismo episodio y vuelve a unirte.',
      'No compatible episode found. Leave, open the same episode and rejoin.',
    ),
    PartyPhase.idle => '',
  };

  Future<void> pasteInvite() async {
    try {
      final value = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!mounted || room.active || mode != _Mode.join) return;
      final invite = PartyInvite.parse(value ?? '');
      if (invite != null) {
        input.text = invite.shareable;
        setState(() => warning = null);
        return;
      }
    } catch (_) {
      // A user may decline access to the clipboard.
    }
    if (mounted && !room.active && mode == _Mode.join) {
      setState(
        () => warning = t(
          'No encontré una invitación de Eri. Pégala en el campo.',
          'No Eri invitation found. Paste it in the field.',
        ),
      );
    }
  }

  Future<void> copyCode() async {
    final code = PartyInvite.parse(room.invitation ?? '')?.shareable;
    if (code == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (mounted &&
          PartyInvite.parse(room.invitation ?? '')?.shareable == code) {
        setState(() {
          copied = true;
          warning = null;
        });
      }
    } catch (_) {
      if (mounted && room.invitation != null) {
        setState(() => reveal = true);
        setState(
          () => warning = t(
            'Selecciona y copia el código manualmente.',
            'Select and copy the code manually.',
          ),
        );
      }
    }
  }

  Future<void> inviteOnDiscord() async {
    final invite = PartyInvite.parse(room.invitation ?? '');
    if (invite == null) return;
    setState(() => warning = null);
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await Share.share(invite.message);
        return;
      }
      // Keep room information out of URLs, browser history and Rich Presence.
      await Clipboard.setData(ClipboardData(text: invite.message));
      if (!mounted || room.invitation != invite.code) return;
      setState(() => copied = true);
      final opened = await launchUrl(
        Uri.https('discord.com', '/channels/@me'),
        mode: LaunchMode.externalApplication,
      );
      if (opened) return;
    } catch (_) {
      // The code remains selectable if the platform integration is missing.
    }
    if (mounted) {
      setState(
        () => warning = t(
          'Copia la invitación y pégala en un mensaje privado de Discord.',
          'Copy the invitation and paste it into a Discord direct message.',
        ),
      );
    }
  }

  String? _sent;
  Widget friends({String? roomCode}) {
    final c = Community.shared;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (!c.linked) return const SizedBox.shrink();
        final inviting = roomCode != null;
        final contacts = inviting ? c.friends : c.invitations;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    inviting
                        ? t('Invitar amigos', 'Invite friends')
                        : t('Invitaciones de amigos', 'Friend invitations'),
                  ),
                ),
                IconButton(
                  onPressed: c.busy ? null : c.refresh,
                  tooltip: t('Actualizar', 'Refresh'),
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (c.problem != null) Text(contactProblem(c.problem, widget.es)),
            if (contacts.isEmpty)
              Text(
                inviting
                    ? t(
                        'Añade amigos en Comunidad.',
                        'Add friends under Community.',
                      )
                    : t(
                        'No hay invitaciones activas.',
                        'No active invitations.',
                      ),
              ),
            for (final p in contacts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: profileColors[p['color'] as int],
                  child: Text(
                    (p['name'] as String).characters.first.toUpperCase(),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                title: Text(
                  p['name'] as String,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: p['online'] == true
                    ? Text(t('En línea', 'Online'))
                    : null,
                trailing: TextButton(
                  onPressed: c.busy
                      ? null
                      : () async {
                          if (!inviting) {
                            setState(() {
                              mode = _Mode.join;
                              input.text = 'ERI2.${p["room"]}';
                              warning = null;
                            });
                            return;
                          }
                          final ok = await c.act('invite', {
                            'target': p['code'],
                            'room': roomCode,
                          });
                          if (ok && mounted)
                            setState(() => _sent = p['code'] as String);
                        },
                  child: Text(
                    !inviting
                        ? t('Elegir', 'Select')
                        : _sent == p['code']
                        ? t('Enviada', 'Sent')
                        : t('Invitar', 'Invite'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  List<Widget> setup() {
    final invite = PartyInvite.parse(input.text);
    return [
      Text(
        t(
          'Cada persona abre la misma serie en Eri. El anfitrión controla la pausa, los saltos y el episodio.',
          'Each person opens the same series in Eri. The host controls playback, seeking and episode changes.',
        ),
      ),
      if (partyOnline) friends(),
      if (JiruHubDirectory.profiles?.active case final p?)
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: shareProfile,
          onChanged: (v) => setState(() => shareProfile = v),
          title: Text(
            t('Mostrar mi perfil en la sala', 'Show my profile in the room'),
          ),
          subtitle: Text(
            '${p.name} · ${t("Nombre y color", "Name and color")}',
          ),
        ),
      const SizedBox(height: 14),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final m in _Mode.values.where(
            (m) => partyOnline || m != _Mode.internet,
          ))
            ChoiceChip(
              selected: m == mode,
              showCheckmark: false,
              label: Text(switch (m) {
                _Mode.internet => 'Internet',
                _Mode.local => t('Red local', 'Local network'),
                _Mode.join => t('Unirme', 'Join'),
                _Mode.remote => t('Servidor WSS', 'WSS server'),
              }),
              onSelected: (selected) {
                if (!selected) return;
                setState(() {
                  mode = m;
                  warning = null;
                  input.clear();
                  networks = null;
                  chosen = null;
                });
              },
            ),
        ],
      ),
      const SizedBox(height: 12),
      if (mode == _Mode.internet) ...[
        Text(
          t(
            'Invita hasta 10 personas con un enlace privado. Cada una abre el mismo episodio en Eri, sin registro.',
            'Invite up to 10 guests with a private link. Each guest opens the same episode in Eri, without signing up.',
          ),
        ),
      ] else if (mode == _Mode.local) ...[
        Text(
          t(
            'Solo para redes de confianza. El código incluye tu IP local y la conexión local no va cifrada.',
            'Trusted networks only. The code includes your local IP. Local connections are unencrypted.',
          ),
        ),
        if ((networks?.length ?? 0) > 1)
          DropdownButton<InternetAddress>(
            value: chosen,
            isExpanded: true,
            items: [
              for (final ip in networks!)
                DropdownMenuItem(value: ip, child: Text(ip.address)),
            ],
            onChanged: (ip) => setState(() => chosen = ip),
          ),
      ] else ...[
        TextField(
          key: ValueKey(mode),
          controller: input,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: mode == _Mode.join ? PartyInvite.maxMessageLength : 300,
          onChanged: (_) => setState(() => warning = null),
          onSubmitted: (_) => submit(),
          decoration: InputDecoration(
            labelText: mode == _Mode.join
                ? t('Código de invitación', 'Invitation code')
                : t('Servidor propio', 'Your relay'),
            hintText: mode == _Mode.join
                ? t('Enlace o código de Eri', 'Eri link or code')
                : 'wss://…/party',
            border: const OutlineInputBorder(),
            suffixIcon: mode == _Mode.join
                ? IconButton(
                    tooltip: t('Pegar invitación', 'Paste invitation'),
                    onPressed: pasteInvite,
                    icon: const Icon(Icons.content_paste_rounded),
                  )
                : null,
            counterText: '',
          ),
        ),
        const SizedBox(height: 10),
        if (mode == _Mode.join && invite != null)
          Text(
            '${t("Destino", "Destination")} · ${invite.endpoint}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        Text(
          mode == _Mode.join
              ? t(
                  'Únete solo con invitaciones de confianza. El anfitrión podrá cambiar el episodio dentro de tu lista.',
                  'Only join trusted invitations. The host can change episodes in your playlist.',
                )
              : t(
                  'Para redes distintas necesitas un servidor de Watch Party de confianza con conexión WSS.',
                  'Different networks require a trusted Watch Party relay with WSS.',
                ),
        ),
      ],
      const SizedBox(height: 12),
      Text(
        t(
          'Se comparten el identificador del episodio, tiempo, duración, velocidad y estado. El vídeo se reproduce en tu dispositivo.',
          'Only the episode identifier, time, duration, speed and playback state are shared. Video plays on your device.',
        ),
        style: const TextStyle(fontSize: 13, color: Colors.white70),
      ),
    ];
  }

  Widget participants() {
    final guests = room.people - 1;
    final online = room.online;
    final live = online && room.realtimeConnected;
    final weak = online && (!live || room.recovering);
    final link = !online
        ? (room.localNetwork
              ? t('Red local', 'Local network')
              : t('Servidor WSS', 'WSS server'))
        : live
        ? (room.recovering
              ? t('Renovando sesión', 'Renewing session')
              : t('Tiempo real', 'Realtime'))
        : t('Sincronización por HTTPS', 'HTTPS sync');
    final accent = weak ? Colors.amber : const Color(0xff78e6d5);
    final seats = guests == 10
        ? t('Sala llena', 'Room full')
        : guests == 0
        ? t('Esperando invitados', 'Waiting for guests')
        : guests == 1
        ? t('1 invitado', '1 guest')
        : t('$guests invitados', '$guests guests');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: const Color(0xff22263b),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                weak ? Icons.sync_rounded : Icons.sensors_rounded,
                color: accent,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  link,
                  style: TextStyle(color: accent, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  t('Participantes', 'Participants'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${room.people} / 11',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: Row(
              children: [
                for (int seat = 0; seat < 11; seat++)
                  Expanded(
                    child: Container(
                      height: 6,
                      margin: EdgeInsets.only(right: seat == 10 ? 0 : 3),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        color: seat == 0
                            ? const Color(0xfff29dc2)
                            : seat < room.people
                            ? const Color(0xff78e6d5)
                            : const Color(0xff43465d),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 9),
          Text(
            '${t("1 anfitrión", "1 host")} · $seats',
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      ),
    );
  }

  List<Widget> connected() => [
    if (room.phase == PartyPhase.reconnecting) ...[
      Text(t('Intento ${room.attempt}', 'Attempt ${room.attempt}')),
      OutlinedButton.icon(
        onPressed: room.canRetry ? room.retryNow : null,
        icon: const Icon(Icons.refresh_rounded),
        label: Text(t('Reintentar ahora', 'Retry now')),
      ),
    ],
    if (room.people > 0) participants(),
    if (room.badges.any((b) => b != null))
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final entry in room.badges.indexed)
            if (entry.$2 case final b?)
              Chip(
                avatar: CircleAvatar(
                  backgroundColor: profileColors[b.color],
                  child: Text(
                    b.name.characters.first.toUpperCase(),
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                label: Text(
                  entry.$1 == 0
                      ? '${b.name} · ${t("Anfitrión", "Host")}'
                      : b.name,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
        ],
      ),
    if (room.invitation case final code?) ...[
      if (room.online) friends(roomCode: PartyInvite.parse(code)?.room),
      const SizedBox(height: 12),
      Text(
        t(
          'Comparte la invitación solo con personas de confianza.',
          'Share the invitation only with people you trust.',
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => reveal = !reveal),
          icon: Icon(
            reveal ? Icons.visibility_off_outlined : Icons.visibility_outlined,
            size: 18,
          ),
          label: Text(
            reveal
                ? t('Ocultar código', 'Hide code')
                : t('Mostrar código', 'Show code'),
          ),
        ),
      ),
      if (reveal) ...[
        SelectableText(
          PartyInvite.parse(code)?.shareable ?? code,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
        ),
        const SizedBox(height: 8),
      ],
      FilledButton.icon(
        onPressed: copyCode,
        icon: Icon(copied ? Icons.check : Icons.copy),
        label: Text(
          copied
              ? t('Código copiado', 'Copied')
              : t('Copiar invitación', 'Copy invitation'),
        ),
      ),
      OutlinedButton.icon(
        onPressed: inviteOnDiscord,
        icon: const Icon(Icons.share_outlined),
        label: Text(t('Invitar por Discord', 'Invite via Discord')),
      ),
      Text(
        Platform.isAndroid || Platform.isIOS
            ? t(
                'Elige Discord y selecciona a quién invitar.',
                'Choose Discord and select a recipient.',
              )
            : t(
                'Se copiará el mensaje y se abrirá Discord. Pégalo en un chat privado para enviarlo.',
                'The invitation will be copied and Discord will open. Paste it in a private chat to send it.',
              ),
        style: const TextStyle(fontSize: 13, color: Colors.white70),
      ),
    ],
    if (room.following && room.phase == PartyPhase.synced) ...[
      const SizedBox(height: 8),
      Text(
        t(
          'Puedes ajustar volumen y subtítulos en tu dispositivo.',
          'You can still adjust volume and subtitles on your device.',
        ),
      ),
      TextButton.icon(
        onPressed: room.resync,
        icon: const Icon(Icons.sync),
        label: Text(t('Sincronizar ahora', 'Sync now')),
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) => Theme(
    data: ThemeData.dark(useMaterial3: true).copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xffe75595),
        brightness: Brightness.dark,
      ),
    ),
    child: StreamBuilder<void>(
      stream: room.changes,
      builder: (context, _) => AlertDialog(
        backgroundColor: const Color(0xff151829),
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        scrollable: true,
        title: const Row(
          children: [
            Icon(Icons.groups_rounded),
            SizedBox(width: 12),
            Expanded(child: Text('Watch Party')),
          ],
        ),
        content: SizedBox(
          width: 410,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (room.phase != PartyPhase.idle) ...[
                Text(
                  status(),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color:
                        room.active &&
                            room.phase != PartyPhase.mismatch &&
                            room.phase != PartyPhase.reconnecting
                        ? const Color(0xff78e6d5)
                        : Colors.amber,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (room.active) ...connected() else ...setup(),
              if (warning != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    warning!,
                    style: const TextStyle(color: Colors.amber),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(t('Cerrar', 'Close')),
          ),
          if (room.active)
            TextButton(
              onPressed: () {
                unawaited(room.leave());
                setState(() {
                  copied = reveal = false;
                  warning = null;
                });
              },
              child: Text(
                room.phase == PartyPhase.connecting
                    ? t('Cancelar', 'Cancel')
                    : room.following
                    ? t('Salir de la sala', 'Leave room')
                    : t('Finalizar sala', 'End room'),
              ),
            )
          else
            FilledButton(
              onPressed: networks?.isEmpty == true ? null : submit,
              child: Text(
                mode == _Mode.join
                    ? t('Unirme a la sala', 'Join room')
                    : t('Crear sala', 'Create room'),
              ),
            ),
        ],
      ),
    ),
  );
}
