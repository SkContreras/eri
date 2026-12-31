import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/dialogs/remaster_dialog.dart';
import 'package:jiruhub/views/widgets/watch/restoration_comparison.dart';
import 'package:jiruhub/services/media/episode_activity.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';
import 'package:jiruhub/views/widgets/shell/eri_guide.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/compatible_video.dart';
import 'package:flutter/services.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:jiruhub/services/media/episode_video_controller.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/views/pages/watch/video/anime4k_button.dart';
import 'package:jiruhub/views/pages/watch/video/anime4k_badge.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as paths;
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/utils/log.dart';

String downloadsText(BuildContext context, String es, String en) {
  final locale =
      FlutterI18n.currentLocale(context) ?? Localizations.localeOf(context);
  return locale.languageCode == 'es' ? es : en;
}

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
  'reopenEpisode' => downloadsText(c, 'Abre la ficha de la serie y vuelve a elegir el episodio para reintentar.', 'Reopen the episode from the series page to retry.'),
  'resolutionError' => downloadsText(c, 'No se pudo consultar la fuente; puedes reintentar.', 'Could not resolve the source; you can retry.'),
  'sourceUnavailable' => downloadsText(c, 'La fuente ya no está disponible.', 'Source no longer available.'),
  'retryLater' => downloadsText(c, 'El servidor pide una pausa. Puedes reintentar más tarde.', 'The server requested a pause. Try again later.'),
  'httpError' => downloadsText(c, 'El servidor rechazó la descarga o el enlace caducó. Puedes reintentar.', 'The server rejected the download or the link expired. You can retry.'),
  'invalidMedia' => downloadsText(c, 'El servidor no devolvió un vídeo completo y válido.', 'The server did not return a complete, valid video.'),
  'transferError' || 'incomplete' => downloadsText(
    c,
    'La transferencia se interrumpió. Puedes reintentar la descarga.',
    'The transfer was interrupted. You can retry the download.',
  ),
  'unsafeAddress' => downloadsText(c, 'Dirección no permitida.', 'Address not permitted.'),
  _ => downloadsText(c, 'No se pudo completar la transferencia.', 'Transfer could not be completed.'),
};

Future<void> showDownloadStorageError(
  BuildContext context, {
  bool choosingFolder = false,
}) => showDialog<void>(
  context: context,
  builder: (dialog) => AlertDialog(
    title: Text(downloadErrorLabel(dialog, 'storageError')),
    content: choosingFolder
        ? Text(downloadsText(
            dialog,
            'Elige una carpeta vacía. Solo puedes cambiarla si la biblioteca está vacía.',
            'Choose an empty folder. You can only change it when the library is empty.',
          ))
        : null,
    actions: [
      TextButton(
        onPressed: () => Navigator.of(dialog).pop(),
        child: Text(downloadsText(dialog, 'Cerrar', 'Close')),
      ),
    ],
  ),
);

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
      builder: (_) => CompatibleVideo(
        child: _OfflineEpisodePlayer(entry: entry, local: local))));
  } catch (_) {
    manager.close(entry.id);
  }
}

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});
  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

enum _DownloadFilter {
  all,
  active,
  completed,
  errors;

  static _DownloadFilter forEntry(DownloadEntry entry) => switch (entry.state) {
    DownloadState.completed => completed,
    DownloadState.failed ||
    DownloadState.unavailable ||
    DownloadState.cancelled => errors,
    _ => active,
  };

  String label(BuildContext context) => switch (this) {
    all => downloadsText(context, 'Todas', 'All'),
    active => downloadsText(context, 'En curso', 'In progress'),
    completed => downloadsText(context, 'Completadas', 'Completed'),
    errors => downloadsText(context, 'Errores', 'Errors'),
  };
}

class _DownloadsPageState extends State<DownloadsPage> {
  final manager = episodeDownloads;
  _DownloadFilter _filter = _DownloadFilter.all;

  @override
  void initState() {
    super.initState();
    unawaited(manager.initialize());
  }

  Future<void> _chooseFolder() async {
    try {
      final parent = await FilePicker.platform.getDirectoryPath();
      if (parent == null || !mounted) return;
      await manager.chooseFolder(Directory(paths.join(parent, 'SameeriDownloads')),
        (path) => JiruHubStorage.settings.put(episodeDownloadFolderKey, path));
    } catch (_) {
      if (mounted) await showDownloadStorageError(context, choosingFolder: true);
    }
  }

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
      if (mounted) await showDownloadStorageError(context);
    }
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 14,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _DownloadIcon(
              icon: Icons.download_rounded,
              color: colors.primary,
              size: 48,
            ),
            const SizedBox(width: 14),
            Flexible(
              child: SectionHeading(downloadsText(context, 'Descargas', 'Downloads')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _storage(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final folder = manager.folder;
    final bytes = manager.totalBytes;
    final quota = manager.quotaBytes;
    return _DownloadPanel(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _DownloadIcon(
                  icon: Icons.storage_rounded,
                  color: colors.primary,
                  size: 34,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    downloadsText(context, 'Almacenamiento', 'Storage'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              downloadSize(bytes),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              downloadsText(
                context,
                'de ${downloadSize(quota)}',
                'of ${downloadSize(quota)}',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: (bytes / quota).clamp(0.0, 1.0),
              minHeight: 6,
              borderRadius: BorderRadius.circular(8),
              semanticsLabel: downloadsText(
                context,
                'Cuota de descargas usada',
                'Download quota used',
              ),
            ),
            const SizedBox(height: 14),
            Divider(color: colors.outlineVariant),
            if (folder != null) ...[
              Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: folder,
                      child: Text(
                        paths.basename(folder),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    tooltip: downloadsText(context, 'Copiar ruta', 'Copy path'),
                    onPressed: () => Clipboard.setData(ClipboardData(text: folder)),
                  ),
                ],
              ),
            ],
            Tooltip(
              message: manager.canChangeFolder || !manager.ready
                  ? ''
                  : downloadsText(
                      context,
                      'Vacía la biblioteca para mover la carpeta.',
                      'Empty the library to change its folder.',
                    ),
              child: TextButton.icon(
                onPressed: manager.canChangeFolder ? _chooseFolder : null,
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text(
                  downloadsText(context, 'Cambiar carpeta', 'Change folder'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _series(BuildContext context, List<DownloadEntry> entries) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final count = entries.length;
    final title = entries.first.title;
    return _DownloadPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Color.alphaBlend(
                    colors.primary.withValues(alpha: .11),
                    colors.surfaceContainerHigh,
                  ),
                  colors.surfaceContainerHigh,
                ],
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  _DownloadIcon(
                    icon: Icons.video_library_rounded,
                    color: colors.primary,
                    size: 48,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          count == 1
                              ? downloadsText(
                                  context,
                                  '1 episodio',
                                  '1 episode',
                                )
                              : downloadsText(
                                  context,
                                  '$count episodios',
                                  '$count episodes',
                                ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final entry in entries) ...[
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: .65),
            ),
            _entry(context, entry),
          ],
        ],
      ),
    );
  }

  Widget _entry(BuildContext context, DownloadEntry entry) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final typography = theme.textTheme;
    final playing = manager.isPlaying(entry.id);
    final completed = entry.state == DownloadState.completed;
    final retry = !entry.running && !completed && manager.canRetry(entry.id);
    final (statusIcon, statusColor) = switch (entry.state) {
      DownloadState.completed => (
        Icons.check_circle_outline_rounded,
        theme.brightness == Brightness.dark
            ? const Color(0xff9bdfbc)
            : const Color(0xff176944),
      ),
      DownloadState.failed ||
      DownloadState.unavailable => (Icons.error_outline_rounded, colors.error),
      DownloadState.cancelled => (
        Icons.cancel_outlined,
        colors.onSurfaceVariant,
      ),
      DownloadState.paused => (
        Icons.pause_circle_outline_rounded,
        colors.tertiary,
      ),
      _ => (Icons.downloading_rounded, colors.primary),
    };
    final episode = entry.episode.trim();
    final title = RegExp(r'^\d+(?:[.,]\d+)?$').hasMatch(episode)
        ? downloadsText(context, 'Episodio $episode', 'Episode $episode')
        : episode;
    final edition = entry.group
        .split(' · ')
        .map((part) => part.trim())
        .where(
          (part) =>
              part.isNotEmpty &&
              part != entry.title.trim() &&
              part.toLowerCase() != 'unknown',
        )
        .join(' · ');
    final needsSource = !retry && !entry.running && !completed;
    final error = needsSource &&
            const {null, 'transferError', 'incomplete'}.contains(entry.error)
        ? 'reopenEpisode'
        : entry.error;
    final fraction = entry.fraction;
    final playLabel = downloadsText(context, 'Reproducir', 'Play');
    final VoidCallback? play = playing
        ? null
        : () => openDownloadedEpisode(context, entry);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _DownloadIcon(icon: statusIcon, color: statusColor, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: typography.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (edition.isNotEmpty)
                        Text(
                          edition,
                          style: typography.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 10,
                        runSpacing: 2,
                        children: [
                          Text(
                            downloadStateLabel(context, entry.state),
                            style: typography.labelMedium?.copyWith(
                              color: statusColor,
                            ),
                          ),
                          if (entry.received > 0)
                            Text(
                              downloadSize(entry.received),
                              style: typography.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (entry.canOpen)
                  if (constraints.maxWidth >= 510 &&
                      MediaQuery.textScalerOf(context).scale(14) <= 20)
                    FilledButton.tonalIcon(
                      onPressed: play,
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: Text(playLabel),
                    )
                  else
                    IconButton.filledTonal(
                      icon: const Icon(Icons.play_arrow_rounded),
                      tooltip: playLabel,
                      onPressed: play,
                    ),
                if (entry.canOpen && !isStoreEdition && (Platform.isLinux || Platform.isWindows))
                  IconButton(
                    key: ValueKey('remaster-${entry.id}'),
                    icon: const Icon(Icons.auto_fix_high_rounded),
                    tooltip: downloadsText(context, 'Remasterizar episodio', 'Remaster episode'),
                    onPressed: playing ? null : () => showDialog<void>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => RemasterDialog(
                        entry: entry,
                        manager: manager,
                        spanish: downloadsText(context, 'es', 'en') == 'es',
                      ),
                    ),
                  ),
                if (entry.running) ...[
                  IconButton(
                    icon: const Icon(Icons.pause_rounded),
                    tooltip: downloadsText(context, 'Pausar', 'Pause'),
                    onPressed: () => manager.stop(entry.id, pause: true),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    tooltip: downloadsText(context, 'Cancelar', 'Cancel'),
                    onPressed: () => manager.stop(entry.id, pause: false),
                  ),
                ],
                if (retry)
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded),
                    tooltip: downloadsText(
                      context,
                      'Reanudar / reintentar',
                      'Resume / retry',
                    ),
                    onPressed: () => manager.retry(entry.id),
                  ),
                if (!entry.running)
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded),
                    tooltip: downloadsText(context, 'Eliminar', 'Delete'),
                    onPressed: playing ? null : () => _delete(entry),
                  ),
              ],
            ),
            if (entry.running && entry.state != DownloadState.queued) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: fraction,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  if (fraction != null) ...[
                    const SizedBox(width: 10),
                    Text(
                      '${(fraction * 100).floor()}%',
                      style: typography.labelSmall,
                    ),
                  ],
                ],
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(
                downloadErrorLabel(context, error),
                style: typography.bodySmall?.copyWith(color: colors.error),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context, bool hasDownloads) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final error = manager.storageError;
    return _DownloadPanel(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 38),
        child: Column(
          children: [
            if (!manager.ready && error == null)
              const CircularProgressIndicator()
            else ...[
              _DownloadIcon(
                icon: error == null
                    ? Icons.download_for_offline_outlined
                    : Icons.error_outline_rounded,
                color: error == null ? colors.primary : colors.error,
                size: 52,
              ),
              const SizedBox(height: 12),
              Text(
                error != null
                    ? downloadErrorLabel(context, error)
                    : hasDownloads
                    ? downloadsText(
                        context,
                        'No hay descargas con este estado',
                        'No downloads with this status',
                      )
                    : downloadsText(
                        context,
                        'Todavía no hay descargas',
                        'No downloads yet',
                      ),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: manager.initialize,
                  child: Text(downloadsText(context, 'Reintentar', 'Retry')),
                ),
              ],
              if (error == null && !hasDownloads) ...[
                const SizedBox(height: 4),
                Text(
                  downloadsText(
                    context,
                    'Descarga un episodio desde la ficha de una serie.',
                    'Download an episode from a series page.',
                  ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 6, children: [
                  FilledButton.icon(
                    onPressed: () => openEriPage(context, '/search'),
                    icon: const Icon(Icons.search_rounded, size: 19),
                    label: Text(downloadsText(context, 'Buscar una serie', 'Find a series')),
                  ),
                  TextButton(
                    onPressed: () => showEriGuide(context, topic: GuideTopic.downloads),
                    child: Text(downloadsText(context, 'Cómo descargar', 'How to download')),
                  ),
                ]),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 900;
              final inset = wide ? 36.0 : 16.0;
              return AnimatedBuilder(
                animation: manager,
                builder: (context, _) {
                  final items = manager.entries;
                  final counts = <_DownloadFilter, int>{};
                  final groups = <String, List<DownloadEntry>>{};
                  for (final entry in items) {
                    final category = _DownloadFilter.forEntry(entry);
                    counts.update(
                      category,
                      (count) => count + 1,
                      ifAbsent: () => 1,
                    );
                    if (_filter == _DownloadFilter.all || category == _filter) {
                      groups.putIfAbsent(entry.seriesKey, () => []).add(entry);
                    }
                  }
                  final series = groups.values.toList(growable: false);
                  final filters = SliverPadding(
                    padding: const EdgeInsets.only(bottom: 16),
                    sliver: SliverToBoxAdapter(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final filter in _DownloadFilter.values)
                            ChoiceChip(
                              label: Text(
                                '${filter.label(context)}  ${filter == _DownloadFilter.all ? items.length : counts[filter] ?? 0}',
                              ),
                              selected: filter == _filter,
                              showCheckmark: false,
                              onSelected: (_) =>
                                  setState(() => _filter = filter),
                            ),
                        ],
                      ),
                    ),
                  );
                  final library = !manager.ready || series.isEmpty
                      ? SliverToBoxAdapter(
                          child: _placeholder(context, items.isNotEmpty),
                        )
                      : SliverList.builder(
                          itemCount: series.length,
                          itemBuilder: (context, index) => Padding(
                            key: ValueKey(series[index].first.seriesKey),
                            padding: EdgeInsets.only(
                              bottom: index + 1 == series.length ? 0 : 16,
                            ),
                            child: _series(context, series[index]),
                          ),
                        );
                  final storage = SliverToBoxAdapter(child: _storage(context));
                  return CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          inset,
                          20,
                          inset,
                          22,
                        ),
                        sliver: SliverToBoxAdapter(child: _header(context)),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
                        sliver: wide
                            ? SliverCrossAxisGroup(
                                slivers: [
                                  SliverMainAxisGroup(
                                    slivers: [filters, library],
                                  ),
                                  SliverConstrainedCrossAxis(
                                    maxExtent: 310,
                                    sliver: SliverPadding(
                                      padding: const EdgeInsets.only(left: 24),
                                      sliver: storage,
                                    ),
                                  ),
                                ],
                              )
                            : SliverMainAxisGroup(
                                slivers: [
                                  filters,
                                  library,
                                  SliverPadding(
                                    padding: const EdgeInsets.only(top: 20),
                                    sliver: storage,
                                  ),
                                ],
                              ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _DownloadPanel extends StatelessWidget {
  const _DownloadPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: child,
    );
  }
}

class _DownloadIcon extends StatelessWidget {
  const _DownloadIcon({
    required this.icon,
    required this.color,
    required this.size,
  });

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color.withValues(alpha: .13),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(icon, color: color, size: size * .55),
  );
}

/// FluentApp has no root Material messenger. Keep notices on this route only,
/// even if a late video event arrives during navigation.
class OfflineEpisodeNotices {
  final _key = GlobalKey<ScaffoldMessengerState>();

  Widget wrap(Scaffold player) => ScaffoldMessenger(key: _key, child: player);

  void show(String message) {
    final messenger = _key.currentState;
    if (messenger == null || !messenger.mounted) return;
    messenger
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
      ));
  }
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
  PlaybackShutdownRegistration? _shutdownRegistration;
  Player? player;
  VideoController? video;
  StreamSubscription<String>? errors;
  final _medals = MedalPlayback(MedalBook.shared);
  StreamSubscription<Duration>? _medalPositions;
  StreamSubscription<bool>? _playingChanges;
  Timer? saveTimer;
  final _activity = EpisodeActivity();
  final _viewport = EpisodeViewport();
  final _notices = OfflineEpisodeNotices();
  final _anime4K = Platform.isWindows || Platform.isLinux
      ? Anime4KControl(
          blocked: () => VanguardGuard.shared.blockNow,
          blockChanges: VanguardGuard.shared,
        )
      : null;
  bool loading = true, failed = false, closing = false, opened = false;

  @override
  void initState() {
    super.initState();
    if (PlaybackIsolation.shared.shutdown.isShuttingDown) {
      closing = true;
      failed = true;
      loading = false;
      return;
    }
    lease = PlaybackIsolation.shared.reserveEpisode();
    _shutdownRegistration = lease.shutdown.register(
      name: 'Local episode',
      close: _release,
    );
    startup = _start();
  }

  Future<void> _start() async {
    try {
      // Closing a route that is still waiting for a preview must not depend
      // on that preview successfully releasing its lease.
      await Future.any<void>([
        lease.ready.timeout(const Duration(seconds: 12)),
        _shutdownRegistration!.whenClosing,
      ]);
      if (closing || lease.shutdown.isShuttingDown) return;
      final p = player = Player(configuration:const PlayerConfiguration(
        protocolWhitelist:['file']));
      video = createEpisodeVideoController(p, viewport: _viewport, anime4K: _anime4K, onAnime4KNotice: (notice) {
        if (!mounted || closing || !(ModalRoute.isCurrentOf(context) ?? true)) return;
        _notices.show(downloadsText(context, notice.es, notice.en));
      });
      errors = p.stream.error.listen((_) {
        unawaited(_activity.close());
        if (mounted && !closing) setState(() => failed = true);
      });
      await p.open(Media(widget.local.file.uri.toString()), play: false);
      if (closing) return;
      if (widget.local.audio != null) {
        await p.setAudioTrack(AudioTrack.uri(widget.local.audio!.uri.toString()));
      }
      if (closing || failed) return;
      final medalId = widget.entry.medalId ?? widget.entry.id;
      _medalPositions = p.stream.position.listen((position) {
        if (closing || failed || !lease.isActive || !p.state.playing || p.state.buffering) {
          _medals.reset();
          return;
        }
        _medals.sample(medalId, position.inSeconds, p.state.duration.inSeconds,
          series: widget.entry.seriesKey == widget.entry.id ? null : widget.entry.seriesKey,
          release: widget.entry.finishedRelease,
          offline:true);
      });
      final resume = await offlineResumePosition(
        widget.entry.position, p.state.duration, p.stream.duration,
        closing: _shutdownRegistration!.whenClosing);
      if (closing || failed) return;
      if (resume > Duration.zero) await p.seek(resume);
      if (closing || failed) return;
      _playingChanges = p.stream.playing.listen((playing) {
        if (playing || closing || failed || !opened) return;
        _medals.reset();
        unawaited(_savePosition(p));
      });
      await p.play();
      if (closing) return;
      opened = true;
      if (!failed && lease.isActive && widget.entry.allowPresence) {
        final entry = widget.entry;
        _activity.attach(p, () => DiscordEpisode.download(
          entry.title, entry.episode, entry.group,
        ), download: true);
      }
      saveTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!closing && !failed && opened && p.state.playing) {
          unawaited(_savePosition(p));
        }
      });
      if (mounted) setState(() => loading = false);
    } catch (_) {
      if (mounted && !closing) setState(() { failed = true; loading = false; });
    }
  }

  Future<void> _savePosition(Player p) => episodeDownloads.savePosition(
    widget.entry.id, p.state.completed ? Duration.zero : p.state.position);

  Future<void> _release() async {
    closing = true;
    saveTimer?.cancel();
    _medals.reset();
    final stopActivity = _activity.close();
    await startup;
    final p = player;
    try {
      await stopActivity;
      await errors?.cancel();
      await _medalPositions?.cancel();
      await _playingChanges?.cancel();
      if (p != null) {
        if (opened && !failed) await _savePosition(p);
      }
    } finally {
      // Persistence or subscription failures must not skip native cleanup.
      // Keep the lease if disposal fails instead of permitting a replacement.
      if (p != null) await p.dispose();
      lease.release();
      episodeDownloads.close(widget.entry.id);
      logger.info('Playback cleanup completed: local episode');
    }
  }

  @override
  void dispose() {
    _anime4K?.dispose();
    final registration = _shutdownRegistration;
    if (registration != null) {
      unawaited(registration.close().catchError((Object error, StackTrace stack) {
        logger.severe('Local episode cleanup failed', error, stack);
      }));
    } else {
      episodeDownloads.close(widget.entry.id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = player;
    return _notices.wrap(Scaffold(backgroundColor: Colors.black, appBar: AppBar(
      title: Text(widget.entry.title + ' · ' + widget.entry.episode),
      actions: [
        if (!loading && !failed && _anime4K != null && MediaQuery.sizeOf(context).width >= 900)
          Center(child: Anime4KOutput(_anime4K)),
        if (!loading && !failed) RestorationComparison(viewport: _viewport),
        if (!loading && !failed && _anime4K != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Anime4KButton(control: _anime4K, compact: true),
          ),
      ]),
      body: failed ? Center(child: Text(downloadsText(context, 'No se pudo reproducir el archivo local.', 'Could not play the local file.'),
        style: const TextStyle(color: Colors.white)))
      : loading || p == null || video == null ? const Center(child: CircularProgressIndicator())
      : Column(children: [
        Expanded(child: EpisodeVideoSurface(
          viewport: _viewport,
          child: Video(controller: video!, controls: (_) => const SizedBox.shrink()),
        )),
        StreamBuilder<Duration>(stream: p.stream.position, initialData: p.state.position,
          builder: (context, snapshot) {
            final duration = p.state.duration.inMilliseconds;
            final position = snapshot.data?.inMilliseconds ?? 0;
            return Slider(value: duration <= 0 ? 0 : position.clamp(0,duration).toDouble(),
              max: duration <= 0 ? 1 : duration.toDouble(),
              onChanged: duration <= 0 ? null : (value) {
                if (!closing) p.seek(Duration(milliseconds: value.round()));
              });
          }),
        SafeArea(top: false, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(icon: const Icon(Icons.replay_10, color: Colors.white),
            onPressed: () { if (!closing) p.seek(Duration(seconds: (p.state.position.inSeconds - 10).clamp(0,1<<31).toInt())); }),
          StreamBuilder<bool>(stream: p.stream.playing, initialData: p.state.playing,
            builder: (_, snap) => IconButton(icon: Icon(snap.data == true ? Icons.pause : Icons.play_arrow, color: Colors.white),
              onPressed: () { if (!closing) p.playOrPause(); })),
          IconButton(icon: const Icon(Icons.forward_10, color: Colors.white),
            onPressed: () { if (!closing) p.seek(Duration(seconds: (p.state.position.inSeconds + 10).clamp(0,p.state.duration.inSeconds).toInt())); }),
          if (widget.local.subtitles.isNotEmpty) PopupMenuButton<String>(
            icon: const Icon(Icons.subtitles_outlined, color: Colors.white),
            tooltip: downloadsText(context, 'Subtítulos', 'Subtitles'),
            itemBuilder: (_) => [
              PopupMenuItem<String>(value: '', child: Text(downloadsText(context, 'Sin subtítulos', 'No subtitles'))),
              for (final sub in widget.local.subtitles.entries)
                PopupMenuItem<String>(value: sub.key.path, child: Text(sub.value)),
            ],
            onSelected: (path) async {
              if (closing) return;
              if (path.isNotEmpty) {
                final file = widget.local.subtitles.keys.firstWhere((f) => f.path == path);
                await p.setSubtitleTrack(SubtitleTrack.uri(file.uri.toString(), title: widget.local.subtitles[file]));
              } else { await p.setSubtitleTrack(SubtitleTrack.no()); }
            }),
        ])),
      ])));
  }
}
