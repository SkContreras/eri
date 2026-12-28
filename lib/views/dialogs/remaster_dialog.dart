import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/services/media/episode_remaster.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:path/path.dart' as p;

class RemasterDialog extends StatefulWidget {
  const RemasterDialog({
    super.key,
    required this.entry,
    required this.manager,
    required this.spanish,
  });
  final DownloadEntry entry;
  final EpisodeDownloadManager manager;
  final bool spanish;

  @override
  State<RemasterDialog> createState() => _RemasterDialogState();
}

class _RemasterDialogState extends State<RemasterDialog> {
  RemasterEngine engine = RemasterEngine.cpu;
  bool temporal = true;
  EpisodeRemaster? job;
  File? saved;
  RemasterFailure? failure;
  bool picking = false;
  bool stopping = false;

  String t(String es, String en) => widget.spanish ? es : en;

  String message(RemasterFailure error) => switch (error) {
    RemasterFailure.tools => t(
      'Instala FFmpeg y FFprobe en el PATH y vuelve a abrir Sameeri.',
      'Install FFmpeg and FFprobe on PATH and restart Sameeri.',
    ),
    RemasterFailure.source => t(
      'No se pudo verificar el episodio local.',
      'Could not verify the local episode.',
    ),
    RemasterFailure.destination => t(
      'Usa un nombre nuevo fuera de la biblioteca de descargas y verifica el espacio libre.',
      'Choose a new name outside the downloads library and check available space.',
    ),
    RemasterFailure.unsupported => t(
      'Este formato o resolución no es compatible con el método elegido.',
      'This format or resolution is unsupported by the selected method.',
    ),
    RemasterFailure.model => t(
      'El modelo no se pudo ejecutar. Comprueba VSPipe, BestSource, vs-mlrt, NCNN y los modelos.',
      'Model unavailable. Check VSPipe, BestSource, vs-mlrt, NCNN and the model files.',
    ),
    RemasterFailure.gpu => t(
      'No se pudo usar Vulkan o libplacebo. Puedes usar el método de CPU.',
      'Vulkan or libplacebo unavailable. You can select CPU processing.',
    ),
    RemasterFailure.encode => t(
      'No se pudo codificar o verificar la copia. Se conserva el original.',
      'Could not encode or verify the copy. The original is unchanged.',
    ),
    RemasterFailure.cancelled => t(
      'Exportación cancelada. Se conserva el original.',
      'Export cancelled. The original is unchanged.',
    ),
  };

  Future<void> _export() async {
    if (job != null || picking) return;
    setState(() {
      picking = true;
      failure = null;
    });
    final entry = widget.entry;
    final manager = widget.manager;
    final folder = manager.folder;
    try {
      if (folder == null) throw RemasterFailure.source;
      if (EpisodeRemaster.tool('ffmpeg') == null ||
          EpisodeRemaster.tool('ffprobe') == null) {
        throw RemasterFailure.tools;
      }
      if (engine.neural && EpisodeRemaster.tool('vspipe') == null) {
        throw RemasterFailure.model;
      }
      final label = '${entry.title} - ${entry.episode}'
          .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
          .trim();
      final path = await FilePicker.platform.saveFile(
        dialogTitle: t('Guardar una copia', 'Save a copy'),
        type: FileType.custom,
        allowedExtensions: const ['mkv'],
        fileName: 'Sameeri - ${String.fromCharCodes(label.runes.take(85))}.mkv',
      );
      if (path == null || !mounted || PlaybackShutdown.shared.isShuttingDown) {
        return;
      }
      final out = File(p.extension(path).isEmpty ? '$path.mkv' : path);
      final worker = EpisodeRemaster(engine: engine, temporal: temporal);
      setState(() {
        job = worker;
        stopping = false;
      });
      final done = Completer<void>();
      final shutdown = PlaybackShutdown.shared.register(
        name: 'Local episode export',
        close: () {
          worker.cancel();
          return done.future;
        },
      );
      try {
        final local = await manager.open(entry.id);
        if (local == null) throw RemasterFailure.source;
        try {
          saved = await worker.export(
            local: local,
            destination: out,
            library: Directory(folder),
          );
        } finally {
          manager.close(entry.id);
        }
      } finally {
        done.complete();
        await shutdown.close();
        job = null;
        worker.progress.dispose();
      }
    } on RemasterFailure catch (error) {
      failure = error;
    } catch (_) {
      failure = RemasterFailure.destination;
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  @override
  void dispose() {
    job?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final worker = job;
    final protected = VanguardGuard.shared.blockNow;
    final busy = worker != null || picking;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(t('Remasterizar episodio', 'Remaster episode')),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${widget.entry.title} · ${widget.entry.episode}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 16),
              if (saved != null) ...[
                Text(t('Copia verificada y guardada', 'Verified copy saved')),
                const SizedBox(height: 8),
                SelectableText(saved!.path),
              ] else if (worker == null) ...[
                Text(
                  t(
                    'Crea un MKV de hasta 1080p con el audio y los subtítulos. El episodio original se conserva.',
                    'Creates an MKV up to 1080p with audio and subtitles. The original episode is preserved.',
                  ),
                ),
                const SizedBox(height: 16),
                DropdownButton<RemasterEngine>(
                  key: const ValueKey('export-engine'),
                  value: engine,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: RemasterEngine.cpu,
                      child: Text(
                        t(
                          'CPU · Limpieza y Lanczos',
                          'CPU · Cleanup and Lanczos',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: RemasterEngine.ultraSd,
                      enabled: !protected,
                      child: const Text('Ultra SD · Anime4K ≤ 480p'),
                    ),
                    DropdownMenuItem(
                      value: RemasterEngine.cugan,
                      enabled: !protected,
                      child: const Text('Real-CUGAN ≤ 720p'),
                    ),
                    DropdownMenuItem(
                      value: RemasterEngine.animeVideoV3,
                      enabled: !protected,
                      child: const Text(
                        'Real-ESRGAN AnimeVideoV3 ≤ 720p',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  onChanged: picking
                      ? null
                      : (v) => setState(() {
                          engine = v ?? engine;
                          failure = null;
                        }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t('Limpieza temporal', 'Temporal denoising')),
                  value: temporal,
                  onChanged: picking
                      ? null
                      : (v) => setState(() => temporal = v),
                ),
                Text(
                  t(
                    'Requiere FFmpeg y FFprobe. El procesamiento es local y puede tardar más que el episodio.',
                    'Requires FFmpeg and FFprobe. Local processing can take longer than the episode.',
                  ),
                ),
                if (engine == RemasterEngine.ultraSd)
                  Text(
                    t(
                      'Necesita Vulkan y FFmpeg con libplacebo.',
                      'Requires Vulkan and FFmpeg with libplacebo.',
                    ),
                  ),
                if (engine.neural)
                  Text(
                    t(
                      'Necesita VSPipe R81 o posterior, BestSource, vs-mlrt, NCNN Vulkan y el modelo elegido.',
                      'Requires VSPipe R81 or later, BestSource, vs-mlrt, NCNN Vulkan and the selected model.',
                    ),
                  ),
                if (protected)
                  Text(
                    t(
                      'Vanguard activo o sin verificar. Solo está disponible la CPU.',
                      'Vanguard is active or unverified. Only CPU processing is available.',
                    ),
                  ),
                if (failure != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    message(failure!),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ] else
                ValueListenableBuilder<double?>(
                  valueListenable: worker.progress,
                  builder: (context, value, _) => Column(
                    children: [
                      LinearProgressIndicator(value: value),
                      const SizedBox(height: 10),
                      Text(
                        stopping
                            ? t('Cancelando…', 'Cancelling…')
                            : value == null
                            ? t('Preparando vídeo…', 'Preparing video…')
                            : '${(value * 100).floor()}%',
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (worker != null)
            TextButton(
              onPressed: stopping
                  ? null
                  : () {
                      setState(() => stopping = true);
                      worker.cancel();
                    },
              child: Text(t('Cancelar', 'Cancel')),
            )
          else
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: Text(t('Cerrar', 'Close')),
            ),
          if (saved == null && worker == null)
            FilledButton(
              onPressed: busy || (protected && engine != RemasterEngine.cpu)
                  ? null
                  : _export,
              child: Text(t('Guardar copia…', 'Save copy…')),
            ),
        ],
      ),
    );
  }
}
