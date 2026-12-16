import 'package:jiruhub/services/app_resources.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';
import 'package:jiruhub/data/services/music_library.dart';
import 'package:jiruhub/views/dialogs/anime_themes_login_dialog.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/widgets/artwork_palette.dart';
import 'package:jiruhub/theme/video_palette.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/views/widgets/detail/music_artwork_thumbnail.dart';
import 'package:jiruhub/views/widgets/detail/music_waveform.dart';
import 'package:window_manager/window_manager.dart';

class MusicLibraryPage extends StatefulWidget {
  const MusicLibraryPage({super.key});

  @override
  State<MusicLibraryPage> createState() => _MusicLibraryPageState();
}

class _MusicLibraryPageState extends State<MusicLibraryPage>
    with WidgetsBindingObserver, WindowListener, ArtworkPalette<MusicLibraryPage> {
  Color get _accent => colors.accent;
  Duration get _colorDuration => _profile == HomePerformanceProfile.economy ||
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero : const Duration(milliseconds: 420);
  AnimeTheme? _selection;

  AnimeTheme? get _activeTrack =>
      _player.enabled ? _player.current ?? _player.queue.firstOrNull : null;

  final _sampleClock = Stopwatch()..start();
  Duration _nextSample = Duration.zero;
  bool _sampling = false;
  bool _visible = false;
  VideoPalette? _video;
  HomePerformanceProfile _profile = HomePerformanceProfile.balanced;

  void _trackChanged() {
    if (!mounted) return;
    final track = _activeTrack;
    final native = _player.source == MusicSource.video &&
        _player.state != MusicPlaybackState.idle;
    final changed = _selection?.key != track?.key ||
        _selection?.videoUrl != track?.videoUrl;
    if (!identical(_selection, track) || (!native && _video != null) ||
        (_player.loading && _video != null)) {
      setState(() {
        _selection = track;
        if (changed || !native || _player.loading) {
          _video = null;
          _nextSample = Duration.zero;
        }
      });
    }
    // Drive sampling from playback ticks. No timer or second player.
    if (!native || !_visible || !_foreground || !_player.playing || _sampling ||
        _profile == HomePerformanceProfile.economy ||
        _player.position < const Duration(milliseconds: 250) ||
        _sampleClock.elapsed < _nextSample) return;
    _nextSample = _sampleClock.elapsed + (_profile == HomePerformanceProfile.cinematic
        ? const Duration(milliseconds: 1400)
        : const Duration(milliseconds: 2600));
    unawaited(_sampleVideo(_video ??= VideoPalette()));
  }

  Future<void> _sampleVideo(VideoPalette video) async {
    _sampling = true;
    try {
      final bytes = await _player.sampleFrame();
      if (!mounted || !_visible || !_foreground || !identical(video, _video) ||
          bytes == null || _profile == HomePerformanceProfile.economy) return;
      if (video.accept(bytes)) setState(() {});
    } finally {
      _sampling = false;
    }
  }

  static const _maxPlayerWidth = 808.0;
  static const _maxLibraryWidth = 1140.0;
  final _library = MusicLibrary.shared;
  final _player = MusicController(preferVideo: true);
  bool _info = false, _youtubeFits = false, _sizeWarning = false;
  bool _routeCurrent = true;
  double? _seeking;
  final _sync = AnimeThemesSync.shared;
  late final _refreshTimer = VisibleRefresh(() {
    if (!_sync.busy) unawaited(_sync.sync());
  });
  bool _foreground = appVisible(WidgetsBinding.instance.lifecycleState);
  void _updateTimer() => _refreshTimer.show(
      _foreground && _visible && AnimeThemesProvider.enabled);
  late final Listenable _settings;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
    _settings = Listenable.merge([
      _library.changes,
      AnimeThemesProvider.permissionChanges,
      JiruHubStorage.settings.listenable(keys: [
        SettingKey.enableNSFW,
        SettingKey.homePerformanceProfile,
      ]),
    ]);
    _settings.addListener(_refresh);
    _updateQueue();
    _selection = _activeTrack;
    _player.addListener(_trackChanged);
    unawaited(_sync.sync());
  }

  void _updateQueue() {
    _sizeWarning = false;
    final allowNsfw = JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;
    _player.setEnabled(AnimeThemesProvider.enabled);
    _player.setQueue(_library.themes(allowNsfw: allowNsfw));
  }

  void _refresh() {
    _updateTimer();
    setState(_updateQueue);
  }

  Future<void> _enable() async {
    try {
      await AnimeThemesProvider.setEnabled(true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('settings.save-failed'.i18n)));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = TickerMode.valuesOf(context).enabled;
    if (!current && _routeCurrent) {
      scheduleMicrotask(() {
        if (mounted && !_routeCurrent) unawaited(_player.stop());
      });
    }
    _routeCurrent = current;
    _visible = current && (ModalRoute.isCurrentOf(context) ?? true);
    _updateTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = appVisible(state);
    _updateTimer();
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_player.stop());
    }
  }

  @override
  void onWindowMinimize() => unawaited(_player.stop());

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    _refreshTimer.dispose();
    _settings.removeListener(_refresh);
    _player.removeListener(_trackChanged);
    _player.dispose();
    super.dispose();
  }

  Future<void> _disconnect() async {
    try {
      await _sync.disconnect();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('settings.save-failed'.i18n)));
    }
  }

  Widget _accountControls() => ListenableBuilder(
    listenable: _sync,
    builder: (context, _) {
      final account = _sync.account;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFF222832),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(Icons.sync_rounded, color: _accent, size: 21),
              Text(
                account == null
                    ? 'AnimeThemes'
                    : 'AnimeThemes · ${account.name}',
                style: const TextStyle(color: Colors.white),
              ),
              if (_sync.busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              if (_sync.failed) Text('music.sync-failed'.i18n),
              if (!_sync.busy &&
                  _sync.account != null &&
                  _library.pending.isNotEmpty)
                Text('music.sync-pending'.i18n),
              if (account == null)
                TextButton(
                  onPressed: _sync.busy || !_player.enabled
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          builder: (_) => AnimeThemesLoginDialog(sync: _sync),
                        ),
                  child: Text('music.connect'.i18n),
                )
              else ...[
                TextButton(
                  onPressed: _sync.busy || !_player.enabled ? null : _sync.sync,
                  child: Text('music.sync'.i18n),
                ),
                TextButton(
                  onPressed: _sync.busy ? null : _disconnect,
                  child: Text('music.disconnect'.i18n),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );

  Future<void> _remove(AnimeTheme theme) async {
    try {
      await _library.setSaved(theme, false);
      unawaited(_sync.sync());
    } catch (_) {
      if (mounted) _notice('settings.save-failed'.i18n);
    }
  }

  void _notice(String message) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final opened = await ExternalBrowserService.open(uri);
    if (!opened && mounted) _notice('detail.music-link-failed'.i18n);
  }

  void _play(int index, {MusicSource? via}) {
    if (!_player.enabled || index < 0 || index >= _player.queue.length) return;
    final theme = _player.queue[index];
    final sources = _player.sourcesFor(theme);
    if (sources.isEmpty || via != null && !sources.contains(via)) {
      if (_sizeWarning) setState(() => _sizeWarning = false);
      _notice('music.no-source'.i18n);
      return;
    }
    final source =
        via ??
        sources
            .where((s) => s != MusicSource.youtube || _youtubeFits)
            .firstOrNull;
    if (source == null || source == MusicSource.youtube && !_youtubeFits) {
      setState(() => _sizeWarning = true);
      return;
    }
    if (_sizeWarning) setState(() => _sizeWarning = false);
    unawaited(_player.play(index, via: source));
  }

  void _toggleCurrent() {
    if (_player.current != null && _player.state != MusicPlaybackState.idle) {
      unawaited(_player.toggle());
    } else {
      _play(_player.currentIndex ?? 0);
    }
  }

  String _artists(AnimeTheme theme) => theme.artists.isEmpty
      ? 'detail.music-unknown-artist'.i18n
      : theme.artists.join(', ');

  String _clock(Duration value) {
    final seconds = value.inSeconds;
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Widget _heading() => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.library_music_outlined, color: _accent),
            const SizedBox(width: 10),
            Flexible(child: SectionHeading('music.library'.i18n)),
          ],
        ),
        _accountControls(),
      ],
    ),
  );

  Widget _stage(AnimeTheme? theme) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final height = constraints.maxHeight;
      final videoWidth = math.min(
        _maxPlayerWidth,
        math.min(width, height * 16 / 9),
      );
      final videoHeight = videoWidth * 9 / 16;
      final fits = videoWidth >= 200 && videoHeight >= 200;
      if (_youtubeFits != fits ||
          !fits &&
              _player.surface != null &&
              _player.source == MusicSource.youtube) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final stop =
              !fits &&
              _player.source == MusicSource.youtube &&
              _player.surface != null;
          if (_youtubeFits != fits || stop) {
            _player.setYouTubeSurfaceFits(fits);
            setState(() {
              _youtubeFits = fits;
              if (fits) _sizeWarning = false;
              if (stop) _sizeWarning = true;
            });
          }
          if (stop) unawaited(_player.stop());
        });
      }
      final youtube = _player.source == MusicSource.youtube;
      final surface = youtube && !fits ? null : _player.surface;

      return AnimatedContainer(
        duration: _colorDuration,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Color.lerp(colors.surface, _accent, .10)!, colors.background],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white12),
        ),
        child: Center(
          child: theme == null || !_player.enabled
              ? Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (height > 180) ...[
                        Icon(
                          Icons.ondemand_video_rounded,
                          size: 44,
                          color: _accent,
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (!_player.enabled)
                        FilledButton(
                          onPressed: _enable,
                          child: Text('detail.music-enable'.i18n),
                        )
                      else
                        Text('music.empty'.i18n, textAlign: TextAlign.center),
                    ],
                  ),
                )
              : SizedBox(
                  width: videoWidth,
                  height: videoHeight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (surface != null)
                        KeyedSubtree(
                          key: const ValueKey('music-video-surface'),
                          child: surface,
                        )
                      else
                        Center(
                          child: Opacity(
                            opacity: _player.playing ? 1 : .72,
                            child: SizedBox(
                              width: math.min(340, videoWidth * .81),
                              child: MusicArtworkThumbnail(
                                key: ValueKey('music-stage-${theme.key}'),
                                theme: theme,
                                onDecoded: sampleArtwork,
                                paletteRequest: paletteRevision,
                                accent: _accent,
                                allowNetwork: _player.enabled,
                              ),
                            ),
                          ),
                        ),
                      // Keep the YouTube surface unobstructed when present.
                      if (surface == null &&
                          !_player.playing &&
                          videoHeight >= 90)
                        Center(
                          child: _player.loading
                              ? CircularProgressIndicator(color: _accent)
                              : IconButton.filled(
                                  key: const ValueKey('music-stage-play'),
                                  iconSize: 34,
                                  padding: const EdgeInsets.all(14),
                                  onPressed: _player.sourcesFor(theme).isEmpty
                                      ? null
                                      : _toggleCurrent,
                                  tooltip: 'detail.music-play'.i18n,
                                  icon: const Icon(Icons.play_arrow_rounded),
                                ),
                        ),
                    ],
                  ),
                ),
        ),
      );
    },
  );

  Widget _queue(AnimeTheme? selected) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xFF17232E),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Colors.white12),
    ),
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
          child: Row(
            children: [
              Expanded(child: _tab('music.queue', false)),
              const SizedBox(width: 6),
              Expanded(child: _tab('music.info', true)),
            ],
          ),
        ),
        if (_info)
          Expanded(child: _trackInfo(selected))
        else
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
              itemCount: _player.queue.length,
              itemBuilder: (context, index) => _queueRow(index),
            ),
          ),
      ],
    ),
  );

  Widget _tab(String label, bool info) => TextButton(
    onPressed: () => setState(() => _info = info),
    style: TextButton.styleFrom(
      foregroundColor: _info == info ? _accent : Colors.white70,
      backgroundColor: _info == info ? _accent.withValues(alpha: .12) : null,
    ),
    child: Text(label.i18n),
  );

  Widget _queueRow(int index) {
    final theme = _player.queue[index];
    final active = index == _player.currentIndex;
    final sources = _player.sourcesFor(theme);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: active ? Color.lerp(colors.surface, _accent, .22) : colors.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: ValueKey('music-queue-${theme.key}'),
          onTap: !_player.enabled || sources.isEmpty
              ? null
              : () {
                  if (active && (_player.playing || _player.loading)) {
                    if (_player.playing) unawaited(_player.pause());
                  } else if (active &&
                      _player.state == MusicPlaybackState.paused) {
                    unawaited(_player.toggle());
                  } else {
                    _play(index);
                  }
                },
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Row(
              children: [
                SizedBox(
                  width: 76,
                  child: MusicArtworkThumbnail(
                    key: ValueKey('music-artwork-${theme.key}'),
                    theme: theme,
                    onDecoded: active ? sampleArtwork : null,
                    paletteRequest: paletteRevision,
                    accent: _accent,
                    allowNetwork: _player.enabled,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        theme.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? _accent : Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${theme.slug} · ${_artists(theme)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (active && _player.playing)
                  SizedBox(
                    width: 36,
                    height: 20,
                    child: MusicWaveform(playing: true, accent: _accent),
                  )
                else if (active && _player.loading)
                  SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _accent,
                    ),
                  ),
                PopupMenuButton<String>(
                  key: ValueKey('music-actions-${theme.key}'),
                  tooltip: 'music.track-actions'.i18n,
                  onSelected: (value) {
                    switch (value) {
                      case 'video':
                        _play(index, via: MusicSource.video);
                      case 'audio':
                        _play(index, via: MusicSource.audio);
                      case 'youtube':
                        if (_player.enabled &&
                            _youtubeFits &&
                            sources.contains(MusicSource.youtube)) {
                          _play(index, via: MusicSource.youtube);
                        } else {
                          unawaited(_open(theme.youtubeUrl));
                        }
                      case 'youtube-search':
                        unawaited(_open(theme.youtubeSearchUrl));
                      case 'remove':
                        unawaited(_remove(theme));
                    }
                  },
                  itemBuilder: (context) => [
                    if (_player.enabled && sources.contains(MusicSource.video))
                      PopupMenuItem(
                        value: 'video',
                        child: Text('music.animethemes-video'.i18n),
                      ),
                    if (_player.enabled && sources.contains(MusicSource.audio))
                      PopupMenuItem(
                        value: 'audio',
                        child: Text('music.audio-only'.i18n),
                      ),
                    if (theme.youtubeId != null)
                      PopupMenuItem(
                        value: 'youtube',
                        child: Text('music.youtube-watch'.i18n),
                      ),
                    PopupMenuItem(
                      value: 'youtube-search',
                      child: Row(
                        children: [
                          const Icon(Icons.smart_display_outlined, size: 18),
                          const SizedBox(width: 10),
                          Flexible(child: Text('music.youtube-search'.i18n)),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text('music.remove'.i18n),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _trackInfo(AnimeTheme? theme) {
    const padding = EdgeInsets.fromLTRB(12, 6, 12, 14);
    if (theme == null) {
      return Padding(padding: padding, child: Text('music.empty'.i18n));
    }
    final current = _player.current?.key == theme.key;
    final source = current && _player.state != MusicPlaybackState.idle
        ? _player.source
        : null;
    final kind = [
      if (theme.slug.startsWith('OP'))
        'music.opening'.i18n
      else if (theme.slug.startsWith('ED'))
        'music.ending'.i18n,
      theme.slug,
    ].join(' · ');
    final details = <(IconData, String, String)>[
      if (theme.displayAnimeTitle case final title?)
        (Icons.movie_outlined, 'music.series'.i18n, title),
      if (theme.episodes case final episodes? when episodes.isNotEmpty)
        (Icons.playlist_play_rounded, 'detail.music-episodes'.i18n, episodes),
      if (theme.animeYear case final year?)
        (Icons.calendar_today_outlined, 'music.anime-year'.i18n, '$year'),
      if (current && _player.duration > Duration.zero)
        (Icons.timer_outlined, 'music.duration'.i18n, _clock(_player.duration)),
      if (source != null)
        (
          Icons.speaker_outlined,
          'music.playback-source'.i18n,
          switch (source) {
            MusicSource.audio => 'music.animethemes-audio'.i18n,
            MusicSource.video => 'music.animethemes-video'.i18n,
            MusicSource.youtube => 'YouTube',
          },
        ),
    ];
    return ListView(
      key: const ValueKey('music-track-details'),
      padding: padding,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Color.lerp(colors.surface, _accent, .16)!, colors.background],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _accent.withValues(alpha: .22)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MusicArtworkThumbnail(
                  theme: theme,
                  onDecoded: sampleArtwork,
                  paletteRequest: paletteRevision,
                  accent: _accent,
                  allowNetwork: _player.enabled,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        kind,
                        style: TextStyle(
                          color: _accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        theme.title,
                        style: const TextStyle(
                          fontSize: 22,
                          height: 1.16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _artists(theme),
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const Divider(height: 20, color: Colors.white12),
                  for (final (icon, label, value) in details)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 5,
                        horizontal: 4,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(icon, size: 16, color: _accent),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  label,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                                Text(
                                  value,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        _musicLink(
          Icons.smart_display_outlined,
          'music.youtube-search'.i18n,
          theme.youtubeSearchUrl,
        ),
        _musicLink(
          Icons.graphic_eq,
          AnimeTheme.spotifyUri(theme.spotifyResourceUrl) != null
              ? 'Spotify'
              : 'music.spotify-search'.i18n,
          theme.spotifyUrl,
        ),
        if (AnimeTheme.trustedMediaUri(theme.pageUrl) case final page?)
          _musicLink(Icons.open_in_new, 'AnimeThemes', page.toString()),
      ],
    );
  }

  Widget _musicLink(IconData icon, String title, String url) => TextButton.icon(
    onPressed: () => unawaited(_open(url)),
    style: TextButton.styleFrom(
      alignment: AlignmentDirectional.centerStart,
      foregroundColor: _accent,
    ),
    icon: Icon(icon, size: 18),
    label: Text(title),
  );

  Widget _transport(AnimeTheme? theme) {
    final noSource = _player.enabled &&
        theme != null && _player.sourcesFor(theme).isEmpty;
    final duration = _player.duration.inMilliseconds.toDouble();
    final maximum = duration > 0 ? duration : 1.0;
    final position = (_seeking ?? _player.position.inMilliseconds.toDouble())
        .clamp(0.0, maximum);
    return AnimatedContainer(
      duration: _colorDuration,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Color.lerp(colors.surface, _accent, .12)!, colors.background],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _accent.withValues(alpha: .18)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (noSource || _sizeWarning || _player.issue != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
              child: Text(
                (noSource
                        ? 'music.no-source'
                        : _sizeWarning
                        ? 'music.youtube-size'
                        : _player.issue == MusicPlaybackIssue.busy
                        ? 'detail.music-busy'
                        : 'detail.music-playback-failed')
                    .i18n,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          if (_player.current != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(17, 2, 17, 0),
              child: SizedBox(
                height: 23,
                child: MusicWaveform(
                  key: const ValueKey('music-library-waveform'),
                  playing: _player.playing,
                  accent: _accent,
                ),
              ),
            ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: _accent,
              thumbColor: _accent,
              trackHeight: 3,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              key: const ValueKey('music-library-progress'),
              max: maximum,
              value: position,
              semanticFormatterCallback: (value) =>
                  _clock(Duration(milliseconds: value.round())),
              onChanged: !_player.canSeek
                  ? null
                  : (value) => setState(() => _seeking = value),
              onChangeEnd: !_player.canSeek
                  ? null
                  : (value) {
                      setState(() => _seeking = null);
                      unawaited(
                        _player.seek(Duration(milliseconds: value.round())),
                      );
                    },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 7),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 910;
                final title = Text(
                  theme == null
                      ? 'music.queue'.i18n
                      : '${theme.title} · ${_artists(theme)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                );
                final controls = Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'detail.music-previous'.i18n,
                      onPressed: _player.canPrevious && !_player.loading
                          ? _player.previous
                          : null,
                      icon: const Icon(Icons.skip_previous_rounded),
                    ),
                    IconButton.filled(
                      key: const ValueKey('music-library-toggle'),
                      tooltip:
                          (_player.playing
                                  ? 'detail.music-pause'
                                  : 'detail.music-play')
                              .i18n,
                      onPressed:
                          theme == null || !_player.enabled || _player.loading || noSource
                          ? null
                          : _toggleCurrent,
                      icon: Icon(
                        _player.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                    ),
                    IconButton(
                      tooltip: 'detail.music-next'.i18n,
                      onPressed: _player.canNext && !_player.loading
                          ? _player.next
                          : null,
                      icon: const Icon(Icons.skip_next_rounded),
                    ),
                    IconButton(
                      tooltip:
                          (_player.muted ? 'music.unmute' : 'music.mute').i18n,
                      onPressed: theme == null ? null : _player.toggleMute,
                      icon: Icon(
                        _player.muted
                            ? Icons.volume_off_outlined
                            : Icons.volume_up_outlined,
                      ),
                    ),
                    IconButton(
                      tooltip: 'music.autoplay'.i18n,
                      isSelected: _player.autoAdvance,
                      selectedIcon: Icon(
                        Icons.playlist_play_rounded,
                        color: _accent,
                      ),
                      onPressed: () =>
                          _player.setAutoAdvance(!_player.autoAdvance),
                      icon: const Icon(Icons.playlist_play_rounded),
                    ),
                    IconButton(
                      tooltip: 'music.repeat'.i18n,
                      isSelected: _player.repeat,
                      selectedIcon: Icon(
                        Icons.repeat_one_rounded,
                        color: _accent,
                      ),
                      onPressed: () => _player.setRepeat(!_player.repeat),
                      icon: const Icon(Icons.repeat_outlined),
                    ),
                    if (theme != null)
                      IconButton(
                        tooltip: 'music.remove'.i18n,
                        onPressed: () => unawaited(_remove(theme)),
                        icon: Icon(
                          Icons.favorite_rounded,
                          color: _accent,
                        ),
                      ),
                  ],
                );
                final time = Text(
                  '${_clock(Duration(milliseconds: position.round()))} / ${_clock(_player.duration)}',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                );
                if (wide) {
                  return Row(
                    children: [
                      Expanded(child: title),
                      controls,
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: time,
                        ),
                      ),
                    ],
                  );
                }
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: title),
                        const SizedBox(width: 8),
                        time,
                      ],
                    ),
                    controls,
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final track = _selection;
    _profile = HomePerformanceProfile.parse(
      JiruHubStorage.getSetting(SettingKey.homePerformanceProfile),
    );
    final economy = _profile == HomePerformanceProfile.economy;
    useArtwork(
      track == null || economy ? null : '${track.key}|${track.artworkUrl}|${track.videoUrl}',
      identity: track?.key,
      live: economy ? null : _video?.current,
    );
    return AnimatedTheme(
      duration: _colorDuration,
      data: colors.materialTheme(Theme.of(context)),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) => Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: math.min(viewport.maxWidth, _maxLibraryWidth),
              height: math.min(
                viewport.maxHeight,
                viewport.maxWidth >= 900 ? 690 : 820,
              ),
              child: Material(
                color: Colors.transparent,
                child: AnimatedBuilder(
                  animation: _player,
                  builder: (context, _) {
                    final theme = _player.current ?? _player.queue.firstOrNull;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _heading(),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final stage = KeyedSubtree(
                                  key: const ValueKey('music-library-stage'),
                                  child: _stage(theme),
                                );
                                final queue = _queue(theme);
                                final wide = constraints.maxWidth >= 880;
                                return Flex(
                                  direction: wide
                                      ? Axis.horizontal
                                      : Axis.vertical,
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(flex: wide ? 7 : 5, child: stage),
                                    wide
                                        ? const SizedBox(width: 14)
                                        : const SizedBox(height: 10),
                                    if (wide)
                                      SizedBox(
                                        width: (constraints.maxWidth * .29).clamp(
                                          270.0,
                                          410.0,
                                        ),
                                        child: queue,
                                      )
                                    else
                                      Expanded(flex: 4, child: queue),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: _transport(theme),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
