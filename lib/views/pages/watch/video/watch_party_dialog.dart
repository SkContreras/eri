import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/views/community/profile_art.dart';
import 'dart:async';
import 'dart:io';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart'
    show contactProblem;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/services/watch_party/guild_directory.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/lobby_socket.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/services/watch_party/room_lobby.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/views/pages/settings/profile_settings.dart'
    show profileColors;
import 'package:share_plus/share_plus.dart';

part 'watch_party_layout.dart';
part 'watch_party_access.dart';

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
            routeSettings: const RouteSettings(name: 'eri/video-room'),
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

/// Remains visible when the normal player controls fade away. The host can
/// always inspect the room or leave if a guest cannot resolve this episode.
class WaitingForRoom extends StatelessWidget {
  const WaitingForRoom({super.key, required this.session});
  final PartySession session;
  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: session.changes,
    builder: (context, _) {
      if (!session.active) return const SizedBox.shrink();
      final requests = session.online && !session.following
          ? session.lobby.pending.length
          : 0;
      if (!session.holding && requests == 0) return const SizedBox.shrink();
      final es = JiruHubStorage.getSetting(SettingKey.language) == 'es';
      final count = session.waitingFor;
      final text = requests > 0
          ? (es
                ? 'Solicitudes · $requests · Revisar'
                : 'Requests · $requests · Review')
          : count == 0
          ? (es ? 'Preparando tu episodio…' : 'Preparing your episode…')
          : es
          ? 'Esperando a $count ${count == 1 ? "invitado" : "invitados"}…'
          : 'Waiting for $count ${count == 1 ? "guest" : "guests"}…';
      return Material(
        color: const Color(0xe91c2030),
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () => showDialog<void>(
            context: context,
            routeSettings: const RouteSettings(name: 'eri/video-room'),
            builder: (_) => WatchPartyDialog(session: session, es: es),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (requests > 0)
                  const Icon(
                    Icons.person_add_alt_1_rounded,
                    color: Color(0xff78e6d5),
                    size: 18,
                  )
                else
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xff74e4ce),
                    ),
                  ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    text,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(
                  Icons.groups_rounded,
                  color: Color(0xff74e4ce),
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

enum _Mode { internet, local, join, remote }

class WatchPartyDialog extends StatefulWidget {
  const WatchPartyDialog({
    super.key,
    required this.session,
    required this.es,
    this.startJoining = false,
    this.invitation,
    this.openExternal = ExternalBrowserService.open,
  });
  final Future<bool> Function(Uri) openExternal;
  final bool startJoining;
  final String? invitation;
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
  bool _fromInvitation = false;
  RoomLink? _copiedAccess;
  bool get _gated => room.online && room.lobby.mode != RoomVisibility.hidden;

  void _selectAccess(RoomVisibility mode) {
    if (room.lobby.mode == mode) return;
    setState(() {
      _copiedAccess = null;
      copied = reveal = false;
      warning = null;
    });
    room.lobby.select(mode);
  }

  String t(String es, String en) => widget.es ? es : en;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.startJoining) mode = _Mode.join;
    if (widget.invitation != null) {
      input.text = widget.invitation!;
      _fromInvitation = PartyInvite.parse(input.text)?.online == true;
    }
  }

  Future<void> _join(String invitation) async {
    final community = Community.shared;
    final owner = community.code;
    await room.join(
      invitation,
      onJoined: (joined) {
        if (owner == null || owner == community.code) {
          unawaited(community.consumeInvitations(joined));
        }
      },
    );
    if (!mounted || !room.following || !room.navigates) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isActive && route is PopupRoute) {
      if (route.isCurrent) {
        Navigator.pop(context);
      } else {
        route.navigator?.removeRoute(route);
      }
    }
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
        ? PartyBadge(Community.shared.name ?? profile.name, profile.color)
        : null;
    switch (mode) {
      case _Mode.internet:
        unawaited(room.hostOnline());
      case _Mode.local:
        unawaited(createLocal());
      case _Mode.join:
        final link = RoomLink.parse(input.text);
        if (link != null) {
          unawaited(_askForAccess(link));
          return;
        }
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
        unawaited(_join(input.text));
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
    PartyPhase.waiting => t('Siguiendo al anfitrión…', 'Following the host…'),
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
    PartyPhase.mismatch =>
      room.navigates
          ? t(
              'Aún no estás en sincronía. El grupo está esperando.',
              'You are not in sync yet. The group is waiting.',
            )
          : t(
              'No se encontró una versión compatible. Sal de la sala, abre el mismo episodio y vuelve a unirte.',
              'No compatible episode found. Leave, open the same episode and rejoin.',
            ),
    PartyPhase.idle => '',
  };

  Future<void> _askForAccess(RoomLink link) async {
    final approved = await requestRoomAccess(
      context,
      link,
      es: widget.es,
      connect: room.lobbyConnect,
    );
    if (!mounted ||
        approved == null ||
        !room.canStart ||
        mode != _Mode.join ||
        RoomLink.parse(input.text)?.code != link.code) {
      return;
    }
    await _join(approved);
  }

  Future<void> pasteInvite() async {
    try {
      final value = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!mounted || room.active || mode != _Mode.join) return;
      final link = RoomLink.parse(value ?? '');
      if (link != null) {
        input.text = link.url;
        setState(() => warning = null);
        return;
      }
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
          _copiedAccess = null;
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

  Future<void> _copyAccessLink() async {
    final link = room.lobby.link;
    if (link == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: link.url));
      if (!mounted || room.lobby.link != link) return;
      setState(() {
        _copiedAccess = link;
        copied = false;
        warning = null;
      });
    } catch (_) {
      if (mounted && room.lobby.link == link) {
        setState(
          () => warning = t(
            'No se pudo copiar el enlace. Prueba desde la actividad en Discord.',
            'Could not copy the link. Try using the activity on Discord.',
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
      // Never bypass an active admission policy with a private invite.
      final link = room.lobby.link;
      final access = _gated ? link?.url : invite.message;
      if (access == null) {
        setState(
          () => warning = t(
            'El acceso de Discord todavía no está disponible.',
            'Access from Discord is not available yet.',
          ),
        );
        return;
      }
      await Clipboard.setData(ClipboardData(text: access));
      if (!mounted ||
          room.invitation != invite.code ||
          link != room.lobby.link) {
        return;
      }
      setState(() {
        copied = link == null;
        _copiedAccess = link;
      });
      final opened = await widget.openExternal(
        Uri.https('discord.com', '/channels/@me'),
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

  final _sent = <(String, String)>{};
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
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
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
              _PartyBox(
                child: Row(
                  children: [
                    const Icon(
                      Icons.mark_email_unread_outlined,
                      size: 23,
                      color: Color(0xffd1a6dd),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            inviting
                                ? t(
                                    'Agrega amigos para invitarlos',
                                    'Add friends to invite them',
                                  )
                                : t(
                                    'No hay invitaciones activas.',
                                    'No active invitations.',
                                  ),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            inviting
                                ? t(
                                    'Usa el botón Amigos de la barra superior.',
                                    'Use Friends in the top bar.',
                                  )
                                : t(
                                    'También puedes unirte con un código o enlace.',
                                    'You can also use an invitation code or link.',
                                  ),
                            style: const TextStyle(fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            for (final p in contacts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ProfileArt(p),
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
                              _fromInvitation = true;
                              warning = null;
                            });
                            return;
                          }
                          final ok = await c.act('invite', {
                            'target': p['code'],
                            'room': roomCode,
                          });
                          if (ok && mounted) {
                            setState(
                              () => _sent.add((roomCode, p['code'] as String)),
                            );
                          }
                        },
                  child: Text(
                    !inviting
                        ? t('Elegir', 'Select')
                        : _sent.contains((roomCode, p['code']))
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

  void _selectMode(_Mode next) {
    if (next == mode) return;
    setState(() {
      mode = next;
      _fromInvitation = false;
      input.clear();
      warning = null;
      networks = null;
      chosen = null;
    });
  }

  Widget _profile() {
    final p = JiruHubDirectory.profiles?.active;
    if (p == null) return const SizedBox.shrink();
    final community = Community.shared;
    final color = profileColors[p.color];
    final name = community.name ?? p.name;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: _PartyBox(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            if (community.linked)
              ProfileArt(community.card, size: 38)
            else
              CircleAvatar(
                backgroundColor: color,
                radius: 19,
                child: Text(
                  name.characters.first.toUpperCase(),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t(
                      'Mostrar mi perfil en la sala',
                      'Show my profile in the room',
                    ),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white38),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              label: t('Compartir nombre y color', 'Share name and color'),
              child: Switch(
                value: shareProfile,
                onChanged: (v) => setState(() => shareProfile = v),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> setup() {
    final invite = PartyInvite.parse(input.text);
    final joining = mode == _Mode.join;
    final direct = _fromInvitation && joining && invite?.online == true;
    const creating = partyOnline ? _Mode.internet : _Mode.local;
    return [
      if (direct) ...[
        _PartyBox(
          child: Row(
            children: [
              const Icon(Icons.lock_outline_rounded, color: Color(0xff78e6d5)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t(
                        'Invitación a una sala privada',
                        'Private room invitation',
                      ),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    Text(invite!.endpoint.host),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          t(
            'Al confirmar, seguirás al anfitrión cuando abra una serie o cambie de episodio. La reproducción espera a que todos estén listos.',
            'Once you confirm, you will follow the host across shows and episodes. Playback waits until everyone is ready.',
          ),
        ),
        _profile(),
        const SizedBox(height: 12),
        _PartyNote(
          t(
            'Usa invitaciones de confianza. Cada equipo necesita Eri 0.1.14 o posterior y la misma fuente activa.',
            'Only join trusted invitations. Everyone needs Eri 0.1.14 or later and the same source enabled.',
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() {
              input.clear();
              warning = null;
              _fromInvitation = false;
            }),
            icon: const Icon(Icons.swap_horiz_rounded),
            label: Text(t('Usar otra invitación', 'Use another invitation')),
          ),
        ),
      ] else ...[
        Text(
          room.navigates
              ? t(
                  'El anfitrión elige la serie y los episodios. La reproducción comienza cuando todos están listos.',
                  'The host chooses shows and episodes. Playback starts when everyone is ready.',
                )
              : t(
                  'Abre la misma serie que el anfitrión. Él controla la pausa, los saltos y el episodio.',
                  'Open the same series as the host. The host controls playback, seeking and episode changes.',
                ),
        ),
        _profile(),
        if (partyOnline) friends(),
        const SizedBox(height: 16),
        _PartyBox(
          padding: const EdgeInsets.all(4),
          child: Row(
            children: [
              _PartyChoice(
                t('Unirme', 'Join'),
                Icons.login_rounded,
                active: joining,
                select: () => _selectMode(_Mode.join),
              ),
              _PartyChoice(
                t('Crear una sala', 'Host a room'),
                Icons.add_circle_outline_rounded,
                active: !joining,
                select: () => _selectMode(joining ? creating : mode),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (!joining) ...[
          Text(
            t('Método de conexión', 'Connection method'),
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 9),
          _PartyBox(
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                if (partyOnline)
                  _PartyChoice(
                    'Internet',
                    Icons.public_rounded,
                    active: mode == _Mode.internet,
                    select: () => _selectMode(_Mode.internet),
                  ),
                _PartyChoice(
                  t('Red local', 'Local network'),
                  Icons.home_outlined,
                  active: mode == _Mode.local,
                  select: () => _selectMode(_Mode.local),
                ),
                _PartyChoice(
                  t('Servidor WSS', 'WSS server'),
                  Icons.cable_rounded,
                  active: mode == _Mode.remote,
                  select: () => _selectMode(_Mode.remote),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (mode == _Mode.internet)
          _PartyNote(
            t(
              'Invita hasta diez amigos con un enlace privado. Cada persona reproduce el vídeo desde su fuente.',
              'Invite up to ten friends with a private link. Everyone plays the video from their own source.',
            ),
            icon: Icons.link_rounded,
          )
        else if (mode == _Mode.local) ...[
          _PartyNote(
            t(
              'Usa solo redes de confianza. El código incluye tu IP local y la conexión local no va cifrada.',
              'Trusted networks only. The code includes your local IP. Local connections are unencrypted.',
            ),
            icon: Icons.wifi_rounded,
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
          Text(
            joining
                ? t('Código de invitación', 'Invitation code')
                : t('Servidor propio', 'Your relay'),
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 9),
          LayoutBuilder(
            builder: (context, box) => TextField(
              key: ValueKey(mode),
              controller: input,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: joining ? PartyInvite.maxMessageLength : 300,
              onChanged: (_) => setState(() => warning = null),
              onSubmitted: (_) => submit(),
              decoration: InputDecoration(
                hintText: joining
                    ? t('Enlace o código de Eri', 'Eri link or code')
                    : 'wss://…/party',
                prefixIcon: Icon(
                  joining ? Icons.key_rounded : Icons.dns_outlined,
                  size: 19,
                ),
                suffixIcon: !joining
                    ? null
                    : box.maxWidth < 370
                    ? IconButton(
                        tooltip: t('Pegar invitación', 'Paste invitation'),
                        onPressed: pasteInvite,
                        icon: const Icon(Icons.content_paste_rounded),
                      )
                    : Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Tooltip(
                          message: t('Pegar invitación', 'Paste invitation'),
                          child: TextButton.icon(
                            onPressed: pasteInvite,
                            icon: const Icon(
                              Icons.content_paste_rounded,
                              size: 17,
                            ),
                            label: Text(t('Pegar', 'Paste')),
                          ),
                        ),
                      ),
                counterText: '',
              ),
            ),
          ),
          if (joining && invite != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                '${t("Destino", "Destination")} · ${invite.endpoint}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          const SizedBox(height: 14),
          _PartyNote(
            joining
                ? t(
                    'El anfitrión sincroniza la serie, el episodio y la posición. El vídeo se reproduce desde tu propia fuente. Usa solo invitaciones de confianza.',
                    'The host synchronizes the show, episode and position. Video comes from your own source. Only join trusted invitations.',
                  )
                : t(
                    'Para redes distintas necesitas un servidor de Watch Party de confianza con conexión WSS.',
                    'Different networks require a trusted Watch Party relay with WSS.',
                  ),
          ),
        ],
      ],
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

  List<Widget> _privateInvitation(String code) => [
    if (!_gated || reveal)
      Text(
        t(
          'La invitación privada permite entrar directamente. Compártela solo con personas de confianza.',
          'Private invitations allow direct entry. Share them only with people you trust.',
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
              : _gated
              ? t('Mostrar invitación privada', 'Show private invitation')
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
    if (!_gated || reveal)
      FilledButton.icon(
        onPressed: copyCode,
        icon: Icon(copied ? Icons.check : Icons.copy),
        label: Text(
          copied
              ? t('Código copiado', 'Copied')
              : _gated
              ? t('Copiar invitación privada', 'Copy private invitation')
              : t('Copiar invitación', 'Copy invitation'),
        ),
      ),
  ];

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
      if (room.online && (Platform.isLinux || Platform.isWindows))
        _DiscordRoomControls(room: room, es: widget.es, select: _selectAccess),
      if (room.online) friends(roomCode: PartyInvite.parse(code)?.room),
      const SizedBox(height: 12),
      if (_gated) ...[
        FilledButton.icon(
          onPressed: room.lobby.link == null ? null : _copyAccessLink,
          icon: Icon(
            _copiedAccess != null && _copiedAccess == room.lobby.link
                ? Icons.check
                : Icons.link_rounded,
          ),
          label: Text(
            _copiedAccess != null && _copiedAccess == room.lobby.link
                ? t('Enlace copiado', 'Link copied')
                : room.lobby.mode == RoomVisibility.request
                ? t('Copiar enlace con solicitud', 'Copy request link')
                : t('Copiar enlace público', 'Copy public link'),
          ),
        ),
      ] else
        ..._privateInvitation(code),
      OutlinedButton.icon(
        onPressed: _gated && room.lobby.link == null ? null : inviteOnDiscord,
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
      if (_gated) ..._privateInvitation(code),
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
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: room.changes,
    builder: (context, _) => _PartyPanel(
      es: widget.es,
      body: [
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
        if (room.active && room.holding) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(
            t(
              room.waitingFor == 0
                  ? (room.destination?.watching == true
                        ? 'Preparando tu episodio…'
                        : 'Cargando la ficha…')
                  : 'Esperando a que todos estén listos. Faltan ${room.waitingFor}.',
              room.waitingFor == 0
                  ? (room.destination?.watching == true
                        ? 'Preparing your episode…'
                        : 'Loading show details…')
                  : 'Waiting for ${room.waitingFor} more to be ready.',
            ),
          ),
        ],
        if (room.active && room.navigates)
          ValueListenableBuilder<String?>(
            valueListenable: DesktopRoom.shared.issue,
            builder: (context, issue, _) {
              if (issue == null && room.phase != PartyPhase.mismatch) {
                if (!room.holding || room.waitingFor == 0) {
                  return const SizedBox.shrink();
                }
                return Text(
                  t(
                    'Todos necesitan Eri 0.1.14 o posterior y la misma fuente activa.',
                    'Everyone needs Eri 0.1.14 or later and the same source enabled.',
                  ),
                );
              }
              final message = switch (issue) {
                'unsupported' => t(
                  'Esta reproducción no se puede compartir. Elige un episodio completo en el reproductor nativo.',
                  'This playback mode cannot be shared. Choose a full episode in the native player.',
                ),
                'source' => t(
                  'No se pudo abrir la ficha. Revisa que todos tengan la misma extensión activa y compatible.',
                  'Cannot open this show. Make sure everyone has the same compatible source enabled.',
                ),
                _ => t(
                  'No se pudo confirmar el episodio. Revisa que todos tengan la misma edición y duración.',
                  'Cannot confirm this episode. Check that everyone has the same edition and duration.',
                ),
              };
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(message),
                  if (room.following)
                    TextButton(
                      onPressed: DesktopRoom.shared.retry,
                      child: Text(t('Volver a intentar', 'Try again')),
                    ),
                ],
              );
            },
          ),
        if (room.active) ...connected() else ...setup(),
        if (warning != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(warning!, style: const TextStyle(color: Colors.amber)),
          ),
      ],
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 15),
          ),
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
          _PartyAction(
            mode == _Mode.join
                ? t('Unirme a la sala', 'Join room')
                : t('Crear sala', 'Create room'),
            mode == _Mode.join ? Icons.login_rounded : Icons.add_rounded,
            networks?.isEmpty == true ? null : submit,
          ),
      ],
    ),
  );
}
