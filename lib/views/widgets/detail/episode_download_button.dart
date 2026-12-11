import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/views/pages/downloads_page.dart';

class EpisodeDownloadButton extends StatefulWidget {
  const EpisodeDownloadButton({super.key, required this.request});
  final EpisodeDownloadRequest? request;
  @override
  State<EpisodeDownloadButton> createState() => _EpisodeDownloadButtonState();
}

class _EpisodeDownloadButtonState extends State<EpisodeDownloadButton> {
  final manager = episodeDownloads;
  @override
  void initState() {
    super.initState();
    unawaited(manager.initialize());
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    if (request == null) return const SizedBox.shrink();
    return AnimatedBuilder(animation: manager, builder: (context, _) {
      final entry = manager.entryFor(request.id);
      final completed = entry?.state == DownloadState.completed;
      final running = entry?.running == true;
      final label = entry == null
        ? downloadsText(context, 'Descargar episodio', 'Download episode')
        : downloadStateLabel(context, entry.state);
      return IconButton(
        key: ValueKey('episode-download-' + request.id),
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        padding: EdgeInsets.zero,
        iconSize: 20,
        tooltip: label,
        icon: running ? SizedBox(width: 18, height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, value: entry?.fraction))
          : Icon(completed ? Icons.download_done : Icons.download_outlined),
        onPressed: running || !manager.ready || manager.isPlaying(request.id) ? null : () async {
          if (completed && entry != null) {
            await openDownloadedEpisode(context, entry);
          } else {
            try { await manager.enqueue(request); }
            catch (_) {
              if (context.mounted) {
                await showDialog<void>(context: context, builder: (c) => AlertDialog(
                  title: Text(downloadErrorLabel(c, 'storageError')),
                  actions: [TextButton(onPressed: () => Navigator.of(c).pop(),
                    child: Text(downloadsText(c, 'Cerrar', 'Close')))]));
              }
            }
          }
        },
      );
    });
  }
}
