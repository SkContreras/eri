import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/services/watch_party/guild_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

import 'discord_preview.dart';
import 'settings_input_tile.dart';
import 'settings_switch_tile.dart';
import 'settings_tile.dart';

enum DiscordPanel { all, sharing, application }

class DiscordSettings extends StatefulWidget {
  const DiscordSettings({
    super.key,
    required this.options,
    required this.es,
    required this.save,
    required this.openPortal,
    this.panel = DiscordPanel.all,
    this.openExternal = ExternalBrowserService.open,
  });

  final DiscordPanel panel;
  final DiscordOptions options;
  final bool es;
  final Future<void> Function(DiscordOptions) save;
  final Future<void> Function() openPortal;
  final Future<bool> Function(Uri) openExternal;

  @override
  State<DiscordSettings> createState() => _DiscordSettingsState();
}

class _DiscordSettingsState extends State<DiscordSettings> {
  String _t(String spanish, String english) => widget.es ? spanish : english;
  DiscordOptions get options => widget.options;
  DiscordOptions? _last;
  Future<void> _tail = Future.value();
  int _pending = 0;

  @override
  void didUpdateWidget(covariant DiscordSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A completed write can precede the frame with the new options. An
    // unrelated rebuild with the old options must not roll it back.
    if (_pending == 0 &&
        !mapEquals(oldWidget.options.toMap(), options.toMap())) {
      _last = options;
    }
  }

  // Apply each switch to the last successful write even when two callbacks
  // came from the same build. A failed write cannot poison the queue.
  Future<void> _edit(DiscordOptions Function(DiscordOptions) apply) {
    final save = widget.save;
    _pending++;
    _last ??= options;
    final op = _tail.then((_) async {
      final next = apply(_last!);
      await save(next);
      _last = next;
    });
    _tail = op.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
      _pending--;
    });
    return op;
  }

  @override
  Widget build(BuildContext context) {
    final id = options.applicationId;
    final configured = DiscordOptions.validId(id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.panel != DiscordPanel.application)
          SettingsSwitchTile(
            title: _t(
              'Mostrar actividad en Discord',
              'Show activity on Discord',
            ),
            buildSubtitle: () => !configured
                ? _t(
                    'Configura Discord en Avanzado → Integraciones.',
                    'Set up Discord under Advanced → Integrations.',
                  )
                : _t(
                    'Comparte lo que ves con la aplicación de escritorio de Discord. '
                        'Al desactivarlo se borra la actividad.',
                    'Share playback with the Discord desktop app. '
                        'Turning this off clears the activity.',
                  ),
            enabled: configured,
            buildValue: () => options.active,
            onChanged: (value) =>
                _edit((current) => current.copyWith(enabled: value)),
          ),
        if (widget.panel != DiscordPanel.sharing)
          SettingsIntpuTile(
            title: 'Discord Application ID',
            buildSubtitle: () => configured
                ? _t(
                    '$id · Deja el campo vacío para restablecer el ID de ERI.',
                    '$id · Leave blank to restore the ERI ID.',
                  )
                : _t(
                    'Introduce solo el ID público de la aplicación de ERI.',
                    'Enter only the public application ID for ERI.',
                  ),
            buildText: () => id,
            validator: (input) =>
                input.trim().isEmpty || DiscordOptions.validId(input.trim())
                ? null
                : _t(
                    'El ID debe contener entre 17 y 20 dígitos.',
                    'The ID must contain 17 to 20 digits.',
                  ),
            onChanged: (input) => _edit(
              (current) => current.copyWith(
                applicationId: input.trim().isEmpty
                    ? DiscordOptions.buildId
                    : input.trim(),
              ),
            ),
          ),
        if (!configured && widget.panel != DiscordPanel.sharing)
          SettingsTile(
            title: _t(
              'Abrir el portal de Discord',
              'Open Discord Developer Portal',
            ),
            buildSubtitle: () => _t(
              'En General Information, copia el Application ID.',
              'Copy the Application ID from General Information.',
            ),
            trailing: const Icon(FluentIcons.open_in_new_tab),
            onTap: widget.openPortal,
          ),
        if (widget.panel != DiscordPanel.application) ...[
          SettingsSwitchTile(
            title: _t(
              'Mostrar título, episodio y progreso',
              'Show title, episode and progress',
            ),
            buildSubtitle: () => _t(
              'Si lo desactivas, solo se muestra si reproduces o pausas.',
              'Turn off to show only playing or paused.',
            ),
            buildValue: () => options.details,
            onChanged: (value) =>
                _edit((current) => current.copyWith(details: value)),
          ),
          if (options.details)
            SettingsSwitchTile(
              title: _t('Mostrar portada', 'Show cover'),
              buildSubtitle: () => _t(
                'Discord recibe la dirección de la portada pública si está disponible.',
                'Discord receives the public cover address when available.',
              ),
              buildValue: () => options.artwork,
              onChanged: (value) =>
                  _edit((current) => current.copyWith(artwork: value)),
            ),
          if (options.details)
            SettingsSwitchTile(
              title: _t(
                'Mostrar botones en Discord',
                'Show buttons on Discord',
              ),
              buildSubtitle: () => _t(
                'Permite abrir la ficha, ver el episodio o instalar Eri. Decide el acceso a cada sala en Watch Party.',
                'Open the anime or episode, or install Eri. Choose room access in Watch Party.',
              ),
              buildValue: () => options.links,
              onChanged: (value) =>
                  _edit((current) => current.copyWith(links: value)),
            ),
          ValueListenableBuilder<GuildBinding?>(
            valueListenable: JiruHubStorage.discordGuild,
            builder: (context, server, _) {
              final pending = JiruHubStorage.credentialPending(
                SettingKey.discordGuild,
              );
              if (server == null && !pending) {
                return SettingsTile(
                  title: _t('Salas de tu servidor', 'Server rooms'),
                  buildSubtitle: () => _t(
                    'Usa /eri sala → Vincular servidor en Discord para listar tus salas públicas o con solicitud en un servidor.',
                    'Use /eri sala → Link server on Discord to list public or approval rooms on one server.',
                  ),
                );
              }
              return SettingsTile(
                title: server == null
                    ? _t('Servidor de Discord', 'Discord server')
                    : _t(
                        'Servidor · ${server.label}',
                        'Server · ${server.label}',
                      ),
                buildSubtitle: () => [
                  if (pending)
                    server == null
                        ? _t(
                            'Desbloquea el llavero y reinicia Eri para recuperar el vínculo.',
                            'Unlock the keyring and restart Eri to restore the link.',
                          )
                        : _t(
                            'Vinculado solo durante esta sesión.',
                            'Linked for this session only.',
                          ),
                  if (id != DiscordOptions.eriId ||
                      !options.active ||
                      !options.details ||
                      !options.links)
                    _t(
                      'Para publicar salas, usa la aplicación de Eri con actividad, título y botones activados.',
                      'To list rooms, use the Eri application with activity, title and buttons enabled.',
                    ),
                  _t('Desvincular servidor', 'Unlink server'),
                ].join(' '),
                trailing: const Icon(FluentIcons.remove_link),
                onTap: () async {
                  final unlink = await showDialog<bool>(
                    context: context,
                    builder: (dialog) => ContentDialog(
                      title: Text(
                        _t('¿Desvincular servidor?', 'Unlink server?'),
                      ),
                      content: Text(
                        _t(
                          'Tus salas dejarán de aparecer en /eri sala. Podrás vincular otro servidor desde Discord.',
                          'Your rooms will disappear from /eri sala. You can link another server from Discord.',
                        ),
                      ),
                      actions: [
                        Button(
                          onPressed: () => Navigator.pop(dialog, false),
                          child: Text(_t('Cancelar', 'Cancel')),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dialog, true),
                          child: Text(_t('Desvincular', 'Unlink')),
                        ),
                      ],
                    ),
                  );
                  if (unlink == true &&
                      identical(server, JiruHubStorage.discordGuild.value)) {
                    await JiruHubStorage.saveDiscordGuild(null);
                  }
                },
              );
            },
          ),
          SettingsTile(
            title: _t('Vista previa de Discord', 'Discord preview'),
            buildSubtitle: () => _t(
              'Prueba los botones con un ejemplo sin compartir actividad.',
              'Preview the buttons with an example without sharing activity.',
            ),
            trailing: const Icon(FluentIcons.preview),
            onTap: () {
              unawaited(
                showDialog<void>(
                  context: context,
                  builder: (_) =>
                      DiscordPreview(options: options, es: widget.es),
                ),
              );
            },
          ),
          if (id == DiscordOptions.eriId)
            SettingsTile(
              title: _t('Añadir Eri a Discord', 'Add Eri to Discord'),
              buildSubtitle: () => _t(
                'Usa /eri para buscar anime y abrir episodios desde Discord. Solo solicita el permiso de comandos.',
                'Use /eri to search for anime and open episodes from Discord. Only commands are requested.',
              ),
              trailing: const Icon(FluentIcons.open_in_new_tab),
              onTap: () async {
                if (!await widget.openExternal(
                  Uri.parse(DiscordOptions.installUrl),
                )) {
                  throw StateError('Discord unavailable');
                }
              },
            ),
          SettingsSwitchTile(
            title: _t(
              'Incluir episodios descargados',
              'Include downloaded episodes',
            ),
            buildSubtitle: () => _t(
              'Permite compartir también la reproducción de descargas.',
              'Allow activity sharing for downloaded episodes too.',
            ),
            buildValue: () => options.downloads,
            onChanged: (value) =>
                _edit((current) => current.copyWith(downloads: value)),
          ),
        ],
      ],
    );
  }
}
