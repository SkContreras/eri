import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/utils/i18n.dart';

/// Presentation only: the parent detail page owns both the permission and the
/// controller, so changing tabs does not tear down active audio.
class DetailMusicSection extends StatelessWidget {
  const DetailMusicSection({
    super.key,
    required this.controller,
    required this.themes,
    required this.enabled,
    this.loading = false,
    this.error = false,
    this.identityAvailable = true,
    this.onEnable,
    this.onDefer,
    this.onRetry,
    this.onOpenExternal,
    this.accent = const Color(0xFF46E6BC),
  });

  final MusicController controller;
  final List<AnimeTheme> themes;
  final bool enabled;
  final bool loading;
  final bool error;
  final bool identityAvailable;
  final VoidCallback? onEnable;
  final VoidCallback? onDefer;
  final VoidCallback? onRetry;
  final Future<bool> Function(Uri uri)? onOpenExternal;
  final Color accent;

  static const _surface = Color(0xFF222832);
  static const _muted = Color(0xFFBBC6CF);

  Future<void> _open(BuildContext context, String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    var opened = false;
    try {
      opened = await (onOpenExternal ?? ExternalBrowserService.open)(uri);
    } catch (_) {
      // User-facing text is independent of platform errors and raw URLs.
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('detail.music-link-failed'.i18n)));
    }
  }

  Widget _message(String text, {IconData icon = Icons.music_note_outlined}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text, style: const TextStyle(color: _muted)),
            ),
          ],
        ),
      );

  Widget _consent() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'detail.music-consent-title'.i18n,
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 12),
      Text(
        'detail.music-consent'.i18n,
        style: const TextStyle(color: _muted, height: 1.5),
      ),
      const SizedBox(height: 18),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            key: const ValueKey('music-enable'),
            onPressed: onEnable,
            icon: const Icon(Icons.music_note_outlined),
            label: Text('detail.music-enable'.i18n),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: const Color(0xFF10151F),
            ),
          ),
          if (onDefer != null)
            TextButton(
              onPressed: onDefer,
              child: Text('detail.music-later'.i18n),
            ),
        ],
      ),
    ],
  );

  String _issueText(MusicPlaybackIssue issue) => switch (issue) {
    MusicPlaybackIssue.disabled => 'detail.music-disabled'.i18n,
    MusicPlaybackIssue.busy => 'detail.music-busy'.i18n,
    MusicPlaybackIssue.unavailable => 'detail.music-unsafe'.i18n,
    MusicPlaybackIssue.failed => 'detail.music-playback-failed'.i18n,
  };

  Widget _theme(BuildContext context, AnimeTheme theme) {
    final active = controller.current?.key == theme.key;
    final index = controller.queue.indexWhere((item) => item.key == theme.key);
    final busy = active && controller.loading;
    final playing = active && controller.playing;
    final artist = theme.artists.isEmpty
        ? 'detail.music-unknown-artist'.i18n
        : theme.artists.join(', ');
    final video =
        AnimeTheme.trustedMediaUri(theme.pageUrl) ??
        AnimeTheme.trustedMediaUri(theme.videoUrl);
    return Container(
      key: ValueKey('music-theme-${theme.key}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: active ? accent.withValues(alpha: .07) : Colors.black12,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: active ? accent.withValues(alpha: .6) : Colors.white12,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 46),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  theme.slug,
                  style: TextStyle(color: accent, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      theme.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(artist, style: const TextStyle(color: _muted)),
                    if (theme.episodes case final episodes?
                        when episodes.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '${'detail.music-episodes'.i18n}: $episodes',
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              if (theme.playable) ...[
                const SizedBox(width: 6),
                if (busy)
                  const SizedBox(
                    width: 44,
                    height: 44,
                    child: Padding(
                      padding: EdgeInsets.all(10),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  IconButton.filledTonal(
                    key: ValueKey('music-play-${theme.key}'),
                    onPressed: index < 0 || !controller.enabled
                        ? null
                        : () => unawaited(controller.toggle(index)),
                    tooltip: playing
                        ? 'detail.music-pause'.i18n
                        : 'detail.music-play'.i18n,
                    icon: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    ),
                    style: IconButton.styleFrom(
                      foregroundColor: accent,
                      backgroundColor: accent.withValues(alpha: .12),
                    ),
                  ),
              ],
            ],
          ),
          if (!theme.playable)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'detail.music-no-audio'.i18n,
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                key: ValueKey('music-youtube-${theme.key}'),
                onPressed: () => unawaited(_open(context, theme.youtubeUrl)),
                icon: const Icon(Icons.play_circle_outline, size: 18),
                label: const Text('YouTube'),
              ),
              TextButton.icon(
                key: ValueKey('music-spotify-${theme.key}'),
                onPressed: () => unawaited(_open(context, theme.spotifyUrl)),
                icon: const Icon(Icons.graphic_eq_rounded, size: 18),
                label: const Text('Spotify'),
              ),
              if (video != null)
                TextButton.icon(
                  key: ValueKey('music-video-${theme.key}'),
                  onPressed: () => unawaited(_open(context, video.toString())),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text('detail.music-video'.i18n),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final host = Theme.of(context);
    final theme = host.copyWith(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.dark(
        primary: accent,
        onPrimary: const Color(0xFF10151F),
        secondary: accent,
        onSecondary: const Color(0xFF10151F),
        surface: _surface,
        onSurface: Colors.white,
        onSurfaceVariant: _muted,
      ),
      textTheme: host.textTheme.apply(
        bodyColor: Colors.white,
        displayColor: Colors.white,
      ),
      iconTheme: host.iconTheme.copyWith(color: _muted),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: accent),
      ),
    );
    return Theme(
      data: theme,
      child: IconTheme(
        data: theme.iconTheme,
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white),
          child: _content(),
        ),
      ),
    );
  }

  Widget _content() => AnimatedBuilder(
    animation: controller,
    builder: (context, _) => Container(
      key: const ValueKey('detail-music-section'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!identityAvailable)
            _message('detail.music-no-identity'.i18n)
          else if (!enabled)
            _consent()
          else ...[
            if (loading)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text('detail.music-loading'.i18n)),
                  ],
                ),
              ),
            if (error) ...[
              _message(
                'detail.music-unavailable'.i18n,
                icon: Icons.cloud_off_outlined,
              ),
              TextButton.icon(
                onPressed: loading ? null : onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: Text('detail.music-retry'.i18n),
              ),
            ],
            if (controller.issue case final issue?)
              _message(_issueText(issue), icon: Icons.info_outline),
            if (controller.current != null) ...[
              _MusicControls(
                key: ValueKey('music-controls-${controller.current!.key}'),
                controller: controller,
                accent: accent,
              ),
              const SizedBox(height: 16),
            ],
            if (themes.isEmpty && !loading && !error)
              _message('detail.music-empty'.i18n),
            for (final theme in themes) _theme(context, theme),
          ],
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () =>
                unawaited(_open(context, 'https://animethemes.moe/')),
            icon: const Icon(Icons.open_in_new, size: 15),
            label: Text('detail.music-attribution'.i18n),
            style: TextButton.styleFrom(foregroundColor: _muted),
          ),
        ],
      ),
    ),
  );
}

class _MusicControls extends StatefulWidget {
  const _MusicControls({
    super.key,
    required this.controller,
    required this.accent,
  });
  final MusicController controller;
  final Color accent;

  @override
  State<_MusicControls> createState() => _MusicControlsState();
}

class _MusicControlsState extends State<_MusicControls> {
  double? _seeking;

  String _time(Duration value) {
    final seconds = value.inSeconds.clamp(0, 359999);
    final minutes = (seconds ~/ 60).toString();
    return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final duration = controller.duration.inMilliseconds.toDouble();
    final available = duration > 0 && !controller.loading;
    final maximum = available ? duration : 1.0;
    final position = (_seeking ?? controller.position.inMilliseconds.toDouble())
        .clamp(0.0, maximum)
        .toDouble();
    return Container(
      key: const ValueKey('music-controls'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.black12,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            controller.current!.title,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          Slider(
            key: const ValueKey('music-progress'),
            min: 0,
            max: maximum,
            value: position,
            activeColor: widget.accent,
            semanticFormatterCallback: (value) =>
                '${'detail.music-position'.i18n}: ${_time(Duration(milliseconds: value.round()))}',
            onChanged: available
                ? (value) => setState(() => _seeking = value)
                : null,
            onChangeEnd: available
                ? (value) {
                    setState(() => _seeking = null);
                    unawaited(
                      controller.seek(Duration(milliseconds: value.round())),
                    );
                  }
                : null,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_time(Duration(milliseconds: position.round()))),
              Text(_time(controller.duration)),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            children: [
              IconButton(
                key: const ValueKey('music-previous'),
                onPressed: controller.canPrevious && !controller.loading
                    ? () => unawaited(controller.previous())
                    : null,
                tooltip: 'detail.music-previous'.i18n,
                icon: const Icon(Icons.skip_previous_rounded),
              ),
              IconButton.filled(
                key: const ValueKey('music-toggle'),
                onPressed: controller.loading
                    ? null
                    : () => unawaited(controller.toggle()),
                tooltip: controller.playing
                    ? 'detail.music-pause'.i18n
                    : 'detail.music-play'.i18n,
                icon: controller.loading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        controller.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                style: IconButton.styleFrom(
                  backgroundColor: widget.accent,
                  foregroundColor: const Color(0xFF10151F),
                ),
              ),
              IconButton(
                key: const ValueKey('music-next'),
                onPressed: controller.canNext && !controller.loading
                    ? () => unawaited(controller.next())
                    : null,
                tooltip: 'detail.music-next'.i18n,
                icon: const Icon(Icons.skip_next_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
