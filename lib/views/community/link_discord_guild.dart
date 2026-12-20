import 'package:flutter/material.dart';
import 'package:jiruhub/services/watch_party/guild_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// A browser launch can only open this confirmation. No credential request,
/// change to Discord preferences or room publication happens on arrival.
Future<void> linkDiscordGuild(
  BuildContext context,
  GuildTicket ticket, {
  required bool es,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  routeSettings: const RouteSettings(name: 'eri/discord-guild'),
  builder: (_) => LinkDiscordGuild(ticket: ticket, es: es),
);

class LinkDiscordGuild extends StatefulWidget {
  const LinkDiscordGuild({
    super.key,
    required this.ticket,
    required this.es,
    this.exchange,
    this.save = JiruHubStorage.saveDiscordGuild,
  });
  final GuildTicket ticket;
  final bool es;
  final Future<GuildBinding> Function(String name)? exchange;
  final Future<void> Function(GuildBinding server) save;
  @override
  State<LinkDiscordGuild> createState() => _LinkDiscordGuildState();
}

class _LinkDiscordGuildState extends State<LinkDiscordGuild> {
  final _name = TextEditingController();
  bool _busy = false, _done = false;
  String? _problem;
  String t(String es, String en) => widget.es ? es : en;
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_busy || _done || ModalRoute.of(context)?.isCurrent != true) return;
    final name = _name.text.trim();
    if (!GuildBinding.validName(name)) {
      setState(
        () => _problem = t(
          'Escribe un nombre corto sin enlaces.',
          'Enter a short name without links.',
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final binding = await (widget.exchange ?? widget.ticket.redeem)(name);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      await widget.save(binding);
      if (mounted) setState(() => _done = true);
    } on FormatException {
      if (mounted) {
        setState(
          () => _problem = t(
            'El enlace caducó o no es válido. Vuelve a usar /eri sala en tu servidor.',
            'This link expired or is invalid. Run /eri sala again in your server.',
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _problem = t(
            'No se pudo guardar el servidor. Revisa la conexión y el llavero del sistema.',
            'Could not save the server. Check your connection and system keyring.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final suffix = widget.ticket.suffix;
    final previous = JiruHubStorage.discordGuild.value;
    final temporary = JiruHubStorage.credentialPending(SettingKey.discordGuild);
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        icon: Icon(
          _done ? Icons.check_circle_outline_rounded : Icons.hub_outlined,
          color: colors.primary,
        ),
        title: Text(
          _done
              ? t('Servidor vinculado', 'Server linked')
              : t('Vincular servidor •$suffix', 'Link server •$suffix'),
        ),
        content: SizedBox(
          width: 384,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_done) ...[
                Text(
                  t(
                    'En Watch Party, elige Pública o Con solicitud mientras compartes tu actividad en Discord. Tu sala aparecerá en /eri sala del servidor •$suffix.',
                    'In Watch Party, choose Public or By request while sharing your activity on Discord. Your room will appear in /eri sala on server •$suffix.',
                  ),
                ),
                if (temporary) ...[
                  const SizedBox(height: 12),
                  Text(
                    t(
                      'El llavero está bloqueado. El vínculo solo durará esta sesión.',
                      'The keyring is locked. This link lasts only for this session.',
                    ),
                    style: TextStyle(color: colors.error),
                  ),
                ],
              ] else ...[
                Text(
                  t(
                    'Comprueba que •$suffix coincide con el servidor de /eri sala en Discord. Usa únicamente tu propio enlace.',
                    'Check that •$suffix matches the server shown by /eri sala in Discord. Only use your own link.',
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  t(
                    'Eri recordará un servidor por perfil en este equipo. Quienes usen el comando allí podrán ver el anime, el episodio y los lugares ocupados de tus salas públicas o con solicitud.',
                    'Eri remembers one server per local profile. People using the command there can see the anime, episode and occupancy of your public or approval rooms.',
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  t(
                    'Las salas ocultas seguirán siendo privadas. Puedes quitar este vínculo en Ajustes → Discord.',
                    'Hidden rooms stay private. Remove this link in Settings → Discord.',
                  ),
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
                if (previous != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    t(
                      'Reemplazará el vínculo con ${previous.label}.',
                      'This replaces ${previous.label}.',
                    ),
                    style: TextStyle(color: colors.primary),
                  ),
                ],
                const SizedBox(height: 20),
                TextField(
                  controller: _name,
                  maxLength: 40,
                  enabled: !_busy,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: t(
                      'Nombre local (opcional)',
                      'Local name (optional)',
                    ),
                    hintText: t('Mi servidor de anime', 'My anime server'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_busy) const LinearProgressIndicator(),
                if (_problem != null)
                  Text(_problem!, style: TextStyle(color: colors.error)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(_done ? t('Listo', 'Done') : t('Cancelar', 'Cancel')),
          ),
          if (!_done)
            FilledButton(
              onPressed: _busy ? null : _confirm,
              child: Text(t('Vincular servidor', 'Link server')),
            ),
        ],
      ),
    );
  }
}
