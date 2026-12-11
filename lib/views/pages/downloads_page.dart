import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart' show Get, GetNavigation;
import 'package:jiruhub/services/media/episode_video_controller.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as paths;
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';

String downloadsText(BuildContext context, String es, String en) =>
  Localizations.localeOf(context).languageCode == 'es' ? es : en;

String downloadStateLabel(BuildContext c, DownloadState state) => switch (state) {
  DownloadState.queued => downloadsText(c, 'En cola', 'Queued'),
  DownloadState.resolving => downloadsText(c, 'Buscando descarga', 'Finding download'),
  DownloadState.downloading => downloadsText(c, 'Descargando', 'Downloading'),
  DownloadState.verifying => downloadsText(c, 'Verificando', 'Verifying'),
  DownloadState.paused => downloadsText(c, 'En pausa', 'Paused'),
  DownloadState.completed => downloadsText(c, 'Disponible sin conexión', 'Available offline'),
  DownloadState.failed => downloadsText(c, 'Error', 'Failed'),
  DownloadState.cancelled => downloadsText(c, 'Cancelada', 'Cancelled'),
  DownloadState.unavailable => downloadsText(c, 'No disponible', 'Unavailable'),
};

String downloadErrorLabel(BuildContext c, String? code) => switch (code) {
  'noDownloadSource' || 'noAuthorizedSource' => downloadsText(c, 'La fuente no ofrece un enlace MP4 o HLS compatible con descargas.', 'The source does not offer a downloadable MP4 or HLS link.'),
  'unsupportedHls' || 'unsupportedMedia' || 'unsupportedAudio' => downloadsText(c, 'Formato o pistas no compatibles con descargas.', 'Unsupported download format or tracks.'),
  'missingFile' => downloadsText(c, 'Archivo local ausente o dañado.', 'Local file missing or damaged.'),
  'insufficientSpace' => downloadsText(c,'Espacio insuficiente o cuota de descargas agotada.','Insufficient free space or download quota reached.'),
  'storageError' || 'sizeLimit' => downloadsText(c, 'Error de almacenamiento o límite de tamaño.', 'Storage error or size limit.'),
  'reopenEpisode' => downloadsText(c, 'Esta fuente no ofrece un identificador persistente. Abre la ficha para reintentar.', 'This source has no stable locator. Reopen the episode to retry.'),
  'resolutionError' => downloadsText(c, 'No se pudo consultar la fuente; puedes reintentar.', 'Could not resolve the source; you can retry.'),
  'sourceUnavailable' => downloadsText(c, 'La fuente ya no está disponible.', 'Source no longer available.'),
  'httpError' => downloadsText(c, 'El servidor rechazó la descarga o el enlace caducó. Puedes reintentar.', 'The server rejected the download or the link expired. You can retry.'),
  'invalidMedia' => downloadsText(c, 'El servidor no devolvió un vídeo completo y válido.', 'The server did not return a complete, valid video.'),
  'unsafeAddress' => downloadsText(c, 'Dirección no permitida.', 'Address not permitted.'),
  _ => downloadsText(c, 'No se pudo completar la transferencia.', 'Transfer could not be completed.'),
};

String downloadSize(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return (bytes / (1024 * 1024 * 1024)).toStringAsFixed(2) + ' GB';
  if (bytes >= 1024 * 1024) return (bytes / (1024 * 1024)).toStringAsFixed(1) + ' MB';
  return (bytes / 1024).toStringAsFixed(0) + ' KB';
}

Future<void> openDownloadedEpisode(BuildContext context, DownloadEntry entry,
    {EpisodeDownloadRequest? repairRequest}) async {
  final manager = episodeDownloads;
  final local = await manager.open(entry.id);
  if (!context.mounted) {
    if (local != null) manager.close(entry.id);
    return;
  }
  if (local == null) {
    if (!manager.isPlaying(entry.id)) {
      final repair = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        title: Text(downloadsText(c, 'No se puede reproducir', 'Cannot play')),
        content: Text(downloadErrorLabel(c, entry.error ?? 'missingFile')),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false),
            child: Text(downloadsText(c, 'Cerrar', 'Close'))),
          if (repairRequest != null && entry.error == 'missingFile')
            TextButton(onPressed: () => Navigator.of(c).pop(true),
              child: Text(downloadsText(c, 'Volver a descargar', 'Download again'))),
        ]));
      if (repair == true && repairRequest != null) await manager.enqueue(repairRequest);
    }
    return;
  }
  try {
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
      builder: (_) => _OfflineEpisodePlayer(entry: entry, local: local)));
  } catch (_) {
    manager.close(entry.id);
  }
}

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});
  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  final manager = episodeDownloads;
  int filter = 0;
  bool _openingOpenCatalog = false;
  static const _openPackage = 'eriopenanimation';

  @override
  void initState() {
    super.initState();
    unawaited(manager.initialize());
  }

  Future<void> _openDownloadableCatalog() async {
    if (_openingOpenCatalog) return;
    setState(() => _openingOpenCatalog = true);
    try {
      if (!ExtensionUtils.installedExtensions.containsKey(_openPackage)) {
        final script = await rootBundle.loadString('extensions/eriopenanimation.js');
        if (!mounted) return;
        // A deliberate tap installs only this packaged extension. Never
        // replace an already installed script or silently re-enable a source.
        await ExtensionUtils.installByScript(script, context);
      }
      if (!mounted) return;
      if (!SearchSourceAccess.canOpen(_openPackage)) {
        await showDialog<void>(context:context,builder:(c)=>AlertDialog(
          title:Text(downloadsText(c,'Fuente desactivada','Source disabled')),
          content:Text(downloadsText(c,'Activa Animación libre en Extensiones para abrir el catálogo.',
            'Enable Open animation in Extensions to open the catalog.')),
          actions:[TextButton(onPressed:()=>Navigator.of(c).pop(),
            child:Text(downloadsText(c,'Cerrar','Close')))]));
        return;
      }
      const episode = 'caminandes';
      if (Platform.isAndroid) {
        await Get.to<void>(() => DetailPage(package: _openPackage, url: episode,
          tag: DiscoverNavigation.detailTag(_openPackage, episode)));
      } else {
        await router.push<void>(DiscoverNavigation.detailLocation(_openPackage, episode)!);
      }
    } catch (_) {
      if (mounted) {
        await showDialog<void>(context:context,builder:(c)=>AlertDialog(
          title:Text(downloadsText(c,'No se pudo abrir la fuente','Could not open source')),
          content:Text(downloadsText(c,'Comprueba la instalación de Animación libre en Extensiones e inténtalo de nuevo.',
            'Check the Open animation installation in Extensions and try again.')),
          actions:[TextButton(onPressed:()=>Navigator.of(c).pop(),
            child:Text(downloadsText(c,'Cerrar','Close')))]));
      }
    } finally {
      if (mounted) setState(()=>_openingOpenCatalog=false);
    }
  }

  Future<void> _chooseFolder() async {
    try {
      final parent = await FilePicker.platform.getDirectoryPath();
      if (parent == null || !mounted) return;
      await manager.chooseFolder(Directory(paths.join(parent, 'SameeriDownloads')),
        (path) => JiruHubStorage.settings.put(episodeDownloadFolderKey, path));
    } catch (_) {
      if (mounted) {
        await showDialog<void>(context: context, builder: (c) => AlertDialog(
          title: Text(downloadErrorLabel(c, 'storageError')),
          content: Text(downloadsText(c, 'Elige una carpeta vacía; cambia la ubicación solo con la biblioteca vacía.',
            'Choose an empty folder; change location only with an empty library.')),
          actions: [TextButton(onPressed: () => Navigator.of(c).pop(),
            child: Text(downloadsText(c, 'Cerrar', 'Close')))]));
      }
    }
  }

  bool _matches(DownloadEntry entry) => switch (filter) {
    1 => entry.running || entry.state == DownloadState.paused,
    2 => entry.state == DownloadState.completed,
    3 => const {DownloadState.failed, DownloadState.unavailable,
      DownloadState.cancelled}.contains(entry.state),
    _ => true,
  };

  Future<void> _delete(DownloadEntry entry) async {
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text(downloadsText(c, 'Eliminar descarga', 'Delete download')),
      content: Text(entry.title + ' · ' + entry.episode),
      actions: [
        TextButton(onPressed: () => Navigator.of(c).pop(false),
          child: Text(downloadsText(c, 'Cancelar', 'Cancel'))),
        TextButton(onPressed: () => Navigator.of(c).pop(true),
          child: Text(downloadsText(c, 'Eliminar', 'Delete'))),
      ]));
    if (ok != true || !mounted) return;
    try { await manager.delete(entry.id); }
    catch (_) {
      if (mounted) {
        await showDialog<void>(context: context, builder: (c) => AlertDialog(
          title: Text(downloadErrorLabel(c, 'storageError')),
          actions: [TextButton(onPressed: () => Navigator.of(c).pop(),
            child: Text(downloadsText(c, 'Cerrar', 'Close')))]));
      }
    }
  }

  Widget _entry(DownloadEntry entry) {
    final playing = manager.isPlaying(entry.id);
    final completed = entry.state == DownloadState.completed;
    final retry = manager.canRetry(entry.id) && !entry.running && !completed;
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(completed ? Icons.check_circle_outline : Icons.movie_outlined, size: 28),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(entry.episode, style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(entry.group, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(downloadStateLabel(context, entry.state) + ' · ' + downloadSize(entry.received)),
          ])),
          if (entry.canOpen) IconButton(icon: const Icon(Icons.play_arrow),
            tooltip: downloadsText(context, 'Reproducir', 'Play'),
            onPressed: playing ? null : () => openDownloadedEpisode(context, entry)),
          if (entry.running) ...[
            IconButton(icon: const Icon(Icons.pause), tooltip: downloadsText(context, 'Pausar', 'Pause'),
              onPressed: () => manager.stop(entry.id, pause: true)),
            IconButton(icon: const Icon(Icons.close), tooltip: downloadsText(context, 'Cancelar', 'Cancel'),
              onPressed: () => manager.stop(entry.id, pause: false)),
          ],
          if (retry) IconButton(icon: const Icon(Icons.refresh),
            tooltip: downloadsText(context, 'Reanudar / reintentar', 'Resume / retry'),
            onPressed: () => manager.retry(entry.id)),
          if (!entry.running) IconButton(icon: const Icon(Icons.delete_outline),
            tooltip: downloadsText(context, 'Eliminar', 'Delete'),
            onPressed: playing ? null : () => _delete(entry)),
        ]),
        if (entry.running) Padding(padding: const EdgeInsets.only(top: 8),
          child: LinearProgressIndicator(value: entry.fraction)),
        if (entry.error != null) Padding(padding: const EdgeInsets.only(top: 6),
          child: Text(downloadErrorLabel(context, entry.error))),
        if (!retry && !entry.running && !completed && entry.error == null)
          Text(downloadErrorLabel(context, 'reopenEpisode')),
      ],
    )));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: manager, builder: (c, _) {
    final items = manager.entries.where(_matches).toList();
    final groups = <String, List<DownloadEntry>>{};
    for (final e in items) { groups.putIfAbsent(e.seriesKey, () => []).add(e); }
    final labels = [
      downloadsText(context, 'Todas', 'All'),
      downloadsText(context, 'En curso', 'In progress'),
      downloadsText(context, 'Completadas', 'Completed'),
      downloadsText(context, 'Errores', 'Errors'),
    ];
    return Material(color: Colors.transparent, child: SafeArea(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(downloadsText(context, 'Descargas', 'Downloads'),
              style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 8),
            Text(downloadsText(context, 'Almacenamiento: ', 'Storage: ') + downloadSize(manager.totalBytes) + ' / ' + downloadSize(manager.quotaBytes)),
            if (manager.folder != null) SelectableText(manager.folder!, style: Theme.of(context).textTheme.bodySmall),
            Wrap(spacing:8,runSpacing:4,children:[
              TextButton.icon(onPressed: manager.canChangeFolder ? _chooseFolder : null,
                icon: const Icon(Icons.folder_open), label: Text(downloadsText(context,'Cambiar carpeta','Change folder'))),
              TextButton.icon(onPressed:_openingOpenCatalog?null:_openDownloadableCatalog,
                icon:const Icon(Icons.video_library_outlined),
                label:Text(downloadsText(context,'Catálogo de animación libre','Open animation catalog'))),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (var i = 0; i < labels.length; i++)
                ChoiceChip(label: Text(labels[i]), selected: i == filter,
                  onSelected: (_) => setState(() => filter = i)),
            ]),
          ])),
        Expanded(child: !manager.ready
          ? Center(child: manager.storageError == null ? const CircularProgressIndicator()
            : Column(mainAxisSize: MainAxisSize.min, children: [
                Text(downloadErrorLabel(context, manager.storageError)),
                TextButton(onPressed: manager.initialize,
                  child: Text(downloadsText(context, 'Reintentar', 'Retry'))),
              ]))
          : items.isEmpty
            ? Center(child: Padding(padding: const EdgeInsets.all(20),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.download_for_offline_outlined, size: 56),
                const SizedBox(height: 12),
                Text(downloadsText(context, 'Todavía no hay descargas aquí.', 'No downloads here yet.')),
                Text(downloadsText(context, 'Usa el botón de descarga de un episodio.', 'Use the download button on an episode.')),
              ])))
            : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 20), children: [
              for (final group in groups.entries) ...[
                Padding(padding: const EdgeInsets.all(8), child: Text(group.value.first.title,
                  style: Theme.of(context).textTheme.titleLarge)),
                for (final entry in group.value) _entry(entry),
                const SizedBox(height: 12),
              ],
            ])),
      ],
    )));
  });
}

/// Local-only route. No extension runtime, catalog lookup or playback recovery.
class _OfflineEpisodePlayer extends StatefulWidget {
  const _OfflineEpisodePlayer({required this.entry, required this.local});
  final DownloadEntry entry;
  final LocalDownload local;
  @override
  State<_OfflineEpisodePlayer> createState() => _OfflineEpisodePlayerState();
}

class _OfflineEpisodePlayerState extends State<_OfflineEpisodePlayer> {
  late final EpisodePlaybackLease lease;
  late final Future<void> startup;
  Player? player;
  VideoController? video;
  StreamSubscription<String>? errors;
  Timer? saveTimer;
  bool loading = true, failed = false, closing = false, opened = false;

  @override
  void initState() {
    super.initState();
    lease = PlaybackIsolation.shared.reserveEpisode();
    startup = _start();
  }

  Future<void> _start() async {
    try {
      await lease.ready;
      if (closing) return;
      final p = player = Player(configuration:const PlayerConfiguration(
        protocolWhitelist:['file','data']));
      video = createEpisodeVideoController(p);
      errors = p.stream.error.listen((_) {
        if (mounted && !closing) setState(() => failed = true);
      });
      await p.open(Media(widget.local.file.uri.toString()), play: false);
      if (closing) return;
      if (widget.local.audio != null) {
        await p.setAudioTrack(AudioTrack.uri(widget.local.audio!.uri.toString()));
      }
      if (closing || failed) return;
      opened = true;
      if (widget.entry.position > 0) {
        final duration = p.state.duration.inSeconds;
        final resume = duration > 0 && widget.entry.position >= duration - 2 ? 0 : widget.entry.position;
        if (resume > 0) await p.seek(Duration(seconds: resume));
      }
      if (closing) return;
      await p.play();
      if (closing) return;
      saveTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!closing && !failed && opened && p.state.playing) {
          unawaited(episodeDownloads.savePosition(widget.entry.id, p.state.position));
        }
      });
      if (mounted) setState(() => loading = false);
    } catch (_) {
      if (mounted && !closing) setState(() { failed = true; loading = false; });
    }
  }

  Future<void> _release() async {
    try {
      await startup;
      final p = player;
      await errors?.cancel();
      if (p != null) {
        if (opened && !failed) await episodeDownloads.savePosition(widget.entry.id, p.state.position);
        await p.dispose();
      }
    } catch (_) { /* Always release the local lease. */ }
    finally {
      lease.release();
      episodeDownloads.close(widget.entry.id);
    }
  }

  @override
  void dispose() {
    closing = true;
    saveTimer?.cancel();
    unawaited(_release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = player;
    return Scaffold(backgroundColor: Colors.black, appBar: AppBar(
      title: Text(widget.entry.title + ' · ' + widget.entry.episode)),
      body: failed ? Center(child: Text(downloadsText(context, 'No se pudo reproducir el archivo local.', 'Could not play the local file.'),
        style: const TextStyle(color: Colors.white)))
      : loading || p == null || video == null ? const Center(child: CircularProgressIndicator())
      : Column(children: [
        Expanded(child: Video(controller: video!, controls: (_) => const SizedBox.shrink())),
        StreamBuilder<Duration>(stream: p.stream.position, initialData: p.state.position,
          builder: (context, snapshot) {
            final duration = p.state.duration.inMilliseconds;
            final position = snapshot.data?.inMilliseconds ?? 0;
            return Slider(value: duration <= 0 ? 0 : position.clamp(0,duration).toDouble(),
              max: duration <= 0 ? 1 : duration.toDouble(),
              onChanged: duration <= 0 ? null : (value) => p.seek(Duration(milliseconds: value.round())));
          }),
        SafeArea(top: false, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(icon: const Icon(Icons.replay_10, color: Colors.white),
            onPressed: () => p.seek(Duration(seconds: (p.state.position.inSeconds - 10).clamp(0,1<<31).toInt()))),
          StreamBuilder<bool>(stream: p.stream.playing, initialData: p.state.playing,
            builder: (_, snap) => IconButton(icon: Icon(snap.data == true ? Icons.pause : Icons.play_arrow, color: Colors.white),
              onPressed: () => p.playOrPause())),
          IconButton(icon: const Icon(Icons.forward_10, color: Colors.white),
            onPressed: () => p.seek(Duration(seconds: (p.state.position.inSeconds + 10).clamp(0,p.state.duration.inSeconds).toInt()))),
          if (widget.local.subtitles.isNotEmpty) PopupMenuButton<String>(
            icon: const Icon(Icons.subtitles_outlined, color: Colors.white),
            tooltip: downloadsText(context, 'Subtítulos', 'Subtitles'),
            itemBuilder: (_) => [
              PopupMenuItem<String>(value: '', child: Text(downloadsText(context, 'Sin subtítulos', 'No subtitles'))),
              for (final sub in widget.local.subtitles.entries)
                PopupMenuItem<String>(value: sub.key.path, child: Text(sub.value)),
            ],
            onSelected: (path) async {
              if (path.isNotEmpty) {
                final file = widget.local.subtitles.keys.firstWhere((f) => f.path == path);
                await p.setSubtitleTrack(SubtitleTrack.uri(file.uri.toString(), title: widget.local.subtitles[file]));
              } else { await p.setSubtitleTrack(SubtitleTrack.no()); }
            }),
        ])),
      ]));
  }
}
