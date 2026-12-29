import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/views/widgets/music/music_share.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/music_anime_navigation.dart';
import 'package:jiruhub/models/extension.dart' show ExtensionType;
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/views/widgets/music/music_workspace.dart';
import 'package:jiruhub/views/widgets/music/music_position_builder.dart';
import 'package:jiruhub/views/widgets/music/music_glass.dart';
import 'package:jiruhub/controllers/music_discovery.dart';
import 'package:jiruhub/data/providers/music_catalog.dart';
import 'package:jiruhub/data/services/music_playlists.dart';
import 'package:jiruhub/views/widgets/music/music_theme_info.dart';
import 'package:jiruhub/views/widgets/music/music_navigation.dart';
import 'package:jiruhub/views/widgets/music/music_track_card.dart';
import 'package:jiruhub/views/widgets/media_surface_theme.dart';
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
  const MusicLibraryPage({
    super.key,
    this.catalog,
    this.player,
    this.sharedTrack,
    this.sharedRequest,
  });
  final String? sharedTrack;
  final int? sharedRequest;
  final MusicCatalog? catalog;
  final MusicController? player;

  @override
  State<MusicLibraryPage> createState() => _MusicLibraryPageState();
}

class _MusicLibraryPageState extends State<MusicLibraryPage>
    with
        WidgetsBindingObserver,
        WindowListener,
        ArtworkPalette<MusicLibraryPage> {
  Color get _accent => colors.accent;
  Duration get _colorDuration =>
      _profile == HomePerformanceProfile.economy ||
          MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 420);
  AnimeTheme? _selection;
  DiscoverCancellation? _animeRequest;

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
    final native =
        _player.source == MusicSource.video &&
        _player.state != MusicPlaybackState.idle;
    final changed =
        _selection?.key != track?.key ||
        _selection?.videoUrl != track?.videoUrl;
    if (!identical(_selection, track) ||
        (!native && _video != null) ||
        (_player.loading && _video != null)) {
      setState(() {
        _selection = track;
        if (changed || !native || _player.loading) {
          _video = null;
          _nextSample = Duration.zero;
        }
      });
    }
    if (changed) {
      _seeking.value = null;
      _animeRequest?.cancel('Track changed');
      _requestRelated();
    }
    _sampleIfDue();
  }

  // Keep the live palette driven by playback, without rebuilding the queue.
  void _sampleIfDue() {
    if (!mounted ||
        _player.source != MusicSource.video ||
        !_visible ||
        !_foreground ||
        !_player.playing ||
        _sampling ||
        _profile == HomePerformanceProfile.economy ||
        _player.position < const Duration(milliseconds: 250) ||
        _sampleClock.elapsed < _nextSample) {
      return;
    }
    _nextSample =
        _sampleClock.elapsed +
        (_profile == HomePerformanceProfile.cinematic
            ? const Duration(milliseconds: 1400)
            : const Duration(milliseconds: 2600));
    unawaited(_sampleVideo(_video ??= VideoPalette()));
  }

  Future<void> _sampleVideo(VideoPalette video) async {
    _sampling = true;
    try {
      final bytes = await _player.sampleFrame();
      if (!mounted ||
          !_visible ||
          !_foreground ||
          !identical(video, _video) ||
          bytes == null ||
          _profile == HomePerformanceProfile.economy) {
        return;
      }
      if (video.accept(bytes)) setState(() {});
    } finally {
      _sampling = false;
    }
  }

  static const _maxLibraryWidth = 1920.0;
  final _library = MusicLibrary.shared;
  final _lists = MusicPlaylists(JiruHubStorage.settings);
  late final MusicController _player;
  late final bool _shared;
  late final _discovery = MusicDiscovery(widget.catalog ?? MusicCatalog());
  final _search = TextEditingController();
  final _queueSearch = TextEditingController();
  final _scroll = ScrollController();
  final _gallery = GlobalKey();
  final _history = <(MusicTab, MusicQuery, String?)>[];
  int _panel = 0;
  int _permission = -1;
  bool _scrolled = false, _customQueue = false, _pendingFocus = false;
  bool _youtubeFits = false, _sizeWarning = false;
  bool _routeCurrent = true;
  bool get _nsfw => JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;
  bool get _es =>
      JiruHubStorage.getSetting(SettingKey.language) == 'es' ||
      Localizations.localeOf(context).languageCode == 'es';
  String _t(String es, String en) => _es ? es : en;
  MusicTab _section = MusicTab.explore;
  String? _local;
  List<AnimeTheme> _favorites = const [];
  Map<String, List<AnimeTheme>> _playlists = const {};
  List<AnimeTheme> get _shown => _section == MusicTab.favorites
      ? _favorites
      : _local != null
      ? _playlists[_local] ?? const []
      : _discovery.result.tracks;
  bool get _public => _local == null && _section != MusicTab.favorites;
  final _seeking = ValueNotifier<double?>(null);
  final _sync = AnimeThemesSync.shared;
  late final _refreshTimer = VisibleRefresh(() {
    if (!_sync.busy) unawaited(_sync.sync());
  });
  bool _foreground = appVisible(WidgetsBinding.instance.lifecycleState);
  void _updateTimer() => _refreshTimer.show(
    _foreground && _visible && AnimeThemesProvider.enabled,
  );
  late final Listenable _settings;
  late final Listenable _performance;
  void _updatePerformance() {
    // A visual preference must not replace a playing queue with the gallery.
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    final active = widget.player == null
        ? MusicWorkspace.playerOf(context)
        : null;
    _shared = active != null;
    _player = widget.player ?? active ?? MusicController(preferVideo: true);
    if (_shared) {
      _permission = AnimeThemesProvider.permissionEpoch;
      _customQueue = _player.queue.isNotEmpty;
    }
    WidgetsBinding.instance.addObserver(this);
    windowManager.addListener(this);
    _settings = Listenable.merge([
      _library.changes,
      AnimeThemesProvider.permissionChanges,
      JiruHubStorage.settings.listenable(
        keys: [SettingKey.enableNSFW, SettingKey.musicPlaylists],
      ),
    ]);
    _settings.addListener(_refresh);
    _performance = JiruHubStorage.settings.listenable(
      keys: [SettingKey.homePerformanceProfile],
    )..addListener(_updatePerformance);
    _scroll.addListener(_didScroll);
    _updateQueue();
    _selection = _activeTrack;
    _player.setAutoAdvance(
      JiruHubStorage.getSetting(SettingKey.musicAutoplay) == true,
    );
    final volume = JiruHubStorage.getSetting(SettingKey.musicVolume);
    if (volume is num) unawaited(_player.setVolume(volume.toDouble()));
    _player.relatedAtEnd = (track) =>
        _selection?.key == track.key &&
            (_visible || _shared && _discovery.details?.key == track.key) &&
            _foreground &&
            AnimeThemesProvider.enabled
        ? _discovery.related
        : const [];
    _player.addListener(_trackChanged);
    _player.positionChanges.addListener(_sampleIfDue);
    _discovery.addListener(_received);
    unawaited(_sync.sync());
  }

  void _didScroll() {
    final scrolled = _scroll.hasClients && _scroll.offset > 220;
    if (mounted && _scrolled != scrolled) setState(() => _scrolled = scrolled);
  }

  void _top() {
    if (_scroll.hasClients) {
      unawaited(
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 270),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  void _toGallery() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _gallery.currentContext;
      if (!mounted ||
          target == null ||
          !target.mounted ||
          !_scroll.hasClients) {
        return;
      }
      unawaited(
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  void _updateQueue() {
    _sizeWarning = false;
    final permission = AnimeThemesProvider.permissionEpoch;
    final enabled = AnimeThemesProvider.enabled;
    if (permission != _permission || !enabled) {
      _discovery.clear();
      _permission = permission;
      _customQueue = false;
      _history.clear();
      _section = MusicTab.explore;
      _local = null;
      _search.clear();
      _queueSearch.clear();
      _player.setEnabled(false);
    }
    _player.setEnabled(enabled);
    _favorites = _library.themes(allowNsfw: _nsfw);
    _playlists = _lists.read(allowNsfw: _nsfw);
    if (!_customQueue) {
      _player.setQueue(
        _favorites.isNotEmpty ? _favorites : _discovery.result.tracks,
      );
    } else if (!_nsfw && _player.queue.any((e) => e.nsfw)) {
      _player.setQueue(_player.queue.where((e) => !e.nsfw).toList());
    }
  }

  void _refresh() {
    if (!mounted) return;
    _updateTimer();
    setState(_updateQueue);
    _resumeDiscovery();
  }

  late String? _pendingTrack = widget.sharedTrack;

  @override
  void didUpdateWidget(MusicLibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sharedTrack != oldWidget.sharedTrack ||
        widget.sharedRequest != oldWidget.sharedRequest) {
      _pendingTrack = widget.sharedTrack;
      scheduleMicrotask(() {
        if (mounted) _resumeDiscovery();
      });
    }
  }

  void _resumeDiscovery() {
    if (!_visible || !_foreground || !_player.enabled) return;
    final id = _pendingTrack;
    _pendingTrack = null;
    if (EriLink.parseMusicId(id) != null) {
      _search.clear();
      _browse(MusicTab.galleries, MusicQuery(MusicView.track, value: id));
      return;
    }
    if (_public &&
        !_discovery.loaded &&
        !_discovery.loading &&
        !_discovery.failed) {
      unawaited(_discovery.open(_discovery.query));
    }
    _requestRelated();
  }

  void _received() {
    if (!mounted) return;
    if (_player.enabled &&
        _player.queue.isEmpty &&
        !_customQueue &&
        _discovery.result.tracks.isNotEmpty) {
      _player.setQueue(_discovery.result.tracks);
    }
    setState(() {});
  }

  void _requestRelated({bool refresh = false}) {
    if (_pendingFocus || !_player.enabled) return;
    _pendingFocus = true;
    scheduleMicrotask(() {
      _pendingFocus = false;
      if (!mounted || !_visible || !_foreground || !_player.enabled) return;
      final selected = _activeTrack;
      if (selected == null || selected.key != _selection?.key) return;
      if (_player.currentIndex == null &&
          _player.sourcesFor(selected).isEmpty &&
          _panel != 1) {
        return;
      }
      unawaited(
        _discovery.focus(selected, [
          ..._player.queue,
          ..._discovery.result.tracks,
          ..._favorites,
        ], refresh: refresh),
      );
    });
  }

  void _browse(
    MusicTab section,
    MusicQuery query, {
    String? local,
    bool remember = true,
    bool reveal = true,
  }) {
    if (remember) {
      _history.add((_section, _discovery.query, _local));
      if (_history.length > 16) _history.removeAt(0);
    }
    setState(() {
      _section = section;
      _local = local;
    });
    if (_public && _player.enabled) unawaited(_discovery.open(query));
    if (reveal) {
      _toGallery();
    } else {
      _top();
    }
  }

  void _tab(MusicTab tab) {
    _history.clear();
    _search.clear();
    final query = switch (tab) {
      MusicTab.explore || MusicTab.season => MusicQuery(
        MusicView.season,
        season: musicSeason(DateTime.now()),
      ),
      MusicTab.galleries => const MusicQuery(MusicView.latest),
      MusicTab.artists => const MusicQuery(MusicView.artists),
      MusicTab.studios => const MusicQuery(MusicView.studios),
      MusicTab.series => const MusicQuery(MusicView.franchises),
      MusicTab.playlists => const MusicQuery(MusicView.playlists),
      MusicTab.favorites => _discovery.query,
    };
    _browse(tab, query, remember: false, reveal: tab != MusicTab.explore);
  }

  void _back() {
    if (_history.isEmpty) return;
    final (tab, q, local) = _history.removeLast();
    _search.text = q.view == MusicView.search ? q.value ?? '' : '';
    _browse(tab, q, local: local, remember: false);
  }

  void _submit(String input) {
    final term = input.trim();
    if (term.isEmpty) return;
    if (!_player.enabled) {
      _top();
      return;
    }
    _search.text = term;
    _browse(
      MusicTab.galleries,
      MusicQuery(MusicView.search, value: term, title: term),
    );
  }

  void _entity(MusicEntity item) {
    if (!_player.enabled) return;
    _browse(switch (item.type) {
      MusicEntityType.artist => MusicTab.artists,
      MusicEntityType.studio => MusicTab.studios,
      MusicEntityType.series => MusicTab.series,
      MusicEntityType.playlist => MusicTab.playlists,
      MusicEntityType.anime => MusicTab.galleries,
    }, MusicQuery.entity(item));
  }

  void _season(MusicSeason season) {
    _browse(MusicTab.season, MusicQuery(MusicView.season, season: season));
  }

  Future<void> _favorite(AnimeTheme track) async {
    try {
      final add = !_library.contains(track);
      if (_player.current != null) _customQueue = true;
      await _library.setSaved(track, add);
      if (AnimeThemesProvider.enabled) unawaited(_sync.sync());
    } catch (_) {
      if (mounted) _notice('settings.save-failed'.i18n);
    }
  }

  void _queueTrack(AnimeTheme track) {
    if (!_player.enabled) {
      _top();
      return;
    }
    _customQueue = true;
    if (_player.queue.any((item) => item.key == track.key)) {
      setState(() => _panel = 0);
      _notice('${_t('Ya está en la cola', 'Already queued')} · ${track.title}');
      return;
    }
    _player.setQueue([..._player.queue, track]);
    setState(() => _panel = 0);
    _notice('${_t('En cola', 'In queue')} · ${track.title}');
  }

  void _startList(List<AnimeTheme> list, [AnimeTheme? track]) {
    if (!_player.enabled) {
      _top();
      return;
    }
    final i = track == null
        ? list.indexWhere((item) => _player.sourcesFor(item).isNotEmpty)
        : list.indexWhere((item) => item.key == track.key);
    if (i < 0 || _player.sourcesFor(list[i]).isEmpty) {
      _notice('music.no-source'.i18n);
      return;
    }
    _customQueue = true;
    _player.setQueue(list);
    final target = _player.queue.indexWhere((t) => t.key == list[i].key);
    _play(target);
    _top();
  }

  Future<void> _autoplay(bool value) async {
    _player.setAutoAdvance(value);
    try {
      await JiruHubStorage.setSetting(SettingKey.musicAutoplay, value);
    } catch (_) {
      if (mounted) {
        _player.setAutoAdvance(!value);
        _notice('settings.save-failed'.i18n);
      }
    }
  }

  Future<void> _saveList(Future<void> Function() operation) async {
    try {
      await operation();
    } catch (_) {
      if (mounted) _notice('settings.save-failed'.i18n);
    }
  }

  Future<void> _nameList({
    String? previous,
    List<AnimeTheme> tracks = const [],
  }) async {
    var draft = previous ?? '';
    String? error;
    final label = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, change) {
          void accept() {
            final value = MusicPlaylists.name(draft);
            if (value == null ||
                value != previous && _playlists.containsKey(value)) {
              change(
                () => error = _t(
                  'Usa un nombre distinto de 1 a 60 caracteres.',
                  'Choose a unique name of 1 to 60 characters.',
                ),
              );
              return;
            }
            Navigator.of(dialog).pop(value);
          }

          return AlertDialog(
            title: Text(
              previous == null
                  ? _t('Crear playlist', 'New playlist')
                  : _t('Renombrar playlist', 'Rename playlist'),
            ),
            content: TextFormField(
              key: const ValueKey('music-list-name'),
              autofocus: true,
              initialValue: draft,
              maxLength: 60,
              onChanged: (value) => draft = value,
              onFieldSubmitted: (_) => accept(),
              decoration: InputDecoration(
                hintText: _t('Nombre de la lista', 'Playlist name'),
                errorText: error,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(_t('Cancelar', 'Cancel')),
              ),
              FilledButton(
                onPressed: accept,
                child: Text(_t('Guardar', 'Save')),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || label == null) return;
    await _saveList(() async {
      if (previous == null) {
        await _lists.create(label, tracks: tracks);
      } else {
        await _lists.rename(previous, label);
      }
      if (!mounted) return;
      if (previous != null || tracks.isEmpty) {
        _browse(
          MusicTab.playlists,
          const MusicQuery(MusicView.playlists),
          local: label,
          remember: previous == null,
        );
      } else {
        _notice(_t('Guardado en ', 'Saved to ') + label);
      }
    });
  }

  Future<void> _addToPlaylist(AnimeTheme track) async {
    if (_playlists.isEmpty) {
      await _nameList(tracks: [track]);
      return;
    }
    final title = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(_t('Añadir a una playlist', 'Add to a playlist')),
        children: [
          for (final list in _playlists.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, list.key),
              child: Row(
                children: [
                  Icon(
                    list.value.any((e) => e.key == track.key)
                        ? Icons.check_circle_outline
                        : Icons.queue_music_rounded,
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(list.key)),
                ],
              ),
            ),
          const Divider(),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, ''),
            child: Text(_t('Crear playlist', 'New playlist')),
          ),
        ],
      ),
    );
    if (!mounted || title == null) return;
    if (title.isEmpty) {
      await _nameList(tracks: [track]);
      return;
    }
    await _saveList(() async {
      await _lists.add(title, track);
      if (mounted) _notice(_t('Guardado en ', 'Saved to ') + title);
    });
  }

  Future<void> _deleteList(String title) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(_t('Eliminar esta playlist', 'Delete this playlist')),
        content: Text(
          _t(
            'Se eliminará «$title» de este dispositivo. Tus favoritos se conservarán.',
            'This will remove “$title” from this device. Your favorites will be kept.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(_t('Cancelar', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(_t('Eliminar', 'Delete')),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    await _saveList(() async {
      await _lists.delete(title);
      if (mounted) _tab(MusicTab.playlists);
    });
  }

  Widget _localLists() => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      FilledButton.tonalIcon(
        key: const ValueKey('music-list-create'),
        onPressed: () => _nameList(),
        label: Text(_t('Crear playlist', 'New playlist')),
        icon: const Icon(Icons.add),
      ),
      if (_player.queue.isNotEmpty)
        OutlinedButton.icon(
          onPressed: () => _nameList(tracks: _player.queue),
          label: Text(_t('Guardar cola', 'Save queue')),
          icon: const Icon(Icons.playlist_add_rounded),
        ),
      for (final item in _playlists.entries)
        ActionChip(
          avatar: const Icon(Icons.library_music_outlined, size: 18),
          label: Text(
            '${item.key} · ${item.value.length}',
            overflow: TextOverflow.ellipsis,
          ),
          onPressed: () => _browse(
            MusicTab.playlists,
            const MusicQuery(MusicView.playlists),
            local: item.key,
          ),
        ),
    ],
  );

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
    final current =
        TickerMode.valuesOf(context).enabled &&
        MusicWorkspace.visibleOf(context);
    if (!_shared && !current && _routeCurrent) {
      scheduleMicrotask(() {
        if (mounted && !_routeCurrent) unawaited(_player.stop());
      });
    }
    _routeCurrent = current;
    _visible = current && (ModalRoute.isCurrentOf(context) ?? true);
    _updateTimer();
    if (!current) {
      hideArtwork();
      _animeRequest?.cancel('Library hidden');
      _discovery.cancel();
    }
    if (_visible) {
      scheduleMicrotask(() {
        if (mounted) _resumeDiscovery();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = appVisible(state);
    _updateTimer();
    if (_foreground) {
      _resumeDiscovery();
    } else {
      _discovery.cancel();
    }
    if (state == AppLifecycleState.detached ||
        !_shared &&
            (state == AppLifecycleState.hidden ||
                state == AppLifecycleState.paused)) {
      unawaited(_player.stop());
    }
  }

  @override
  void onWindowMinimize() {
    if (!_shared) unawaited(_player.stop());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    _animeRequest?.cancel('Library closed');
    _refreshTimer.dispose();
    _settings.removeListener(_refresh);
    _performance.removeListener(_updatePerformance);
    _search.dispose();
    _queueSearch.dispose();
    _scroll.dispose();
    _discovery.removeListener(_received);
    _discovery.dispose();
    _player.relatedAtEnd = null;
    _player.removeListener(_trackChanged);
    _player.positionChanges.removeListener(_sampleIfDue);
    _seeking.dispose();
    if (!_shared) _player.dispose();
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
      return MusicGlass(
        accent: _accent,
        radius: 10,
        duration: _colorDuration,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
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
                          builder: (_) => AnimeThemesLoginDialog(
                            sync: _sync,
                            artwork: colors,
                          ),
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
    padding: const EdgeInsets.fromLTRB(1, 12, 1, 9),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 8,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeading('music.library'.i18n, compact: true),
            const SizedBox(height: 3),
            Text(
              _t(
                'Escucha tus temas, openings y endings favoritos.',
                'Listen to your favorite songs, openings and endings.',
              ),
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
        _accountControls(),
      ],
    ),
  );

  Widget _caption(AnimeTheme theme, double width) {
    final state = _player.loading
        ? _t('Cargando', 'Loading')
        : _player.playing
        ? _t('En reproducción', 'Now playing')
        : _player.state == MusicPlaybackState.paused
        ? _t('En pausa', 'Paused')
        : null;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xe0000000), Color(0x88000000), Colors.transparent],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 36),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        theme.title,
                        if (theme.artists.isNotEmpty) _artists(theme),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      [
                        if (theme.displayAnimeTitle != null)
                          theme.displayAnimeTitle!,
                        theme.slug,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              if (state != null &&
                  width > 560 &&
                  MediaQuery.textScalerOf(context).scale(12) < 17) ...[
                const SizedBox(width: 14),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x800D0B12),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.music_note_rounded,
                          color: _accent,
                          size: 16,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          state,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _stage(AnimeTheme? theme) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final height = constraints.maxHeight;
      final videoWidth = math.min(width, height * 16 / 9);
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
        clipBehavior: youtube ? Clip.none : Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color.lerp(colors.surface, _accent, .10)!,
              colors.background,
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: Colors.white12),
        ),
        child: Center(
          child: theme == null || !_player.enabled
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: SingleChildScrollView(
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
                        if (!_player.enabled) ...[
                          Text(
                            _t(
                              'Explora openings, endings y canciones de tus series favoritas.',
                              'Explore openings, endings and songs from your favorite shows.',
                            ),
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _t(
                              'AnimeThemes recibe tus búsquedas y los identificadores del catálogo. Se cargan portadas y fragmentos breves para las miniaturas.',
                              'AnimeThemes receives your searches and catalog IDs. Covers and short clips are loaded for thumbnails.',
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.white70,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: _enable,
                            child: Text(
                              '${'detail.music-enable'.i18n} AnimeThemes',
                            ),
                          ),
                        ] else if (_discovery.loading)
                          const LinearProgressIndicator()
                        else if (_discovery.failed)
                          TextButton.icon(
                            onPressed: () => _discovery.open(
                              _discovery.query,
                              refresh: true,
                            ),
                            icon: const Icon(Icons.refresh),
                            label: Text(
                              _t('Volver a cargar la música', 'Reload music'),
                            ),
                          )
                        else
                          Text(
                            _t('Elige una canción', 'Choose a song'),
                            textAlign: TextAlign.center,
                          ),
                      ],
                    ),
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
                              width: videoWidth,
                              child: MusicArtworkThumbnail(
                                key: ValueKey('music-stage-${theme.key}'),
                                theme: theme,
                                preferCover: false,
                                onDecoded: sampleArtwork,
                                paletteRequest: paletteRevision,
                                accent: _accent,
                                allowNetwork: _player.enabled,
                              ),
                            ),
                          ),
                        ),
                      if (!youtube && videoHeight > 160)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: _caption(theme, videoWidth),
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

  Widget _panelTabs(AnimeTheme? selected) => MusicGlass(
    key: const ValueKey('music-queue-glass'),
    accent: _accent,
    duration: _colorDuration,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(7, 6, 7, 5),
          child: Row(
            children: [
              for (final (i, label) in [
                'music.queue'.i18n,
                'music.info'.i18n,
                _t('Relacionadas', 'Related'),
              ].indexed)
                Expanded(
                  flex: i == 2 ? 12 : 10,
                  child: MusicTabEdge(
                    active: _panel == i,
                    accent: _accent,
                    child: TextButton(
                      key: ValueKey('music-panel-$i'),
                      onPressed: () {
                        setState(() => _panel = i);
                        if (i != 0) _requestRelated();
                      },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 11,
                        ),
                        foregroundColor: _panel == i
                            ? Colors.white
                            : Colors.white70,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: Colors.white12),
        if (_panel == 0) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(11, 10, 10, 9),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _queueSearch,
                    key: const ValueKey('music-queue-search'),
                    style: const TextStyle(fontSize: 13, color: Colors.white),
                    decoration: InputDecoration(
                      hintText: _t('Buscar en la cola…', 'Search queue…'),
                      hintStyle: const TextStyle(
                        color: Colors.white60,
                        fontSize: 13,
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: Colors.white70,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 38,
                      ),
                      suffixIconConstraints: const BoxConstraints(
                        maxHeight: 38,
                        maxWidth: 36,
                      ),
                      suffixIcon: ValueListenableBuilder(
                        valueListenable: _queueSearch,
                        builder: (context, value, _) => value.text.isEmpty
                            ? const SizedBox.shrink()
                            : IconButton(
                                tooltip: _t('Limpiar', 'Clear'),
                                icon: const Icon(Icons.close, size: 15),
                                onPressed: _queueSearch.clear,
                              ),
                      ),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: .055),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 10,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderSide: const BorderSide(color: Colors.white12),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderSide: BorderSide(color: _accent),
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'music.autoplay'.i18n,
                  child: Switch.adaptive(
                    key: const ValueKey('music-autoplay'),
                    value: _player.autoAdvance,
                    activeThumbColor: _accent,
                    onChanged: _player.enabled ? _autoplay : null,
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _queueList()),
        ] else if (_panel == 1)
          Expanded(child: _info(selected))
        else
          Expanded(
            child: _discovery.related.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: _discovery.finding
                          ? const CircularProgressIndicator()
                          : _discovery.relatedFailed
                          ? TextButton(
                              onPressed: () => _requestRelated(refresh: true),
                              child: Text(_t('Reintentar', 'Retry')),
                            )
                          : Text(
                              _t(
                                'No hay temas relacionados por ahora.',
                                'No related tracks yet.',
                              ),
                              textAlign: TextAlign.center,
                            ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(6),
                    itemCount: _discovery.related.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, i) => SizedBox(
                      height: 98,
                      child: _card(_discovery.related, i, compact: true),
                    ),
                  ),
          ),
      ],
    ),
  );

  Widget _queueList() => ValueListenableBuilder(
    valueListenable: _queueSearch,
    builder: (context, value, _) {
      final queue = _player.queue;
      final query = value.text.trim().toLowerCase();
      // Preserve original indices for selection, playback and the actions menu.
      final matches = query.isEmpty
          ? null
          : [
              for (final (index, track) in queue.indexed)
                if ([
                  track.title,
                  ...track.artists,
                  track.displayAnimeTitle ?? '',
                  track.slug,
                ].any((s) => s.toLowerCase().contains(query)))
                  index,
            ];
      if (queue.isEmpty || matches?.isEmpty == true) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              !_player.enabled
                  ? 'music.empty'.i18n
                  : queue.isEmpty
                  ? _t(
                      'Elige un tema de la galería para empezar.',
                      'Choose a song from the gallery to start.',
                    )
                  : _t(
                      'No hay coincidencias en la cola.',
                      'No matches in this queue.',
                    ),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        );
      }
      return ListView.builder(
        key: const PageStorageKey('music-queue-list'),
        itemCount: matches?.length ?? queue.length,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        itemBuilder: (_, i) => _queueRow(matches?[i] ?? i),
      );
    },
  );

  Widget _queueRow(int index) {
    final theme = _player.queue[index];
    final active = index == _player.currentIndex;
    final sources = _player.sourcesFor(theme);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: active ? _accent.withValues(alpha: .13) : Colors.transparent,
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
                  width: 62,
                  height: 50,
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
                        _artists(theme),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        [
                          if (theme.displayAnimeTitle != null)
                            theme.displayAnimeTitle!,
                          theme.slug,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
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
                SizedBox.square(
                  dimension: 33,
                  child: MusicHeart(
                    key: ValueKey('music-heart-${theme.key}'),
                    es: _es,
                    saved: _library.contains(theme),
                    toggle: () => _favorite(theme),
                    size: 18,
                  ),
                ),
                MusicTrackMenu(
                  key: ValueKey('music-actions-${theme.key}'),
                  track: theme,
                  es: _es,
                  tooltip: 'music.track-actions'.i18n,
                  actions: [
                    if (_player.enabled && sources.contains(MusicSource.video))
                      MenuItemButton(
                        onPressed: () => _play(index, via: MusicSource.video),
                        child: Text('music.animethemes-video'.i18n),
                      ),
                    if (_player.enabled && sources.contains(MusicSource.audio))
                      MenuItemButton(
                        onPressed: () => _play(index, via: MusicSource.audio),
                        child: Text('music.audio-only'.i18n),
                      ),
                    if (theme.youtubeId != null)
                      MenuItemButton(
                        onPressed: () {
                          if (_player.enabled &&
                              _youtubeFits &&
                              sources.contains(MusicSource.youtube)) {
                            _play(index, via: MusicSource.youtube);
                          } else {
                            unawaited(_open(theme.youtubeUrl));
                          }
                        },
                        child: Text('music.youtube-watch'.i18n),
                      ),
                    MenuItemButton(
                      onPressed: () => _open(theme.youtubeSearchUrl),
                      leadingIcon: const Icon(
                        Icons.smart_display_outlined,
                        size: 18,
                      ),
                      child: Text('music.youtube-search'.i18n),
                    ),
                    const Divider(),
                    MenuItemButton(
                      onPressed: () => _inspect(theme),
                      child: Text(
                        _t('Información del tema', 'Track information'),
                      ),
                    ),
                    MenuItemButton(
                      onPressed: () => _addToPlaylist(theme),
                      child: Text(
                        _t('Añadir a una playlist', 'Add to playlist'),
                      ),
                    ),
                    MenuItemButton(
                      onPressed: () {
                        _customQueue = true;
                        _player.setQueue(
                          _player.queue
                              .where((e) => e.key != theme.key)
                              .toList(),
                        );
                      },
                      child: Text(_t('Quitar de la cola', 'Remove from queue')),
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

  Future<void> _visitAnime(AnimeTheme track, int? episode) async {
    final title = track.displayAnimeTitle;
    if (title == null || !_player.enabled || _animeRequest != null) return;
    final token = DiscoverCancellation();
    setState(() => _animeRequest = token);
    bool current() =>
        mounted &&
        !token.cancelled &&
        _foreground &&
        _player.enabled &&
        identical(token, _animeRequest) &&
        ModalRoute.of(context)?.isCurrent == true;
    try {
      final target = await resolveMusicAnime(
        track,
        episode,
        token,
        current: current,
      );
      if (!current()) return;
      if (target == null) {
        _notice(
          _t(
            'No se encontró una ficha exacta. Busca el anime en tus extensiones.',
            'No exact match found. Search your extensions for this title.',
          ),
        );
        if (!_shared) await _player.stop();
        if (mounted && current()) {
          await SearchPage.openWork(
            title,
            type: ExtensionType.bangumi,
            mediaId: track.aniListId,
          );
        }
        return;
      }
      final direct =
          episode != null &&
          target.canAutoPlay &&
          target.intent.episode == episode.toString();
      if (episode != null && !direct) {
        _notice(
          _t(
            'Ese episodio no está disponible. Se abrirá la ficha del anime.',
            'This episode is unavailable. Opening anime details.',
          ),
        );
      }
      if (!_shared || direct) await _player.stop();
      if (!mounted || !current()) return;
      await DetailPage.open(
        context,
        package: target.package,
        url: target.url,
        hint: direct ? null : target.hint,
        scene: direct ? target.intent : null,
      );
    } catch (_) {
      if (current()) {
        _notice(
          _t(
            'No se pudo abrir el anime. Vuelve a intentarlo.',
            'Could not open this anime. Please try again.',
          ),
        );
      }
    } finally {
      token.cancel();
      if (mounted && identical(token, _animeRequest)) {
        setState(() => _animeRequest = null);
      }
    }
  }

  Widget _info(AnimeTheme? original) {
    if (original == null) return Center(child: Text('music.empty'.i18n));
    final selected = _discovery.details;
    final track = original.key == _selection?.key && selected?.id == original.id
        ? selected!
        : original;
    final current = _player.current?.key == original.key;
    final source = current && _player.state != MusicPlaybackState.idle
        ? _player.source
        : null;
    return MusicThemeInfo(
      theme: track,
      es: _es,
      accent: _accent,
      enabled: _player.enabled,
      busy: _animeRequest != null,
      openAnime: (episode) => _visitAnime(track, episode),
      duration: current && _player.duration > Duration.zero
          ? _clock(_player.duration)
          : null,
      source: switch (source) {
        MusicSource.video => 'music.animethemes-video'.i18n,
        MusicSource.audio => 'music.animethemes-audio'.i18n,
        MusicSource.youtube => 'YouTube',
        null => null,
      },
      open: _open,
      browse: _entity,
      search: _submit,
      season: _season,
    );
  }

  Future<void> _inspect(AnimeTheme track) async {
    final next = await showDialog<Object>(
      context: context,
      builder: (dialog) => Dialog(
        child: SizedBox(
          width: 460,
          height: 610,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _t('Información del tema', 'Track information'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    CloseButton(onPressed: () => Navigator.pop(dialog)),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: MusicThemeInfo(
                  theme: track,
                  es: _es,
                  accent: _accent,
                  enabled: _player.enabled,
                  open: _open,
                  browse: (value) => Navigator.pop(dialog, value),
                  openAnime: (episode) =>
                      Navigator.pop(dialog, (episode: episode)),
                  search: (value) => Navigator.pop(dialog, value),
                  season: (value) => Navigator.pop(dialog, value),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || next == null) return;
    if (next is ({int? episode})) await _visitAnime(track, next.episode);
    if (next is MusicEntity) _entity(next);
    if (next is String) _submit(next);
    if (next is MusicSeason) _season(next);
  }

  Widget _card(List<AnimeTheme> items, int i, {bool compact = false}) {
    final item = items[i], local = compact ? null : _local;
    void move(int other) => unawaited(
      _saveList(() => _lists.move(local!, item.key, items[other].key)),
    );
    return MusicTrackCard(
      key: ValueKey('${compact ? "rail" : "gallery"}-${item.key}'),
      track: item,
      accent: _accent,
      enabled: _player.enabled,
      es: _es,
      compact: compact,
      saved: _library.contains(item),
      active: _player.current?.key == item.key,
      play: () => _startList(items, item),
      favorite: () => _favorite(item),
      queue: () => _queueTrack(item),
      addToList: () => _addToPlaylist(item),
      showDetails: () => _inspect(item),
      remove: local == null
          ? null
          : () => _saveList(() => _lists.remove(local, item.key)),
      up: local != null && i > 0 ? () => move(i - 1) : null,
      down: local != null && i + 1 < items.length ? () => move(i + 1) : null,
    );
  }

  Widget _title(IconData icon, String title, {Widget? trailing}) => Row(
    children: [
      Icon(icon, color: _accent, size: 21),
      const SizedBox(width: 9),
      Expanded(
        child: Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: Colors.white,
          ),
        ),
      ),
      if (trailing != null) trailing,
    ],
  );

  Widget _relatedRow() {
    final tracks = _discovery.related;
    if (tracks.isEmpty || _section != MusicTab.explore || !_player.enabled) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _title(
            Icons.link_rounded,
            _t('Canciones relacionadas', 'Related songs'),
            trailing: TextButton(
              onPressed: () {
                setState(() => _panel = 2);
                _top();
              },
              child: Text(_t('Ver todas', 'See all')),
            ),
          ),
          const SizedBox(height: 7),
          SizedBox(
            height: 104,
            child: ListView.separated(
              key: ValueKey('music-suggestions-${_selection?.key}'),
              scrollDirection: Axis.horizontal,
              itemCount: tracks.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) =>
                  SizedBox(width: 310, child: _card(tracks, i, compact: true)),
            ),
          ),
        ],
      ),
    );
  }

  String _galleryTitle() {
    if (_local case final name?) return name;
    if (_section == MusicTab.favorites) return _section.label(_es);
    final q = _discovery.query;
    if (q.view == MusicView.search) {
      return _t('Resultados para «${q.value}»', 'Results for “${q.value}”');
    }
    if (q.season case final season? when q.view == MusicView.season) {
      final current = musicSeason(DateTime.now());
      final label = season == current
          ? _t('Temporada actual', 'Current season')
          : _t('Temporada', 'Season');
      return '$label · ${musicSeasonName(season.season, _es)} ${season.year}';
    }
    return q.title ??
        switch (q.view) {
          MusicView.playlists => _t('Playlists públicas', 'Public playlists'),
          MusicView.shuffle => _t('Selección aleatoria', 'Random selection'),
          MusicView.track => _t('Canción compartida', 'Shared track'),
          MusicView.latest => _t('Galería de canciones', 'Song gallery'),
          _ => _section.label(_es),
        };
  }

  Widget _galleryHeader() {
    final q = _discovery.query;
    final current = q.season;
    final local = _local;
    final options =
        _section == MusicTab.galleries &&
        (q.view == MusicView.latest || q.view == MusicView.shuffle);
    return Column(
      key: _gallery,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 17),
        if (_section == MusicTab.playlists && local == null) ...[
          _title(
            Icons.library_music_outlined,
            _t('Mis playlists', 'My playlists'),
          ),
          const SizedBox(height: 12),
          _localLists(),
          const SizedBox(height: 17),
        ],
        Row(
          children: [
            if (_history.isNotEmpty)
              IconButton(
                onPressed: _back,
                tooltip: _t('Volver', 'Back'),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            Expanded(
              child: _title(
                _section == MusicTab.explore
                    ? Icons.library_music_outlined
                    : _section.icon,
                _galleryTitle(),
              ),
            ),
            if (_player.enabled && _shown.isNotEmpty)
              IconButton.filledTonal(
                tooltip: _t('Reproducir lista', 'Play list'),
                onPressed: () => _startList(_shown),
                icon: const Icon(Icons.play_arrow_rounded),
              ),
            if (local != null) ...[
              IconButton(
                tooltip: _t('Renombrar', 'Rename'),
                onPressed: () => _nameList(previous: local),
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: _t('Eliminar playlist', 'Delete playlist'),
                onPressed: () => _deleteList(local),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ] else if (_section == MusicTab.explore)
              TextButton(
                onPressed: () => _tab(MusicTab.season),
                child: Text(_t('Ver todas', 'See all')),
              )
            else if (_public && _player.enabled)
              IconButton(
                tooltip: _t('Actualizar', 'Refresh'),
                onPressed: _discovery.loading
                    ? null
                    : () => _discovery.open(q, refresh: true),
                icon: const Icon(Icons.refresh_rounded),
              ),
          ],
        ),
        if (_section == MusicTab.season && current != null)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: _t('Temporada anterior', 'Previous season'),
                onPressed: current.year <= 1900
                    ? null
                    : () => _season(shiftSeason(current, -1)),
                icon: const Icon(Icons.chevron_left),
              ),
              for (final part in ['WINTER', 'SPRING', 'SUMMER', 'FALL'])
                ChoiceChip(
                  label: Text(musicSeasonName(part, _es)),
                  selected: current.season == part,
                  onSelected: (_) =>
                      _season((year: current.year, season: part)),
                ),
              DropdownButton<int>(
                value: current.year,
                underline: const SizedBox.shrink(),
                items: [
                  for (
                    var i = math.max(DateTime.now().year + 1, current.year);
                    i >= 1900;
                    i--
                  )
                    DropdownMenuItem(value: i, child: Text('$i')),
                ],
                onChanged: (year) {
                  if (year != null) {
                    _season((year: year, season: current.season));
                  }
                },
              ),
              IconButton(
                tooltip: _t('Temporada siguiente', 'Next season'),
                onPressed: current.year >= 2100
                    ? null
                    : () => _season(shiftSeason(current, 1)),
                icon: const Icon(Icons.chevron_right),
              ),
              if (current != musicSeason(DateTime.now()))
                TextButton(
                  onPressed: () => _tab(MusicTab.season),
                  child: Text(_t('Ir a hoy', 'Today')),
                ),
            ],
          ),
        if (options)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final type in <String?>[null, 'OP', 'ED', 'IN'])
                ChoiceChip(
                  label: Text(switch (type) {
                    'OP' => 'Openings',
                    'ED' => 'Endings',
                    'IN' => _t('Insertadas', 'Insert songs'),
                    _ => _t('Todas', 'All'),
                  }),
                  selected: q.type == type,
                  onSelected: (_) => _browse(
                    _section,
                    MusicQuery(q.view, type: type),
                    remember: false,
                  ),
                ),
              TextButton.icon(
                onPressed: () => _browse(
                  _section,
                  MusicQuery(MusicView.shuffle, type: q.type),
                  remember: false,
                ),
                icon: const Icon(Icons.shuffle_rounded),
                label: Text(_t('Aleatorio', 'Shuffle')),
              ),
              if (q.view == MusicView.shuffle)
                TextButton(
                  onPressed: () => _browse(
                    _section,
                    MusicQuery(MusicView.latest, type: q.type),
                    remember: false,
                  ),
                  child: Text(_t('Recientes', 'Latest')),
                ),
            ],
          ),
        if (_public && _discovery.loading)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: LinearProgressIndicator(color: _accent, minHeight: 2),
          ),
        const SizedBox(height: 12),
      ],
    );
  }

  List<Widget> _gallerySlivers(double width) {
    if (!_player.enabled && _public && _section != MusicTab.playlists) {
      return const [];
    }
    final links = _public ? _discovery.result.links : const <MusicEntity>[];
    final items = _shown;
    final failed = _public && _discovery.failed;
    final canLoad = _public && _player.enabled;
    final loading = canLoad && _discovery.loading;
    final cols = math.max(
      1,
      ((width + 12) / (width < 500 ? 184 : 220)).floor(),
    );
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final itemHeight =
        ((width - 12 * (cols - 1)) / cols) * 9 / 16 +
        24 +
        64 * scale.clamp(1, 3);
    return [
      SliverToBoxAdapter(child: _galleryHeader()),
      if (links.isNotEmpty) ...[
        SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 330,
            mainAxisExtent: 104 * scale.clamp(1, 3),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
          ),
          itemCount: links.length,
          itemBuilder: (context, index) => MusicLinkCard(
            key: ValueKey(links[index].key),
            link: links[index],
            accent: _accent,
            es: _es,
            onTap: () => _entity(links[index]),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 14)),
      ],
      if (items.isNotEmpty)
        SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisExtent: itemHeight,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) => _card(items, i),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            children: [
              if (failed) ...[
                Text(
                  _discovery.limited
                      ? _t(
                          'AnimeThemes pide esperar antes de volver a consultar.',
                          'AnimeThemes asks that you wait before retrying.',
                        )
                      : _t(
                          'No se pudo cargar la galería. Puedes seguir usando tus favoritos.',
                          'Could not load the gallery. Your favorites are still available.',
                        ),
                ),
                TextButton.icon(
                  onPressed: () => _discovery.open(
                    _discovery.query,
                    refresh: true,
                    more: _discovery.result.more,
                  ),
                  icon: const Icon(Icons.refresh),
                  label: Text(_t('Reintentar', 'Retry')),
                ),
              ] else if (!loading) ...[
                if (items.isEmpty && links.isEmpty)
                  Text(
                    !_player.enabled && _public
                        ? _t(
                            'Activa AnimeThemes para explorar playlists públicas.',
                            'Enable AnimeThemes to browse public playlists.',
                          )
                        : _section == MusicTab.favorites
                        ? 'music.empty'.i18n
                        : _local != null
                        ? _t(
                            'Usa el menú de una canción para añadirla a esta playlist.',
                            'Use the menu on a track to add it to this playlist.',
                          )
                        : _t(
                            'No se encontraron temas para esta selección.',
                            'No themes found for this selection.',
                          ),
                    textAlign: TextAlign.center,
                  ),
                if (canLoad && _discovery.result.more)
                  OutlinedButton.icon(
                    onPressed: () =>
                        _discovery.open(_discovery.query, more: true),
                    icon: const Icon(Icons.add),
                    label: Text(_t('Cargar más', 'Load more')),
                  ),
              ],
              if (_section != MusicTab.explore &&
                  links.isEmpty &&
                  items.isEmpty)
                const SizedBox(height: 360),
              const SizedBox(height: 14),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _transport(AnimeTheme? theme) {
    final noSource =
        _player.enabled && theme != null && _player.sourcesFor(theme).isEmpty;
    final duration = _player.duration.inMilliseconds.toDouble();
    final maximum = duration > 0 ? duration : 1.0;
    return MusicGlass(
      key: const ValueKey('music-transport-glass'),
      duration: _colorDuration,
      accent: _accent,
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

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final wide =
                    width >= 680 &&
                    MediaQuery.textScalerOf(context).scale(14) < 21;
                final title = Row(
                  children: [
                    if (theme != null) ...[
                      SizedBox.square(
                        dimension: 49,
                        child: MusicArtworkThumbnail(
                          key: ValueKey('music-dock-artwork-${theme.key}'),
                          theme: theme,
                          accent: _accent,
                          allowNetwork: _player.enabled,
                          cachedFramesOnly: true,
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            theme?.title ?? 'AnimeThemes',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                          if (theme != null)
                            Text(
                              _artists(theme),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.white70,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (theme != null)
                      MusicHeart(
                        key: const ValueKey('music-favorite-current'),
                        es: _es,
                        saved: _library.contains(theme),
                        toggle: () => _favorite(theme),
                        size: 23,
                      ),
                  ],
                );
                final playback = Row(
                  mainAxisSize: MainAxisSize.min,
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
                      style: IconButton.styleFrom(
                        backgroundColor: _accent,
                        foregroundColor: colors.onAccent,
                      ),
                      tooltip:
                          (_player.playing
                                  ? 'detail.music-pause'
                                  : 'detail.music-play')
                              .i18n,
                      onPressed:
                          theme == null ||
                              !_player.enabled ||
                              _player.loading ||
                              noSource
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
                  ],
                );
                final modes = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'music.autoplay'.i18n,
                      isSelected: _player.autoAdvance,
                      selectedIcon: Icon(
                        Icons.playlist_play_rounded,
                        color: _accent,
                      ),
                      onPressed: _player.enabled
                          ? () => _autoplay(!_player.autoAdvance)
                          : null,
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
                  ],
                );
                final audio = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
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
                    if (width >= 410 && _player.source != MusicSource.youtube)
                      SizedBox(
                        width: wide && width < 800 ? 58 : 90,
                        child: Slider(
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          value: _player.muted ? 0 : _player.volume,
                          max: 100,
                          onChanged: theme == null ? null : _player.setVolume,
                          onChangeEnd: (v) => unawaited(
                            JiruHubStorage.setSetting(
                              SettingKey.musicVolume,
                              v,
                            ).catchError((Object _) {
                              if (mounted) _notice('settings.save-failed'.i18n);
                            }),
                          ),
                        ),
                      ),
                    if (theme != null)
                      MusicShareButton(
                        key: const ValueKey('music-share-current'),
                        track: theme,
                        es: _es,
                      ),
                  ],
                );
                const clockStyle = TextStyle(
                  fontSize: 11.5,
                  color: Colors.white70,
                  fontFeatures: [FontFeature.tabularFigures()],
                );
                final timeline = MusicPositionBuilder(
                  player: _player,
                  preview: _seeking,
                  builder: (position) => Row(
                    children: [
                      Text(
                        _clock(Duration(milliseconds: position.round())),
                        style: clockStyle,
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            activeTrackColor: _accent,
                            thumbColor: _accent,
                            trackHeight: 3,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 4,
                            ),
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12,
                            ),
                          ),
                          child: Slider(
                            key: const ValueKey('music-library-progress'),
                            max: maximum,
                            value: position,
                            semanticFormatterCallback: (value) =>
                                _clock(Duration(milliseconds: value.round())),
                            onChanged: !_player.canSeek
                                ? null
                                : (value) => _seeking.value = value,
                            onChangeEnd: !_player.canSeek
                                ? null
                                : (value) {
                                    _seeking.value = null;
                                    unawaited(
                                      _player.seek(
                                        Duration(milliseconds: value.round()),
                                      ),
                                    );
                                  },
                          ),
                        ),
                      ),
                      Text(_clock(_player.duration), style: clockStyle),
                    ],
                  ),
                );
                final waveform = _player.current == null
                    ? const SizedBox.shrink()
                    : SizedBox(
                        width: 56,
                        height: 20,
                        child: MusicWaveform(
                          key: const ValueKey('music-library-waveform'),
                          playing: _player.playing,
                          accent: _accent,
                        ),
                      );
                final controls = wide
                    ? Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: waveform,
                            ),
                          ),
                          playback,
                          modes,
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: audio,
                            ),
                          ),
                        ],
                      )
                    : Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [waveform, playback, modes, audio],
                      );
                final transport = Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [controls, timeline],
                );
                return IconButtonTheme(
                  data: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(38),
                      padding: const EdgeInsets.all(7),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  child: wide
                      ? Row(
                          children: [
                            SizedBox(width: width * .275, child: title),
                            const SizedBox(width: 18),
                            Expanded(child: transport),
                          ],
                        )
                      : Column(children: [title, transport]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _playerArea(double width, double availableHeight) {
    final beside = width >= 870;
    final panelWidth = beside ? (width * .255).clamp(320.0, 456.0) : width;
    final mainWidth = beside ? width - panelWidth - 18 : width;
    final dockHeight =
        mainWidth >= 706 && MediaQuery.textScalerOf(context).scale(14) < 21
        ? 76.0
        : 155.0;
    final stageHeight = math.max(
      170.0,
      math.min(
        mainWidth * 9 / 16,
        beside
            ? math.max(280.0, availableHeight - dockHeight - 16)
            : mainWidth * 9 / 16,
      ),
    );
    final boxHeight = math.max(350.0, stageHeight + dockHeight + 12);
    return AnimatedBuilder(
      animation: _player,
      builder: (context, _) {
        final track = _player.current ?? _player.queue.firstOrNull;
        final area = SizedBox(
          width: mainWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: stageHeight,
                key: const ValueKey('music-library-stage'),
                child: _stage(track),
              ),
              const SizedBox(height: 12),
              _transport(track),
            ],
          ),
        );
        final panel = SizedBox(
          width: panelWidth,
          height: beside ? boxHeight : 320,
          child: _panelTabs(track),
        );
        if (!beside) {
          return Column(children: [area, const SizedBox(height: 12), panel]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [area, const SizedBox(width: 18), panel],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // The offstage library has no video widget, image grid or frame sampler.
    // The desktop mini player owns the only visible surface while away.
    if (!_routeCurrent) return const SizedBox.shrink();
    final track = _selection;
    _profile = HomePerformanceProfile.parse(
      JiruHubStorage.getSetting(SettingKey.homePerformanceProfile),
    );
    final economy = _profile == HomePerformanceProfile.economy;
    useArtwork(
      track == null || economy
          ? null
          : '${track.key}|${track.artworkUrl}|${track.videoUrl}',
      identity: track?.key,
      live: economy ? null : _video?.current,
    );
    return SafeArea(
      child: MediaSurfaceTheme(
        child: AnimatedTheme(
          duration: _colorDuration,
          data: colors.materialTheme(Theme.of(context)),
          child: MusicAtmosphere(
            colors: colors,
            duration: _colorDuration,
            child: Material(
              color: Colors.transparent,
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final margin = bounds.maxWidth < 600 ? 10.0 : 18.0;
                  final width = math.max(
                    0.0,
                    math.min(bounds.maxWidth, _maxLibraryWidth) - margin * 2,
                  );
                  final nav = MusicNavigation(
                    es: _es,
                    enabled: _player.enabled,
                    accent: _accent,
                    selected: _section,
                    onSelect: _tab,
                    search: _search,
                    submit: _submit,
                    scrolled: _scrolled,
                    top: _top,
                  );
                  final fixed = bounds.maxHeight >= 640 && width >= 820;
                  return Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: width,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (fixed) ...[
                            _heading(),
                            nav,
                            const SizedBox(height: 16),
                          ],
                          Expanded(
                            child: CustomScrollView(
                              controller: _scroll,
                              key: const ValueKey('music-library-scroll'),
                              slivers: [
                                if (!fixed)
                                  SliverToBoxAdapter(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _heading(),
                                        nav,
                                        const SizedBox(height: 14),
                                      ],
                                    ),
                                  ),
                                SliverLayoutBuilder(
                                  builder: (context, constraints) =>
                                      SliverToBoxAdapter(
                                        child: _playerArea(
                                          width,
                                          constraints.viewportMainAxisExtent,
                                        ),
                                      ),
                                ),
                                SliverToBoxAdapter(child: _relatedRow()),
                                ..._gallerySlivers(width),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
