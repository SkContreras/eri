import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/views/pages/downloads_page.dart';

/// Only idle desktop actions fade. Existing downloads, keyboard focus and
/// touch controls remain visible even when the pointer leaves the episode.
class EpisodeDownloadVisibility extends InheritedWidget {
  const EpisodeDownloadVisibility({
    super.key,
    required this.visible,
    required super.child,
  });
  final bool visible;
  @override
  bool updateShouldNotify(EpisodeDownloadVisibility oldWidget) =>
      visible != oldWidget.visible;
}

class EpisodeDownloadButton extends StatefulWidget {
  const EpisodeDownloadButton({super.key, required this.request});
  final EpisodeDownloadRequest? request;
  @override
  State<EpisodeDownloadButton> createState() => _EpisodeDownloadButtonState();
}

class _EpisodeDownloadButtonState extends State<EpisodeDownloadButton> {
  final manager = episodeDownloads;
  Object? _last;
  bool _focused = false;

  Object? _snapshot() {
    final request = widget.request;
    if (request == null) return null;
    final entry = manager.lookupRequest(request);
    // All visible buttons receive a cheap notification, but only the button
    // whose state actually changes rebuilds.
    return (
      entry?.id,
      entry?.state,
      entry?.fraction,
      entry?.error,
      manager.ready,
      manager.storageError,
      entry != null && manager.isPlaying(entry.id),
    );
  }

  void _changed() {
    if (!mounted) return;
    final next = _snapshot();
    if (next == _last) return;
    _last = next;
    setState(() {});
  }

  void _listen() {
    manager.addListener(_changed);
    if (!manager.ready) unawaited(manager.initialize());
  }

  @override
  void initState() {
    super.initState();
    _last = _snapshot();
    if (widget.request != null) _listen();
  }

  @override
  void didUpdateWidget(covariant EpisodeDownloadButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _last = _snapshot();
    if (widget.request == null && oldWidget.request != null) {
      manager.removeListener(_changed);
      _focused = false;
    } else if (widget.request != null && oldWidget.request == null) {
      _listen();
    }
  }

  @override
  void dispose() {
    if (widget.request != null) manager.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    if (request == null) return const SizedBox.shrink();
    final entry = manager.lookupRequest(request);
    final completed = entry?.state == DownloadState.completed;
    final running = entry?.running == true;
    final label = !manager.ready && manager.storageError != null
        ? downloadErrorLabel(context, manager.storageError)
        : entry == null
        ? downloadsText(context, 'Descargar episodio', 'Download episode')
        : downloadStateLabel(context, entry.state);
    final visible =
        context
            .dependOnInheritedWidgetOfExactType<EpisodeDownloadVisibility>()
            ?.visible ??
        true;
    final show =
        visible ||
        _focused ||
        entry != null ||
        MediaQuery.accessibleNavigationOf(context);
    final button = IconButton(
      key: ValueKey('episode-download-' + request.id),
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      padding: EdgeInsets.zero,
      iconSize: 20,
      tooltip: label,
      icon: running
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: entry?.fraction,
              ),
            )
          : Icon(completed ? Icons.download_done : Icons.download_outlined),
      onPressed:
          running ||
              !manager.ready ||
              (entry != null && manager.isPlaying(entry.id))
          ? null
          : () async {
              if (entry != null && entry.canOpen) {
                manager.reconcile(request);
                await openDownloadedEpisode(
                  context,
                  entry,
                  repairRequest: request,
                );
              } else {
                try {
                  await manager.enqueue(request);
                } catch (_) {
                  if (context.mounted) await showDownloadStorageError(context);
                }
              }
            },
    );
    return Focus(
      canRequestFocus: false,
      onFocusChange: (value) {
        if (mounted && value != _focused) setState(() => _focused = value);
      },
      child: AnimatedOpacity(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 130),
        opacity: show ? 1 : 0,
        alwaysIncludeSemantics: true,
        child: IgnorePointer(
          ignoring: !show,
          child: Material(
            color: const Color(0xCC19212D),
            shape: const CircleBorder(),
            child: button,
          ),
        ),
      ),
    );
  }
}
