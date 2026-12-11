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
  Object? _last;

  Object? _snapshot() {
    final request = widget.request;
    if (request == null) return null;
    final entry = manager.lookupRequest(request);
    // All visible buttons receive a cheap notification, but only the button
    // whose state actually changes rebuilds.
    return (entry?.id,entry?.state,entry?.fraction,entry?.error,
      manager.ready,manager.storageError,
      entry!=null && manager.isPlaying(entry.id));
  }

  void _changed() {
    if (!mounted) return;
    final next = _snapshot();
    if (next == _last) return;
    _last = next;
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _last = _snapshot();
    manager.addListener(_changed);
    unawaited(manager.initialize());
  }

  @override
  void didUpdateWidget(covariant EpisodeDownloadButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _last = _snapshot();
  }

  @override
  void dispose() {
    manager.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    if (request == null) return const SizedBox.shrink();
    final entry = manager.lookupRequest(request);
    final completed = entry?.state == DownloadState.completed;
    final running = entry?.running == true;
    final label = !manager.ready && manager.storageError!=null
      ? downloadErrorLabel(context,manager.storageError)
      : entry == null
        ? downloadsText(context, 'Descargar episodio', 'Download episode')
        : downloadStateLabel(context, entry.state);
    return IconButton(
      key: ValueKey('episode-download-' + request.id),
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      padding: EdgeInsets.zero,
      iconSize: 20,
      tooltip: label,
      icon: running ? SizedBox(width:18,height:18,
        child:CircularProgressIndicator(strokeWidth:2,value:entry?.fraction))
        : Icon(completed ? Icons.download_done : Icons.download_outlined),
      onPressed: running || !manager.ready || (entry!=null && manager.isPlaying(entry.id))
        ? null : () async {
          if (entry != null && entry.canOpen) {
            manager.reconcile(request);
            await openDownloadedEpisode(context, entry, repairRequest: request);
          } else {
            try { await manager.enqueue(request); }
            catch (_) {
              if (context.mounted) {
                await showDialog<void>(context:context,builder:(c)=>AlertDialog(
                  title:Text(downloadErrorLabel(c,'storageError')),
                  actions:[TextButton(onPressed:()=>Navigator.of(c).pop(),
                    child:Text(downloadsText(c,'Cerrar','Close')))]));
              }
            }
          }
        },
    );
  }
}
