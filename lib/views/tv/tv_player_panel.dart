import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart' show Obx;
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_sidebar.dart';
import 'package:media_kit/media_kit.dart';

import 'tv_menu.dart';

/// Only the open panel subscribes to the relevant media state.
class TvPlayerPanel extends StatelessWidget {
  const TvPlayerPanel({super.key, required this.controller});
  final VideoPlayerController controller;

  void close() => controller.showSidebar.value = false;

  @override
  Widget build(BuildContext context) => SafeArea(
    left: false,
    child: Obx(() => switch (controller.initSidebarTab.value) {
      SidebarTab.episodes => episodes(),
      SidebarTab.qualitys => quality(),
      SidebarTab.audio => tracks(audio: true),
      SidebarTab.tracks => tracks(audio: false),
      SidebarTab.settings => _TvSettings(controller: controller),
      SidebarTab.torrentFiles => TvMenu(
        title: 'Archivos',
        subtitle: 'Esta fuente no ofrece archivos en la TV.',
        count: 0,
        onClose: close,
        itemBuilder: (_, _) => const SizedBox.shrink(),
      ),
    }),
  );

  Widget episodes() {
    final current = controller.index.value;
    final items = controller.playList;
    return TvMenu(
      title: 'Episodios',
      subtitle: controller.segmented ? 'Vuelve a la ficha para cambiar de episodio.'
          : controller.title,
      count: controller.segmented ? 0 : items.length,
      initialIndex: current,
      onClose: close,
      itemBuilder: (_, i) {
        final name = items[i].name.trim();
        return TvMenuItem(
          label: name.isEmpty ? 'Episodio ${i + 1}' : name,
          icon: Icons.play_circle_outline_rounded,
          selected: current == i,
          onTap: () {
            close();
            if (i != current) controller.chooseEpisode(i);
          },
        );
      },
    );
  }

  Widget quality() {
    final resolution = controller.currentQuality.value;
    final files = controller.tvFileQualities;
    if (files.length > 1) {
      final current = controller.currentServerName.value;
      return TvMenu(
        title: 'Calidad',
        subtitle: resolution.isEmpty ? null : 'Reproduciendo en $resolution.',
        count: files.length,
        initialIndex: files.indexWhere((entry) => entry.server == current),
        onClose: close,
        itemBuilder: (_, i) {
          final entry = files[i];
          return TvMenuItem(
            label: '${entry.height}p · ${entry.server}',
            selected: entry.server == current,
            onTap: () {
              close();
              if (entry.server != current) {
                unawaited(controller.switchServer(entry.server));
              }
            },
          );
        },
      );
    }
    final choices = controller.qualityMap.entries.toList();
    final current = controller.selectedQuality;
    return TvMenu(
      title: 'Calidad',
      subtitle: [
        if (resolution.isNotEmpty) 'Reproduciendo en $resolution.',
        if (choices.isEmpty)
          'Este video no ofrece otras resoluciones para elegir.'
        else
          'Al iniciar, Eri prioriza la máxima resolución.',
      ].join(' '),
      count: choices.length,
      initialIndex: choices.indexWhere((entry) => entry.value == current),
      onClose: close,
      itemBuilder: (_, i) {
        final entry = choices[i];
        return TvMenuItem(
          label: entry.key,
          selected: entry.value == current,
          onTap: () {
            close();
            if (entry.value != current) {
              unawaited(controller.switchQuality(entry.value));
            }
          },
        );
      },
    );
  }

  String trackLabel(String? title, String? language, int index) {
    final parts = <String>{
      if (title != null && title.trim().isNotEmpty) title.trim(),
      if (language != null && language.trim().isNotEmpty) language.trim(),
    };
    return parts.isEmpty ? 'Pista $index' : parts.join(' · ');
  }

  Widget tracks({required bool audio}) {
    final player = controller.player;
    return StreamBuilder<Tracks>(
      stream: player.stream.tracks,
      initialData: player.state.tracks,
      builder: (_, snapshot) {
        final tracks = snapshot.data ?? player.state.tracks;
        if (audio) {
          final choices = <AudioTrack>{
            AudioTrack.auto(),
            ...tracks.audio.where((a) => a != AudioTrack.no()),
          }.toList();
          final current = player.state.track.audio;
          return TvMenu(
            title: 'Audio',
            count: choices.length,
            initialIndex: choices.indexOf(current),
            onClose: close,
            itemBuilder: (_, i) {
              final track = choices[i];
              return TvMenuItem(
                label: i == 0 ? 'Automático' : trackLabel(track.title, track.language, i),
                selected: track == current,
                onTap: () {
                  close();
                  unawaited(player.setAudioTrack(track));
                },
              );
            },
          );
        }
        return Obx(() {
          final choices = <SubtitleTrack>{
            SubtitleTrack.no(),
            ...controller.subtitles,
            ...tracks.subtitle.where((s) => s != SubtitleTrack.auto()),
          }.toList();
          final current = player.state.track.subtitle;
          return TvMenu(
            title: 'Subtítulos',
            subtitle: choices.length == 1 ? 'No hay pistas disponibles.' : null,
            count: choices.length,
            initialIndex: choices.indexOf(current),
            onClose: close,
            itemBuilder: (_, i) {
              final track = choices[i];
              return TvMenuItem(
                label: i == 0 ? 'Desactivados' : trackLabel(track.title, track.language, i),
                selected: track == current,
                onTap: () {
                  close();
                  controller.setSubtitleTrack(track);
                },
              );
            },
          );
        });
      },
    );
  }
}

typedef _Setting = ({
  String label,
  String value,
  List<String> choices,
  int selected,
  ValueChanged<int> setValue,
});

_Setting _setting<T>(
  String label,
  T current,
  Map<T, String> options,
  ValueChanged<T> update,
) {
  final entries = options.entries.toList();
  return (
    label: label,
    value: options[current] ?? 'Personalizado',
    choices: entries.map((entry) => entry.value).toList(),
    selected: entries.indexWhere((entry) => entry.key == current),
    setValue: (i) => update(entries[i].key),
  );
}

class _TvSettings extends StatefulWidget {
  const _TvSettings({required this.controller});
  final VideoPlayerController controller;

  @override
  State<_TvSettings> createState() => _TvSettingsState();
}

class _TvSettingsState extends State<_TvSettings> {
  static const colors = <int, String>{
    0xffffffff: 'Blanco',
    0xff000000: 'Negro',
    0xfff44336: 'Rojo',
    0xffff9800: 'Naranja',
    0xffffeb3b: 'Amarillo',
    0xff4caf50: 'Verde',
    0xff00bcd4: 'Cian',
    0xff2196f3: 'Azul',
    0xff9c27b0: 'Morado',
  };
  int selected = 0;
  bool editing = false;

  void open(int index) => setState(() {
    selected = index;
    editing = true;
  });

  void back() => setState(() => editing = false);

  @override
  Widget build(BuildContext context) => Obx(() {
    final c = widget.controller;
    final options = [
      _setting<double>(
        'Velocidad', c.currentSpeed.value,
        {for (final speed in c.speedList) speed: '$speed×'},
        c.chooseSpeed,
      ),
      _setting<PlaylistMode>(
        'Al terminar', c.playMode.value,
        const {
          PlaylistMode.none: 'Siguiente episodio',
          PlaylistMode.single: 'Detener',
          PlaylistMode.loop: 'Repetir episodio',
        },
        (value) => c.playMode.value = value,
      ),
      _setting<BoxFit>(
        'Imagen', c.viewer.value.fit,
        const {
          BoxFit.contain: 'Ajustar',
          BoxFit.cover: 'Recortar',
          BoxFit.fill: 'Estirar',
        },
        (fit) => c.viewer.value = c.viewer.value.copyWith(fit: fit),
      ),
      _setting<double>(
        'Tamaño de subtítulos', c.subtitleFontSize.value,
        {for (int size = 20; size <= 80; size += 2) size.toDouble(): '$size'},
        (value) => c.subtitleFontSize.value = value,
      ),
      _setting<int>(
        'Color del texto', c.subtitleFontColor.value.toARGB32(), colors,
        (value) => c.subtitleFontColor.value = Color(value),
      ),
      _setting<FontWeight>(
        'Grosor', c.subtitleFontWeight.value,
        {FontWeight.normal: 'Normal', FontWeight.bold: 'Negrita'},
        (value) => c.subtitleFontWeight.value = value,
      ),
      _setting<TextAlign>(
        'Alineación', c.subtitleTextAlign.value,
        const {
          TextAlign.left: 'Izquierda',
          TextAlign.center: 'Centro',
          TextAlign.right: 'Derecha',
        },
        (value) => c.subtitleTextAlign.value = value,
      ),
      _setting<int>(
        'Fondo de subtítulos', c.subtitleBackgroundColor.value.toARGB32(), colors,
        (value) => c.subtitleBackgroundColor.value = Color(value),
      ),
      _setting<double>(
        'Opacidad del fondo', c.subtitleBackgroundOpacity.value,
        {for (int percent = 0; percent <= 100; percent += 10)
          percent / 100: '$percent %'},
        (value) => c.subtitleBackgroundOpacity.value = value,
      ),
    ];
    if (!editing) {
      return TvMenu(
        key: const ValueKey('player-settings'),
        title: 'Ajustes',
        subtitle: '→ Abrir opción     ← Volver al video',
        count: options.length,
        initialIndex: selected,
        onClose: () => c.showSidebar.value = false,
        onRight: open,
        itemBuilder: (_, i) => TvMenuItem(
          label: '${options[i].label} · ${options[i].value}',
          icon: Icons.chevron_right_rounded,
          onTap: () => open(i),
        ),
      );
    }
    final setting = options[selected];
    return TvMenu(
      key: ValueKey(selected),
      title: setting.label,
      count: setting.choices.length,
      initialIndex: setting.selected,
      onClose: back,
      itemBuilder: (_, i) => TvMenuItem(
        label: setting.choices[i],
        selected: setting.selected == i,
        onTap: () {
          setting.setValue(i);
          back();
        },
      ),
    );
  });
}
