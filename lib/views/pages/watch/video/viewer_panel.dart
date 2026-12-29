import 'package:flutter/material.dart';
import 'package:get/get.dart' show Obx;
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/discord/discord_playback.dart';
import 'package:jiruhub/services/media/viewer_options.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class ViewerButton extends StatelessWidget {
  const ViewerButton({super.key, required this.controller});
  final VideoPlayerController controller;
  @override
  Widget build(BuildContext context) {
    final es = JiruHubStorage.getSetting(SettingKey.language) == 'es';
    final c = controller;
    return Material(
      type: MaterialType.transparency,
      child: IconButton(
        tooltip: es ? 'Personalizar reproductor' : 'Customize player',
        icon: const Icon(Icons.tune_rounded, color: Colors.white, size: 21),
        onPressed: () => showDialog<void>(
          context: context,
          routeSettings: const RouteSettings(name: 'eri/video-options'),
          builder: (context) => Obx(
            () => ViewerPanel(
              es: es,
              viewer: c.viewer.value,
              apply: (v) => c.viewer.value = v,
              fontSize: c.subtitleFontSize.value,
              onSize: (v) => c.subtitleFontSize.value = v,
              opacity: c.subtitleBackgroundOpacity.value,
              onOpacity: (v) => c.subtitleBackgroundOpacity.value = v,
              styled: c.nativeStyledSubtitles.value,
              activity: c.discordActivity,
              discord: DiscordPlayback.supported && !c.runtime.extension.nsfw
                  ? DiscordOptions.read(
                      JiruHubStorage.getSetting(SettingKey.discordPresence),
                    )
                  : null,
              saveDiscord: (options) => JiruHubStorage.setSetting(
                SettingKey.discordPresence,
                options.toMap(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ViewerPanel extends StatefulWidget {
  const ViewerPanel({
    super.key,
    required this.es,
    required this.viewer,
    required this.apply,
    required this.fontSize,
    required this.onSize,
    required this.opacity,
    required this.onOpacity,
    required this.styled,
    required this.activity,
    required this.discord,
    required this.saveDiscord,
  });
  final bool es, styled;
  final ViewerOptions viewer;
  final ValueChanged<ViewerOptions> apply;
  final double fontSize, opacity;
  final ValueChanged<double> onSize, onOpacity;
  final ValueNotifier<DiscordActivity> activity;
  final DiscordOptions? discord;
  final Future<void> Function(DiscordOptions) saveDiscord;
  @override
  State<ViewerPanel> createState() => _ViewerPanelState();
}

class _ViewerPanelState extends State<ViewerPanel> {
  String t(String es, String en) => widget.es ? es : en;
  late DiscordOptions? discord = widget.discord;
  bool busy = false, saveFailed = false;
  static const mint = Color(0xff80ebd2);
  static const secondary = Color(0xffb8bac9);

  Future<void> save(DiscordOptions Function(DiscordOptions) apply) async {
    final current = discord;
    if (busy || current == null) return;
    final value = apply(current);
    setState(() {
      busy = true;
      saveFailed = false;
    });
    try {
      await widget.saveDiscord(value);
      if (mounted) setState(() => discord = value);
    } catch (_) {
      if (mounted) setState(() => saveFailed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget section(String title) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(
      title,
      style: const TextStyle(
        fontWeight: FontWeight.w700,
        fontSize: 15,
        color: Colors.white,
      ),
    ),
  );
  Widget slider(
    String title,
    String label,
    double value,
    double min,
    double max,
    int steps,
    ValueChanged<double> onChanged,
  ) => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(title, style: const TextStyle(color: secondary)),
          ),
          Text(
            label,
            style: const TextStyle(color: mint, fontWeight: FontWeight.w700),
          ),
        ],
      ),
      Slider(
        value: value.clamp(min, max),
        label: label,
        min: min,
        max: max,
        divisions: steps,
        onChanged: onChanged,
      ),
    ],
  );
  Widget toggle(String title, bool value, ValueChanged<bool>? change) =>
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(
          title,
          style: const TextStyle(color: Colors.white, fontSize: 14),
        ),
        value: value,
        onChanged: busy ? null : change,
      );

  Widget discordPanel(DiscordOptions options) {
    final configured = DiscordOptions.validId(options.applicationId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        section('Discord Rich Presence'),
        toggle(
          t('Compartir actividad en Discord', 'Share activity on Discord'),
          options.active,
          configured
              ? (v) => save((current) => current.copyWith(enabled: v))
              : null,
        ),
        if (!configured)
          Text(
            t(
              'Configura el ID de Discord en Ajustes.',
              'Set up your Discord ID in Settings.',
            ),
          )
        else if (!options.active)
          Text(
            t(
              'Actívalo para mostrar lo que ves en tu perfil de Discord. Necesitas Discord de escritorio abierto.',
              'Enable this to show what you watch on your Discord profile. Keep the Discord desktop app open.',
            ),
            style: const TextStyle(color: secondary, fontSize: 13),
          )
        else ...[
          ValueListenableBuilder<DiscordActivity>(
            valueListenable: widget.activity,
            builder: (context, activity, _) {
              final sent = activity.link == DiscordLink.sent;
              final message = switch (activity.link) {
                DiscordLink.idle => t(
                  'Esperando al reproductor',
                  'Waiting for playback',
                ),
                DiscordLink.connecting => t(
                  'Conectando con Discord…',
                  'Connecting to Discord…',
                ),
                DiscordLink.sent => t('Enviado a Discord', 'Sent to Discord'),
                DiscordLink.rejected => t(
                  'Discord rechazó la actividad. Revisa el ID de la aplicación en Ajustes.',
                  'Discord rejected the activity. Check the application ID in Settings.',
                ),
                DiscordLink.unavailable => t(
                  'Abre Discord de escritorio. Eri volverá a intentarlo.',
                  'Open Discord on desktop. Eri will retry.',
                ),
              };
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xff272944),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(
                            sent
                                ? Icons.check_circle_rounded
                                : Icons.info_outline_rounded,
                            size: 16,
                            color: sent ? mint : secondary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              message,
                              style: TextStyle(
                                color: sent ? mint : secondary,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (sent) ...[
                        const SizedBox(height: 8),
                        Text(
                          activity.title ?? '',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          activity.state ?? '',
                          style: const TextStyle(color: secondary),
                        ),
                        if (activity.buttons.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            activity.buttons.join('  ·  '),
                            style: const TextStyle(
                              color: mint,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
          toggle(
            t('Título, episodio y progreso', 'Title, episode and progress'),
            options.details,
            (v) => save((current) => current.copyWith(details: v)),
          ),
          if (options.details)
            toggle(
              t('Botones en Discord', 'Discord buttons'),
              options.links,
              (v) => save((current) => current.copyWith(links: v)),
            ),
          if (options.details)
            toggle(
              t(
                'Portada pública cuando esté disponible',
                'Public cover when available',
              ),
              options.artwork,
              (v) => save((current) => current.copyWith(artwork: v)),
            ),
        ],
        if (saveFailed)
          Text(
            t(
              'No se pudo guardar. Inténtalo otra vez.',
              'Could not save. Please try again.',
            ),
            style: const TextStyle(color: Colors.orangeAccent),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.viewer;
    return Theme(
      data: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: mint,
          brightness: Brightness.dark,
          primary: mint,
        ),
      ),
      child: Dialog(
        backgroundColor: const Color(0xff191b2b),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 405),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 14, 12, 8),
                child: Row(
                  children: [
                    const Icon(Icons.tune_rounded, color: mint),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        t('Reproductor', 'Player'),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    CloseButton(onPressed: () => Navigator.pop(context)),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      section(t('Encuadre', 'Picture fit')),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final fit in ViewerOptions.fits)
                            ChoiceChip(
                              label: Text(switch (fit) {
                                BoxFit.cover => t('Recortar', 'Crop'),
                                BoxFit.fill => t('Estirar', 'Stretch'),
                                _ => t('Ajustar', 'Fit'),
                              }),
                              selected: view.fit == fit,
                              showCheckmark: false,
                              onSelected: (_) =>
                                  widget.apply(view.copyWith(fit: fit)),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      slider(
                        t('Atenuar imagen', 'Dim picture'),
                        '${view.dim}%',
                        view.dim.toDouble(),
                        0,
                        60,
                        12,
                        (v) => widget.apply(view.copyWith(dim: v.round())),
                      ),
                      section(
                        t(
                          'Ocultar controles después de',
                          'Hide controls after',
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final delay in ViewerOptions.delays)
                            ChoiceChip(
                              label: Text('$delay s'),
                              showCheckmark: false,
                              selected: view.delay == delay,
                              onSelected: (_) =>
                                  widget.apply(view.copyWith(delay: delay)),
                            ),
                        ],
                      ),
                      section(t('Subtítulos', 'Subtitles')),
                      if (widget.styled)
                        Text(
                          t(
                            'La pista actual incluye su propio estilo.',
                            'The current track includes its own styling.',
                          ),
                          style: const TextStyle(color: secondary),
                        )
                      else ...[
                        slider(
                          t('Tamaño', 'Size'),
                          '${widget.fontSize.round()} px',
                          widget.fontSize,
                          16,
                          80,
                          32,
                          widget.onSize,
                        ),
                        slider(
                          t('Opacidad del fondo', 'Background opacity'),
                          '${(widget.opacity * 100).round()}%',
                          widget.opacity,
                          0,
                          1,
                          10,
                          widget.onOpacity,
                        ),
                      ],
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          icon: const Icon(Icons.restart_alt),
                          label: Text(
                            t(
                              'Restablecer imagen y controles',
                              'Reset picture and controls',
                            ),
                          ),
                          onPressed: () {
                            widget.apply(const ViewerOptions());
                          },
                        ),
                      ),
                      if (discord case final options?) ...[
                        const SizedBox(height: 10),
                        const Divider(height: 1),
                        discordPanel(options),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
