part of 'watch_party_dialog.dart';

/// A web hand-off opens this confirmation first. No request or connection
/// leaves the device until the visitor takes the primary action.
Future<String?> requestRoomAccess(
  BuildContext context,
  RoomLink link, {
  required bool es,
  LobbyConnect? connect,
}) => showDialog<String>(
  context: context,
  routeSettings: const RouteSettings(name: 'eri/discord-room'),
  builder: (_) => SameeriOverlayTheme(
    child: _RoomAccess(link: link, es: es, connect: connect),
  ),
);

class _RoomAccess extends StatefulWidget {
  const _RoomAccess({required this.link, required this.es, this.connect});
  final RoomLink link;
  final bool es;
  final LobbyConnect? connect;
  @override
  State<_RoomAccess> createState() => _RoomAccessState();
}

class _RoomAccessState extends State<_RoomAccess> {
  final name = TextEditingController();
  RoomVisitor? visitor;
  String? problem;
  bool waiting = false;
  String t(String es, String en) => widget.es ? es : en;

  @override
  void dispose() {
    visitor?.cancel();
    name.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (visitor != null || ModalRoute.of(context)?.isCurrent != true) return;
    if (widget.link.approval && guestName(name.text) == null) {
      setState(
        () => problem = t(
          'Escribe un nombre de 1 a 24 caracteres, sin enlaces ni menciones.',
          'Enter a name of 1 to 24 characters without links or mentions.',
        ),
      );
      return;
    }
    final attempt = RoomVisitor(
      widget.link,
      connect: widget.connect,
      onWaiting: () {
        if (mounted) setState(() => waiting = true);
      },
    );
    setState(() {
      problem = null;
      visitor = attempt;
      waiting = false;
    });
    final result = await attempt.enter(name.text);
    if (!mounted ||
        visitor != attempt ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (result.status == Admission.accepted) {
      Navigator.pop(context, result.invite);
      return;
    }
    setState(() {
      visitor = null;
      waiting = false;
      problem = switch (result.status) {
        Admission.declined => t(
          'El anfitrión rechazó tu solicitud.',
          'The host declined your request.',
        ),
        Admission.expired => t(
          'El anfitrión no respondió a tiempo.',
          'The host did not respond in time.',
        ),
        _ => t(
          'La sala ya no está disponible o el enlace caducó. Pide un enlace nuevo.',
          'This room is unavailable or the link expired. Ask for a new link.',
        ),
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final approval = widget.link.approval;
    return _PartyPanel(
      es: widget.es,
      body: [
        Text(
          approval
              ? t('Sala con aprobación', 'Approval required')
              : t('Sala pública', 'Public room'),
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        Text(
          t(
            'Al entrar, seguirás al anfitrión al cambiar de serie o episodio. Necesitas una fuente compatible.',
            'When you join, you will follow the host across shows and episodes. You need a compatible source.',
          ),
        ),
        if (approval) ...[
          const SizedBox(height: 18),
          TextField(
            controller: name,
            maxLength: 24,
            enabled: visitor == null,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              labelText: t('Nombre para la solicitud', 'Request nickname'),
              prefixIcon: const Icon(Icons.person_outline_rounded),
            ),
          ),
          Text(
            t(
              'Solo el anfitrión recibe este nombre. Tu cuenta de Discord no se comparte.',
              'Only the host receives this name. Your Discord account stays private.',
            ),
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
          ),
        ],
        if (visitor != null) ...[
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
          const SizedBox(height: 10),
          Text(
            waiting
                ? t(
                    'Solicitud recibida. Esperando al anfitrión…',
                    'Request delivered. Waiting for the host…',
                  )
                : t('Contactando con el anfitrión…', 'Contacting the host…'),
          ),
        ],
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(problem!, style: const TextStyle(color: Colors.amber)),
          ),
      ],
      actions: [
        OutlinedButton(
          onPressed: () {
            visitor?.cancel();
            Navigator.of(context).pop();
          },
          child: Text(t('Cancelar', 'Cancel')),
        ),
        _PartyAction(
          approval
              ? t('Solicitar unirse', 'Request to join')
              : t('Unirme a la sala', 'Join room'),
          approval ? Icons.person_add_alt : Icons.login_rounded,
          visitor == null ? submit : null,
        ),
      ],
    );
  }
}

class _DiscordRoomControls extends StatelessWidget {
  const _DiscordRoomControls({
    required this.room,
    required this.es,
    required this.select,
  });
  final ValueChanged<RoomVisibility> select;
  final PartySession room;
  final bool es;
  String t(String spanish, String english) => es ? spanish : english;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final lobby = room.lobby;
    final pending = lobby.pending;
    final active = lobby.mode != RoomVisibility.hidden;
    final explanation = switch (lobby.mode) {
      RoomVisibility.hidden => t(
        'La actividad de Discord no muestra la sala.',
        'Discord activity does not show your room.',
      ),
      _ when room.people >= 11 => t(
        'La sala está llena. El enlace está desactivado.',
        'The room is full. Its link is disabled.',
      ),
      _ when !room.sharingPlayback => t(
        'Abre Discord y reproduce un episodio con la actividad, el título y los botones activados en Eri.',
        'Open Discord and play an episode with activity, title and buttons enabled in Eri.',
      ),
      _ when lobby.failed => t(
        'No se pudo conectar. La sala sigue oculta.',
        'Connection failed. Your room is still hidden.',
      ),
      _ when lobby.link == null => t(
        'Preparando el acceso…',
        'Preparing access…',
      ),
      RoomVisibility.request => t(
        'Tú decides quién entra. Los nombres de las solicitudes no están verificados por Discord.',
        'You decide who joins. Discord has not verified the request names.',
      ),
      RoomVisibility.public => t(
        'Cualquiera con el enlace puede entrar mientras compartes este episodio.',
        'Anyone with the link can join while you share this episode.',
      ),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 10),
      child: _PartyBox(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('Acceso desde Discord', 'Access from Discord'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final mode in RoomVisibility.values)
                  ChoiceChip(
                    label: Text(switch (mode) {
                      RoomVisibility.hidden => t('Oculta', 'Hidden'),
                      RoomVisibility.request => t(
                        'Con solicitud',
                        'By request',
                      ),
                      RoomVisibility.public => t('Pública', 'Public'),
                    }),
                    showCheckmark: false,
                    selected: lobby.mode == mode,
                    onSelected: (_) => select(mode),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              explanation,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
            ),
            if (lobby.failed)
              TextButton(
                onPressed: () => lobby.select(lobby.mode),
                child: Text(t('Reintentar', 'Retry')),
              ),
            if (active && lobby.link != null) ...[
              const SizedBox(height: 8),
              Text(
                switch (lobby.directoryStatus) {
                  GuildStatus.listed => t(
                    'Visible en /eri sala · ${room.guildLabel}',
                    'Listed in /eri sala · ${room.guildLabel}',
                  ),
                  GuildStatus.connecting => t(
                    'Conectando con el directorio de salas…',
                    'Connecting to the room directory…',
                  ),
                  GuildStatus.unavailable => t(
                    'El directorio no respondió. El enlace de actividad sigue disponible.',
                    'Directory unavailable. Your activity link still works.',
                  ),
                  GuildStatus.offline => t(
                    'Para aparecer en el directorio, usa /eri sala → Vincular servidor en Discord.',
                    'To list your room, use /eri sala → Link server in Discord.',
                  ),
                },
                style: TextStyle(
                  color: lobby.directoryStatus == GuildStatus.listed
                      ? colors.primary
                      : colors.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
              if (lobby.directoryStatus == GuildStatus.unavailable)
                TextButton(
                  onPressed: lobby.republish,
                  child: Text(
                    t('Renovar enlace y reintentar', 'Renew link and retry'),
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                t(
                  'Ocultar la sala retira el enlace. Quienes ya entraron conservan el acceso hasta que finalices la sala.',
                  'Hiding withdraws the link. Admitted guests keep access until you end the room.',
                ),
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
              ),
            ],
            if (pending.isNotEmpty) ...[
              const Divider(height: 24),
              Text(
                t(
                  'Solicitudes · ${pending.length}',
                  'Requests · ${pending.length}',
                ),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              for (final request in pending)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        request.name,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                      ),
                    ),
                    IconButton(
                      tooltip: t('Rechazar', 'Decline'),
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => lobby.respond(request, allow: false),
                    ),
                    IconButton(
                      tooltip: t('Aceptar', 'Accept'),
                      color: colors.primary,
                      icon: const Icon(Icons.check_rounded),
                      onPressed: () => lobby.respond(request, allow: true),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
