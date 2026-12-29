import 'package:fluent_ui/fluent_ui.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';

/// Uses the real renderer with example data. No RPC, account or network access.
class DiscordPreview extends StatefulWidget {
  const DiscordPreview({super.key, required this.options, required this.es});
  final DiscordOptions options;
  final bool es;
  @override
  State<DiscordPreview> createState() => _DiscordPreviewState();
}

class _DiscordPreviewState extends State<DiscordPreview> {
  RoomVisibility mode = RoomVisibility.hidden;
  String t(String spanish, String english) => widget.es ? spanish : english;
  @override
  Widget build(BuildContext context) {
    const sample = DiscordEpisode(
      title: 'Sousou no Frieren',
      episode: '4',
      episodeNumber: 4,
      animeId: 154587,
      season: 1,
    );
    final options = widget.options;
    // Never use an actual room or expose a clickable fabricated invite.
    final preview = sample.render(
      DiscordOptions(
        enabled: true,
        details: options.details,
        links: options.links,
        artwork: options.artwork,
      ),
      PresenceTime(
        playing: true,
        seconds: 468,
        duration: 1440,
        speed: 1,
        now: 1000,
      ),
      es: widget.es,
      room: mode == RoomVisibility.hidden
          ? null
          : (link: RoomLink.forHost(mode, List.filled(32, 1)), people: 2),
    );
    return ContentDialog(
      title: Text(t('Vista previa de Discord', 'Discord preview')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              t(
                'Ejemplo local. No publica actividad en tu perfil.',
                'Local example. Nothing is published to your profile.',
              ),
            ),
            if (options.details && options.links) ...[
              const SizedBox(height: 14),
              Wrap(
                runSpacing: 6,
                spacing: 6,
                children: [
                  for (final item in RoomVisibility.values)
                    ToggleButton(
                      checked: item == mode,
                      onChanged: (_) => setState(() => mode = item),
                      child: Text(switch (item) {
                        RoomVisibility.hidden => t('Sin sala', 'No room'),
                        RoomVisibility.public => t('Pública', 'Public'),
                        RoomVisibility.request => t(
                          'Con solicitud',
                          'By request',
                        ),
                      }),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                color: const Color(0xff23242a),
                borderRadius: BorderRadius.circular(16),
              ),
              padding: const EdgeInsets.all(16),
              child: DefaultTextStyle(
                style: DefaultTextStyle.of(context).style.copyWith(
                  color: const Color(0xffe8e8ed),
                  fontSize: 14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.asset(
                            'assets/icon/sameeri.png',
                            width: 58,
                            height: 58,
                            cacheWidth: 116,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t('Viendo Eri', 'Watching Eri'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(preview.details ?? ''),
                              Text(
                                preview.state ?? '',
                                style: const TextStyle(
                                  color: Color(0xffc3c4cf),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (preview.timestamps != null) ...[
                      const SizedBox(height: 16),
                      const ClipRRect(
                        borderRadius: BorderRadius.all(Radius.circular(4)),
                        child: SizedBox(
                          height: 4,
                          child: ColoredBox(
                            color: Color(0xff474857),
                            child: FractionallySizedBox(
                              widthFactor: 0.325,
                              alignment: Alignment.centerLeft,
                              child: ColoredBox(color: Color(0xffabafff)),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        '07:48 / 24:00',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xffc3c4cf),
                        ),
                      ),
                    ],
                    if (preview.buttons != null)
                      for (final label in preview.buttons!)
                        Container(
                          margin: const EdgeInsets.only(top: 9),
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: const Color(0xff40414b),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            label.label,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              t(
                'Las salas empiezan ocultas. El anfitrión puede cambiar el acceso en Watch Party.',
                'Rooms start hidden. The host can change access in Watch Party.',
              ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t('Cerrar', 'Close')),
        ),
      ],
    );
  }
}
