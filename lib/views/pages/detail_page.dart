import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/services/watch_party/playlist.dart';
import 'package:jiruhub/views/pages/extension/extension_web_page.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/widgets/detail/episode_download_button.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:dio/dio.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/detail_work_navigation.dart';
import 'package:jiruhub/data/services/detail_trailer.dart';
import 'package:jiruhub/views/widgets/detail/detail_trailer_preview.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/music_library.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/views/widgets/detail/detail_music_section.dart';
import 'package:jiruhub/views/widgets/detail/detail_music_tab.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/router/catalog_navigation.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart';
import 'package:jiruhub/views/widgets/detail/episode_timeline_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart' show GoRouter;
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/providers/kitsu_episode_artwork.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/views/pages/detail_person_page.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/views/pages/webview_page.dart';
import 'package:jiruhub/views/widgets/detail/detail_appbar_flexible_space.dart';
import 'package:jiruhub/views/widgets/detail/detail_appbar_title.dart';
import 'package:jiruhub/views/widgets/detail/detail_background_color.dart';
import 'package:jiruhub/views/widgets/detail/detail_episodes.dart';
import 'package:jiruhub/views/widgets/detail/detail_extension_tile.dart';
import 'package:jiruhub/views/widgets/detail/detail_favorite_button.dart';
import 'package:jiruhub/views/widgets/detail/detail_overview.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/layout.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/card_tile.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/detail/detail_tracking_button.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/progress.dart';
import 'package:jiruhub/views/widgets/messenger.dart' show showPlatformSnackbar;
import 'package:jiruhub/services/external_browser_service.dart';

class DetailPage extends StatefulWidget {
  // Each originating route may have one outstanding push. A second
  // detail can still be opened from the first, even on Android.
  static final _opening = Expando<bool>();

  static Future<void> open(
    BuildContext context, {
    required String package,
    required String url,
    SearchCatalogHint? hint,
    ScenePlaybackIntent? scene,
    HistoryPlaybackIntent? history,
  }) async {
    final location = DiscoverNavigation.detailLocation(package, url);
    if (!context.mounted || location == null) return;
    final route = ModalRoute.of(context);
    if (route?.isCurrent == false || !TickerMode.valuesOf(context).enabled) return;
    final origin = route ?? context;
    if (_opening[origin] == true) return;
    _opening[origin] = true;
    try {
      if (Platform.isAndroid) {
        await Get.to<void>(
          () => DetailPage(
            package: package, url: url, tag: location,
            scenePlayback: scene, historyPlayback: history,
            searchCatalogHint: hint,
          ),
          preventDuplicates: false,
        );
      } else {
        await pushCatalogPage(
          GoRouter.of(context),
          location,
          extra: scene ?? history ?? hint,
        );
      }
    } finally {
      _opening[origin] = null;
    }
  }

  const DetailPage({
    super.key,
    required this.url,
    required this.package,
    this.tag,
    this.scenePlayback,
    this.searchCatalogHint,
    this.historyPlayback,
  });
  final String url;
  final String package;
  final String? tag;
  final ScenePlaybackIntent? scenePlayback;
  final SearchCatalogHint? searchCatalogHint;
  final HistoryPlaybackIntent? historyPlayback;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

/// Show the local title immediately, but avoid starting a second image decode
/// when a fast source replaces the temporary header in the first few frames.
class _PendingPoster extends StatefulWidget {
  const _PendingPoster({required this.title, required this.cover, required this.headers});
  final String title;
  final String? cover;
  final Map<String, String>? headers;

  @override
  State<_PendingPoster> createState() => _PendingPosterState();
}

class _PendingPosterState extends State<_PendingPoster> {
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    _delay = Timer(const Duration(milliseconds: 90), () {
      if (mounted) setState(() => _delay = null);
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _delay != null
      ? ColoredBox(color: Theme.of(context).colorScheme.surface)
      : Cover(alt: widget.title, url: widget.cover, headers: widget.headers,
          noText: true, thumbnail: true);
}

class _DetailPageState extends State<DetailPage> {
  static int _nextControllerId = 0;
  late DetailPageController c;
  MainController? _shell;
  bool _active = false;

  // Recover only a listing issued by this exact runtime and destination.
  // Autoplay and explicit catalog choices keep their original validation.
  SearchCatalogHint? _listing() {
    if (widget.searchCatalogHint != null ||
        widget.scenePlayback != null || widget.historyPlayback != null) {
      return widget.searchCatalogHint;
    }
    final runtime = ExtensionUtils.runtimes[widget.package];
    if (runtime == null || runtime.extension.nsfw ||
        runtime.extension.type != ExtensionType.bangumi) return null;
    final row = CatalogPageCache.shared.findByUrl(runtime, widget.url);
    return row == null ? null : SearchCatalogHint.fromSource(
      source: runtime.extension, item: row,
    );
  }
  late final String? _controllerTag;
  CancelToken? _trailer, _seasonRequest, _extraRequest, _companyRequest;
  bool _openingEpisode = false, _savingFavorite = false;
  Worker? _scenePlaybackReady;
  final _historyPlaybackReady = <Worker>[];
  Timer? _historyPlaybackDeadline;
  bool _historyPlaybackExpired = false;
  bool _scenePlaybackQueued = false;
  late final MusicController _music;
  late final Listenable _musicSettings;
  final _mobileMusicIdentityWorkers = <Worker>[];
  CancelToken? _musicRequest;
  List<AnimeTheme> _musicThemes = const [];
  int? _musicRelease;
  int _musicDismissEpoch = 0;
  int _musicPermissionEpoch = 0;
  bool _musicRequested = false, _musicLoading = false, _musicError = false;
  bool _musicAllowed = false, _musicAllowNsfw = false;

  bool get _musicNsfwSetting {
    try {
      return JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;
    } catch (_) {
      return false;
    }
  }

  void _selectMusicRelease(int? id) {
    final next = id != null && id > 0 ? id : null;
    if (next == _musicRelease) return;
    _trailer?.cancel('Selected release changed');
    _musicRequest?.cancel('Selected release changed');
    _musicRequest = null;
    _music.setQueue(const []);
    setState(() {
      _musicRelease = next;
      _musicThemes = const [];
      _musicLoading = false;
      _musicError = false;
    });
    if (_musicRequested && _musicAllowed && next != null)
      unawaited(_loadMusic());
  }

  void _syncMusicSettings() {
    if (!mounted) return;
    final allowed = AnimeThemesProvider.enabled;
    final nsfw = _musicNsfwSetting;
    final epoch = AnimeThemesProvider.permissionEpoch;
    if (allowed == _musicAllowed &&
        nsfw == _musicAllowNsfw &&
        epoch == _musicPermissionEpoch)
      return;
    _musicRequest?.cancel('Music permissions changed');
    _musicRequest = null;
    _music.setEnabled(allowed);
    _music.setQueue(const []);
    setState(() {
      _musicAllowed = allowed;
      _musicAllowNsfw = nsfw;
      _musicPermissionEpoch = epoch;
      _musicThemes = const [];
      _musicLoading = false;
      _musicError = false;
    });
    if (_musicRequested && allowed && _musicRelease != null)
      unawaited(_loadMusic());
  }

  void _requestMusic() {
    _musicRequested = true;
    if (_musicAllowed &&
        _musicRelease != null &&
        _musicRequest == null &&
        _musicThemes.isEmpty) {
      unawaited(_loadMusic());
    }
  }

  Future<void> _enableMusic() async {
    try {
      await AnimeThemesProvider.setEnabled(true);
      if (!mounted) return;
      _syncMusicSettings();
      _requestMusic();
    } catch (_) {
      if (mounted) {
        setState(() => _musicError = true);
        showPlatformSnackbar(
          context: context,
          content: 'settings.save-failed'.i18n,
        );
      }
    }
  }

  void _deferMusic() {
    _musicRequested = false;
    setState(() => _musicDismissEpoch++);
  }

  Future<void> _loadMusic({bool refresh = false}) async {
    final id = _musicRelease;
    if (!mounted ||
        !_musicAllowed ||
        !AnimeThemesProvider.enabled ||
        id == null ||
        !c.sourceAvailable ||
        !(ModalRoute.of(context)?.isCurrent ?? true))
      return;
    if (!refresh) {
      final hit = AnimeThemesProvider.shared.cached(id, allowNsfw: _musicAllowNsfw);
      if (hit != null) {
        _musicRequest?.cancel('Using cached themes');
        _musicRequest = null;
        if (!identical(_musicThemes, hit.themes)) _music.setQueue(hit.themes);
        if (_musicLoading || _musicError || !identical(_musicThemes, hit.themes)) {
          setState(() {
            _musicThemes = hit.themes;
            _musicLoading = false;
            _musicError = false;
          });
        }
        return;
      }
    }
    _musicRequest?.cancel('Music reloaded');
    final token = CancelToken();
    final epoch = AnimeThemesProvider.permissionEpoch;
    final nsfw = _musicAllowNsfw;
    setState(() {
      _musicRequest = token;
      _musicLoading = true;
      _musicError = false;
    });
    bool current() =>
        mounted &&
        identical(_musicRequest, token) &&
        !token.isCancelled &&
        _musicRelease == id &&
        _musicAllowed &&
        AnimeThemesProvider.enabled &&
        c.sourceAvailable &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        AnimeThemesProvider.permissionEpoch == epoch &&
        _musicAllowNsfw == nsfw;
    try {
      final result = await AnimeThemesProvider.shared.load(
        id,
        allowNsfw: nsfw,
        cancelToken: token,
        refresh: refresh,
      );
      if (!current() || result.aniListId != id) return;
      if (result.status == AnimeThemesStatus.unavailable) {
        setState(() => _musicError = true);
        return;
      }
      final themes = result.status == AnimeThemesStatus.ready
          ? result.themes
          : const <AnimeTheme>[];
      _music.setQueue(themes);
      setState(() {
        _musicThemes = themes;
        _musicError = result.status == AnimeThemesStatus.unavailable;
      });
    } catch (_) {
      if (current()) setState(() => _musicError = true);
    } finally {
      if (mounted && identical(_musicRequest, token))
        setState(() {
          _musicLoading = false;
          _musicRequest = null;
        });
    }
  }

  Widget _musicPanel({VoidCallback? onDefer}) => Builder(
    builder: (context) => DetailMusicSection(
      accent: Theme.of(context).colorScheme.primary,
      controller: _music,
      themes: _musicThemes,
      library: MusicLibrary.shared,
      onFavoritesChanged: AnimeThemesSync.shared.sync,
      enabled: _musicAllowed,
      identityAvailable: _musicRelease != null,
      loading: _musicLoading,
      error: _musicError,
      onEnable: _enableMusic,
      onDefer: onDefer ?? _deferMusic,
      onRetry: () => _loadMusic(refresh: true),
    ),
  );

  void _queueScenePlayback() {
    final intent = widget.scenePlayback;
    final historyIntent = widget.historyPlayback;
    if (intent == null && historyIntent == null ||
        _scenePlaybackQueued ||
        c.isLoading.value)
      return;
    if (historyIntent != null &&
        !_historyPlaybackExpired &&
        c.historyPlaybackPending(historyIntent)) {
      _historyPlaybackDeadline ??= Timer(const Duration(seconds: 10), () {
        if (!mounted) return;
        _historyPlaybackExpired = true;
        _queueScenePlayback();
      });
      return;
    }
    _scenePlaybackQueued = true;
    _historyPlaybackDeadline?.cancel();
    _scenePlaybackReady?.dispose();
    _scenePlaybackReady = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      final scene = intent == null ? null : c.takeScenePlayback(intent);
      final history = historyIntent == null
          ? null
          : c.takeHistoryPlayback(historyIntent);
      final canonical = history?.canonical;
      final destination = history?.destination;
      final Future<void>? playback = scene != null
          ? _playEpisode(scene.group, scene.index)
          : history == null
          ? null
          : canonical != null && destination != null
          ? _playUnified(
              canonical,
              SourcePreference(
                mode: SourceMode.manual,
                package: destination.source.package,
                audio: destination.audio,
                edition: destination.edition,
              ),
              resumeDestination: destination,
            )
          : _playEpisode(history.group, history.index);
      if (playback != null) {
        unawaited(
          playback.catchError((Object _) {
            if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true))
              return;
            final es = Localizations.localeOf(context).languageCode == 'es';
            showPlatformSnackbar(
              context: context,
              content: es
                  ? 'No se pudo abrir el episodio. Puedes reintentarlo desde esta ficha.'
                  : 'The episode could not be opened. You can try again from this page.',
            );
          }),
        );
      } else if (c.sourceAvailable && c.error.value.isEmpty) {
        final es = Localizations.localeOf(context).languageCode == 'es';
        showPlatformSnackbar(
          context: context,
          content: historyIntent != null
              ? es
                    ? 'No se pudo confirmar el episodio guardado. Elige el capítulo que quieres continuar.'
                    : 'The saved episode could not be confirmed. Choose the episode to continue.'
              : es
              ? 'Anime encontrado. Elige un episodio: la fuente no permite confirmar el capítulo de la imagen.'
              : 'Anime found. Choose an episode: this source cannot confirm the chapter in the image.',
        );
      }
    });
    // A history timeout can fire while the page is idle.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _openPerson(TMDBCast actor) {
    if (!c.sourceAvailable || actor.id <= 0) return;
    if (Platform.isAndroid) {
      Get.to<void>(() => DetailPersonPage(id: actor.id, cast: actor));
    } else {
      router.push('/person/${actor.id}', extra: actor);
    }
  }

  Future<void> _company(int id, String name) async {
    if (!c.sourceAvailable || _companyRequest != null) return;
    final token = CancelToken();
    _companyRequest = token;
    final current = c.tmdbDetail;
    final works = TmdbApi.companyWorks(id, token);
    try {
      final selected = await showDialog<DetailWork>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(name),
          content: SizedBox(
            width: 460, height: 390,
            child: FutureBuilder<List<DetailWork>>(
              future: works,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: ProgressRing());
                }
                final rows = (snapshot.data ?? const <DetailWork>[]).where(
                  (w) => w.id != current?.id || w.type != current?.mediaType,
                ).toList();
                if (rows.isEmpty) return Center(child: Text(
                  (snapshot.hasError ? 'search.detail-load-failed' : 'detail.no-related').i18n,
                ));
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    return ListTile(
                      leading: SizedBox(width: 38, height: 54,
                          child: Cover(alt: row.title, url: row.poster, headers: null, thumbnail: true)),
                      title: Text(row.title),
                      subtitle: Text([if (row.year != null) '${row.year}',
                        row.type == 'movie' ? 'detail.movie'.i18n : 'TV'].join(' · ')),
                      onTap: () => Navigator.pop(context, row),
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text('detail.close'.i18n)),
          ],
        ),
      );
      if (selected != null && mounted && c.sourceAvailable && identical(c.tmdbDetail, current)) {
        await openDetailWork(context, selected, origin: (package: widget.package, url: widget.url));
      }
    } finally {
      token.cancel('Company closed');
      _companyRequest = null;
    }
  }

  Future<void> _openTrailer() async {
    if (_trailer != null ||
        !c.sourceAvailable ||
        !AnimeDiscovery.metadataEnabled ||
        PlaybackIsolation.shared.episodeReserved)
      return;
    final detail = c.detail;
    if (detail == null) return;
    final token = CancelToken();
    setState(() => _trailer = token);
    bool current() =>
        mounted &&
        identical(_trailer, token) &&
        !token.isCancelled &&
        identical(c.detail, detail) &&
        c.sourceAvailable &&
        AnimeDiscovery.metadataEnabled &&
        !PlaybackIsolation.shared.episodeReserved &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    try {
      await _music.stop();
      if (!current()) return;
      final selected = c.officialStructure.value?.releases
          .where((item) => item.id == _musicRelease).firstOrNull;
      final asset = await resolveDetailTrailer(
        selectedRelease: selected?.id,
        title: selected?.title ?? detail.title,
        budget: HomePerformanceProfile.parse(
          JiruHubStorage.getSetting(SettingKey.homePerformanceProfile),
        ).previewResolveTimeout,
        cancelToken: token,
        current: current,
        tmdb: c.tmdbDetail,
        structure: c.officialStructure.value,
        aniListId: int.tryParse(c.aniListID.value),
      );
      if (!current()) return;
      final opened =
          asset != null && await YouTubePreviewPlayer.openExternal(asset);
      if (!opened && current()) await _trailerUnavailable();
    } catch (_) {
      if (current()) await _trailerUnavailable();
    } finally {
      if (mounted && identical(_trailer, token))
        setState(() => _trailer = null);
    }
  }

  Future<void> _trailerUnavailable() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('detail.watch-trailer'.i18n),
      content: Text('detail.trailer-unavailable'.i18n),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('detail.close'.i18n),
        ),
      ],
    ),
  );

  Worker? _roomReady, _roomCatalog;
  void _updateRoom(){
    if(!DesktopRoom.shared.enabled)return;
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||!_active)return;
      final desktop=DesktopRoom.shared;
      desktop.showDetail(this,PartyDestination.catalog(widget.package,widget.url),(target){
        if(!mounted||!_active||_openingEpisode||c.isLoading.value||target.sourceKey==null)return false;
        final groups=c.detail?.episodes;
        final group=target.group;
        if(group==null||groups==null||group>=groups.length||!c.sourceAvailable){
          desktop.issue.value='episode';
          return false;
        }
        final playlist=PartyPlaylist(package:widget.package,detail:widget.url,group:group,
          episodes:groups[group].urls,canonical:const {});
        var index=playlist.resolve(target.sourceKey!);
        final catalog=c.unifiedCatalog.value;
        if(index==null && catalog!=null && target.sourceKey==target.episode){
          final origin=catalog.episodes.expand((e)=>e.destinations).where((d)=>
            d.source.package==widget.package && d.source.url==widget.url &&
            d.group==group && d.timeline==null).firstOrNull;
          if(origin!=null){
            final keys=catalog.playlistKeys(origin);
            index=PartyPlaylist(package:widget.package,detail:widget.url,group:group,
              episodes:groups[group].urls,canonical:keys).resolve(target.episode!);
            if(index!=null && !keys.containsKey(index))index=null;
          }
        }
        if(index==null){desktop.issue.value='episode';return false;}
        unawaited(_playEpisode(group,index,expected:target));
        return true;
      }, ready: !c.isLoading.value && c.detail!=null && c.sourceAvailable,
          reload: ()=>c.onRefresh(),
          failed: !c.isLoading.value && (c.detail==null || !c.sourceAvailable));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _allowManualPlay() {
    final desktop = DesktopRoom.shared;
    if (!desktop.manualPlayBlocked) return true;
    final es = Localizations.localeOf(context).languageCode == 'es';
    showPlatformSnackbar(
      context: context,
      content: desktop.session.following
          ? (es ? 'El anfitrión elige el episodio.' : 'The host chooses the episode.')
          : (es ? 'Esperando a que todos abran la ficha.' : 'Waiting for everyone to open this show.'),
    );
    return false;
  }

  Future<void> _playEpisode(int group, int index,{PartyDestination? expected}) async {
    if (expected == null && !_allowManualPlay()) return;
    final groups = c.detail?.episodes;
    if (_openingEpisode ||
        !c.sourceAvailable ||
        groups == null ||
        group < 0 ||
        group >= groups.length ||
        index < 0 ||
        index >= groups[group].urls.length)
      return;
    _openingEpisode = true;
    _trailer?.cancel('Episode selected');
    try {
      await _music.stop();
      if (mounted && _active && c.sourceAvailable &&
          (expected==null||DesktopRoom.shared.session.following&&DesktopRoom.shared.session.destination==expected) &&
          identical(groups, c.detail?.episodes)) {
        final catalog=c.unifiedCatalog.value;
        final origin=expected==null?null:catalog?.episodes.expand((e)=>e.destinations).where((d)=>
          d.source.package==widget.package && d.source.url==widget.url && d.group==group &&
          d.index==index && d.timeline==null && d.episode.url==groups[group].urls[index].url).firstOrNull;
        await c.goWatch(context, groups[group].urls, index, group,
          canonicalKeys:origin==null?const {}:catalog!.playlistKeys(origin));
      }
    } finally {
      _openingEpisode = false;
      // The host can replace a selection during a local audio shutdown.
      // Honor only the newest destination once this request unwinds.
      if(mounted && expected!=null && DesktopRoom.shared.session.following &&
          DesktopRoom.shared.session.destination!=expected) {
        _updateRoom();
      }
    }
  }

  Future<void> _playUnified(
    CanonicalEpisode episode,
    SourcePreference preference, {
    EpisodeDestination? resumeDestination,
  }) async {
    if (_openingEpisode || !c.sourceAvailable || !_allowManualPlay()) return;
    _trailer?.cancel('Episode selected');
    setState(() => _openingEpisode = true);
    try {
      await _music.stop();
      if (mounted && _active && c.sourceAvailable) {
        await c.playUnified(
          context,
          episode,
          preference,
          resumeDestination: resumeDestination,
        );
      }
    } finally {
      if (mounted) setState(() => _openingEpisode = false);
    }
  }

  Future<void> _editTimelines() async {
    final graph = c.officialStructure.value;
    if (graph == null || !c.sourceAvailable || c.localCatalogOnly) return;
    final sources = c.catalogSources;
    final saved = c.catalogTimelines;
    final result = await showDialog<List<EpisodeTimelineBinding>>(
      context: context,
      builder: (_) => EpisodeTimelineDialog(
        graph: graph,
        sources: sources,
        existing: saved,
      ),
    );
    if (result == null ||
        !mounted ||
        !identical(c.officialStructure.value, graph))
      return;
    final ok = await UnifiedCatalogStore.saveTimelines(
      graph,
      result,
      c.catalogSources,
    );
    if (!mounted) return;
    if (ok)
      c.refreshCatalogEquivalences();
    else
      showPlatformSnackbar(
        context: context,
        content: Localizations.localeOf(context).languageCode == 'es'
            ? 'Intervalos inválidos, obsoletos o superpuestos.'
            : 'Invalid, stale or overlapping intervals.',
      );
  }

  Future<void> _editEquivalences() async {
    final graph = c.officialStructure.value, tmdb = c.tmdbDetail;
    if (graph == null ||
        tmdb == null ||
        tmdb.mediaType != 'tv' ||
        !c.sourceAvailable ||
        !AnimeDiscovery.metadataEnabled)
      return;
    final saved = c.catalogEquivalences;
    final inferred = graph.placements(tmdb);
    final initial = saved.isNotEmpty
        ? saved
        : [
            for (final e in inferred.entries)
              OfficialEpisodeEquivalence(
                anilistId: e.key,
                tmdbId: tmdb.id,
                season: e.value.season,
                firstEpisode: e.value.firstEpisode,
                count: e.value.count,
              ),
          ];
    final input = TextEditingController(
      text: const JsonEncoder.withIndent(
        '  ',
      ).convert(initial.map((e) => e.toJson()).toList()),
    );
    final es = Localizations.localeOf(context).languageCode == 'es';
    String? error;
    bool saving = false;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => StatefulBuilder(
          builder: (dialog, setDialogState) => AlertDialog(
            title: Text(es ? 'Equivalencias verificadas' : 'Verified mappings'),
            content: SizedBox(
              width: 580,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      es
                          ? 'Corrige o pega una lista JSON verificada. firstEpisode es el primer episodio de la entrega dentro de la temporada TMDB. [] restablece el cálculo automático.'
                          : 'Edit or paste a reviewed JSON array. firstEpisode is the first episode of the release in its TMDB season. [] restores automatic mapping.',
                    ),
                    const SizedBox(height: 8),
                    Text('TMDB: ${tmdb.id} · ${tmdb.title}'),
                    for (final r in graph.releases)
                      Text('AniList ${r.id} · ${r.title} (${r.count ?? "?"})'),
                    const SizedBox(height: 10),
                    TextField(
                      controller: input,
                      minLines: 5,
                      maxLines: 12,
                      enabled: !saving,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        errorText: error,
                        hintText:
                            '[{"anilistId":1,"tmdbId":${tmdb.id},"season":1,"firstEpisode":1,"count":12}]',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.of(dialog).pop(),
                child: Text('detail.close'.i18n),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        List<OfficialEpisodeEquivalence> rows;
                        try {
                          if (input.text.length > 65536)
                            throw const FormatException();
                          final raw = jsonDecode(input.text);
                          if (raw is! List<Object?>)
                            throw const FormatException();
                          rows = raw
                              .map(OfficialEpisodeEquivalence.decode)
                              .whereType<OfficialEpisodeEquivalence>()
                              .toList();
                          if (rows.length != raw.length ||
                              !UnifiedCatalogStore.validEquivalences(
                                graph,
                                tmdb,
                                rows,
                              ))
                            throw const FormatException();
                        } catch (_) {
                          setDialogState(
                            () => error = es
                                ? 'JSON inválido, IDs incorrectos o episodios superpuestos.'
                                : 'Invalid JSON, wrong IDs or overlapping episodes.',
                          );
                          return;
                        }
                        setDialogState(() => saving = true);
                        final ok = await UnifiedCatalogStore.saveEquivalences(
                          graph,
                          tmdb,
                          rows,
                        );
                        if (!dialog.mounted) return;
                        if (!ok) {
                          setDialogState(() {
                            saving = false;
                            error = es
                                ? 'No se pudieron guardar los cambios.'
                                : 'Could not save changes.';
                          });
                          return;
                        }
                        if (mounted &&
                            identical(c.officialStructure.value, graph) &&
                            c.tmdbDetail?.id == tmdb.id)
                          c.refreshCatalogEquivalences();
                        Navigator.of(dialog).pop();
                      },
                child: Text(es ? 'Guardar' : 'Save'),
              ),
            ],
          ),
        ),
      );
    } finally {
      input.dispose();
    }
  }

  Future<void> _favorite() async {
    if (_savingFavorite || !c.sourceAvailable) return;
    _savingFavorite = true;
    try {
      await c.toggleFavorite();
    } catch (_) {
    } finally {
      _savingFavorite = false;
    }
  }

  @override
  void initState() {
    super.initState();
    if (!Platform.isAndroid && Get.isRegistered<MainController>()) {
      _shell = Get.find<MainController>();
    }
    _musicAllowed = AnimeThemesProvider.enabled;
    _musicPermissionEpoch = AnimeThemesProvider.permissionEpoch;
    _musicAllowNsfw = _musicNsfwSetting;
    _music = MusicController()..setEnabled(_musicAllowed);
    _musicSettings = Listenable.merge([
      JiruHubStorage.settings.listenable(
        keys: [SettingKey.animeThemesEnabled, SettingKey.enableNSFW],
      ),
      AnimeThemesProvider.permissionChanges,
    ]);
    _musicSettings.addListener(_syncMusicSettings);
    // A cast credit can reopen a title that is already further down the stack.
    _controllerTag = Get.isRegistered<DetailPageController>(tag: widget.tag)
        ? '${widget.tag ?? "detail"}:${_nextControllerId++}'
        : widget.tag;
    c = Get.put(
      DetailPageController(
        package: widget.package,
        url: widget.url,
        heroTag: widget.tag,
        searchCatalogHint: _listing(),
      ),
      tag: _controllerTag,
    );
    if (Platform.isAndroid) {
      void syncIdentity() {
        if (mounted && _musicRequested)
          _selectMusicRelease(
            c.officialStructure.value?.seedId ??
                int.tryParse(c.aniListID.value),
          );
      }

      _mobileMusicIdentityWorkers.addAll([
        ever<OfficialAnimeStructure?>(
          c.officialStructure,
          (_) => syncIdentity(),
        ),
        ever<String>(c.aniListID, (_) => syncIdentity()),
      ]);
    }
    if(DesktopRoom.shared.enabled){
      _roomReady=ever<bool>(c.isLoading,(_)=>_updateRoom());
      // Identical source labels may need the canonical keys fetched later.
      _roomCatalog=ever<UnifiedEpisodeCatalog?>(c.unifiedCatalog,(catalog){
        final room=DesktopRoom.shared.session;
        if(catalog!=null && room.following && room.destination?.watching==true){
          _updateRoom();
        }
      });
    }
    if (widget.scenePlayback != null || widget.historyPlayback != null) {
      _scenePlaybackReady = ever<bool>(
        c.isLoading,
        (_) => _queueScenePlayback(),
      );
      if (widget.historyPlayback != null) {
        _historyPlaybackReady.addAll([
          ever<bool>(c.structureLoading, (_) => _queueScenePlayback()),
          ever<bool>(c.catalogLoading, (_) => _queueScenePlayback()),
          ever<UnifiedEpisodeCatalog?>(
            c.unifiedCatalog,
            (_) => _queueScenePlayback(),
          ),
        ]);
      }
      _queueScenePlayback();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (_active != active) {
      _active = active;
      if (active) {
        _updateRoom();
        _shell?.showDetailActions(this, c.desktopActions());
      } else {
        _shell?.clearDetailActions(this);
      }
    }
    if (!active) {
      _musicRequest?.cancel('Detail hidden');
      _musicRequest = null;
      _musicLoading = false;
      unawaited(_music.stop());
    } else if (_musicRequested &&
        _musicAllowed &&
        _musicRelease != null &&
        _musicThemes.isEmpty &&
        _musicRequest == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _musicRequest == null) unawaited(_loadMusic());
      });
    }
  }

  @override
  void dispose() {
    for (final worker in _mobileMusicIdentityWorkers) {
      worker.dispose();
    }
    _roomReady?.dispose();
    _roomCatalog?.dispose();
    DesktopRoom.shared.hideDetail(this);
    _musicSettings.removeListener(_syncMusicSettings);
    _musicRequest?.cancel('Detail closed');
    _music.dispose();
    _scenePlaybackReady?.dispose();
    _historyPlaybackDeadline?.cancel();
    for (final worker in _historyPlaybackReady) {
      worker.dispose();
    }
    _trailer?.cancel('Detail closed');
    _seasonRequest?.cancel('Detail closed');
    _extraRequest?.cancel('Detail closed');
    _companyRequest?.cancel('Detail closed');
    _shell?.clearDetailActions(this);
    Get.delete<DetailPageController>(tag: _controllerTag);
    super.dispose();
  }

  Widget _loadFailure() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(c.error.value),
        TextButton(
          onPressed: c.isLoading.value ? null : c.onRefresh,
          child: Text('search.retry'.i18n),
        ),
        if (EpisodeEngines.supported && c.sourceAvailable &&
            extensionDocument(c.runtime.value!.extension.webSite, detail: c.url) != null)
          TextButton.icon(
            icon: const Icon(Icons.public),
            label: Text(Localizations.localeOf(context).languageCode == 'es'
                ? 'Abrir ficha web' : 'Open web details'),
            onPressed: () {
              if (c.sourceAvailable) openExtensionWeb(context, c.package, detail: c.url);
            },
          ),
      ],
    ),
  );

  Widget _buildAndroidDetail(BuildContext context) {
    return Scaffold(
      body: Obx(() {
        late String episodesString;
        if (c.type == ExtensionType.bangumi) {
          episodesString = 'video.episodes'.i18n;
        } else {
          episodesString = 'reader.chapters'.i18n;
        }

        if (c.error.value.isNotEmpty) {
          return _loadFailure();
        }
        if (c.isLoading.value)
          return const Center(child: CircularProgressIndicator());
        final tabs = [
          if (!LayoutUtils.isTablet) Tab(text: episodesString),
          Tab(text: 'detail.overview'.i18n),
          if (c.type == ExtensionType.bangumi) Tab(text: 'detail.cast'.i18n),
          if (c.type == ExtensionType.bangumi)
            Tab(
              icon: const Icon(Icons.music_note_outlined),
              text: 'detail.music'.i18n,
            ),
        ];

        final content = DefaultTabController(
          length: tabs.length,
          child: NestedScrollView(
            controller: c.scrollController,
            headerSliverBuilder:
                (BuildContext context, bool innerBoxIsScrolled) {
                  return [
                    SliverAppBar(
                      pinned: true,
                      floating: false,
                      snap: false,
                      primary: true,
                      title: DetailAppbarTitle(
                        c.detail?.title ?? '',
                        controller: c.scrollController,
                      ),
                      flexibleSpace: DetailAppbarflexibleSpace(
                        tag: _controllerTag,
                      ),
                      bottom: TabBar(isScrollable: true, tabs: tabs),
                      actions: [
                        // DetailTrackingButton
                        DetailTrackingButton(tag: _controllerTag),

                        // webview
                        IconButton(
                          onPressed: () {
                            final runtime = c.runtime.value;
                            if (runtime == null || !c.sourceAvailable) return;
                            Get.to<void>(
                              () => WebViewPage(
                                extensionRuntime: runtime,
                                url: c.url,
                              ),
                            );
                          },
                          icon: const Icon(Icons.public),
                        ),
                        PopupMenuButton<String>(
                          icon: const Icon(Icons.more_vert),
                          onSelected: (_) {
                            if (mounted && c.sourceAvailable) {
                              unawaited(c.modifyTMDBBinding());
                            }
                          },
                          itemBuilder: (context) {
                            return [
                              if (c.detail != null)
                                PopupMenuItem<String>(
                                  value: 'tmdb',
                                  child: Text('detail.modify-tmdb-binding'.i18n),
                                ),
                            ];
                          },
                        ),
                      ],
                      expandedHeight: 400,
                    ),
                  ];
                },
            body: Padding(
              padding: const EdgeInsets.all(8),
              child: SafeArea(
                top: false,
                child: TabBarView(
                  children: [
                    if (!LayoutUtils.isTablet)
                      DetailEpisodes(tag: _controllerTag),
                    DetailOverView(tag: _controllerTag),
                    if (c.type == ExtensionType.bangumi)
                      Obx(() {
                        if (c.tmdbDetail == null ||
                            c.tmdbDetail!.casts.isEmpty) {
                          return Column(
                            children: [
                              const SizedBox(height: 100),
                              Text('detail.no-tmdb-data'.i18n),
                              const SizedBox(height: 8),
                              FilledButton(
                                onPressed: () {
                                  c.modifyTMDBBinding();
                                },
                                child: Text('detail.modify-tmdb-binding'.i18n),
                              ),
                            ],
                          );
                        }
                        return ListView.builder(
                          padding: const EdgeInsets.all(0),
                          itemBuilder: (context, index) {
                            final cast = c.tmdbDetail!.casts[index];
                            late String url = '';
                            if (cast.profilePath != null) {
                              url =
                                  TmdbApi.getImageUrl(cast.profilePath!) ?? '';
                            }

                            return ListTile(
                              leading: Container(
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: CacheNetWorkImagePic(
                                  url,
                                  width: 50,
                                  height: 50,
                                  headers: c.detail?.headers,
                                ),
                              ),
                              title: Text(cast.name),
                              subtitle: Text(cast.character),
                              onTap: () => _openPerson(cast),
                            );
                          },
                          itemCount: c.tmdbDetail!.casts.length,
                        );
                      }),
                    if (c.type == ExtensionType.bangumi)
                      DetailMusicTab(
                        index: tabs.length - 1,
                        onSelected: () {
                          _selectMusicRelease(
                            c.officialStructure.value?.seedId ??
                                int.tryParse(c.aniListID.value),
                          );
                          _requestMusic();
                        },
                        onDeferred: _deferMusic,
                        builder: (context, onDefer) => SingleChildScrollView(
                          padding: const EdgeInsets.all(12),
                          child: _musicPanel(onDefer: onDefer),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        if (LayoutUtils.isTablet) {
          return Row(
            children: [
              Expanded(child: content),
              Expanded(
                child: SafeArea(child: DetailEpisodes(tag: _controllerTag)),
              ),
            ],
          );
        }
        return content;
      }),
    );
  }

  Widget _buildDesktopDetail(BuildContext context) {
    return Obx(() {
      if (c.error.value.isNotEmpty) {
        return _loadFailure();
      }

      if (c.isLoading.value) {
        if (c.type == ExtensionType.bangumi && c.sourceAvailable) {
          final hint = c.searchCatalogHint;
          final row = hint != null && hint.matchesSource(c.extension, widget.url)
              ? hint.item : null;
          final local = c.localPreview.value;
          final title = local?.title ?? row?.title ?? '';
          if (title.isNotEmpty) {
            return ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: Row(
                  children: [
                    SizedBox(width: 124, height: 182,
                      child: _PendingPoster(title: title, cover: local?.cover ?? row?.cover,
                          headers: local?.cover == null ? row?.headers : local?.headers)),
                    const SizedBox(width: 22),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, maxLines: 3, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 26, color: Colors.white, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 16),
                        const LinearProgressIndicator(minHeight: 2),
                      ],
                    )),
                  ],
                ),
              ),
            );
          }
        }
        return const Center(child: ProgressRing());
      }
      final detail = c.detail;
      if (detail == null) return _loadFailure();
      // Keep manga/novel layouts unchanged; this redesign is for anime.
      if (c.type == ExtensionType.bangumi) {
        final tmdb = c.tmdbDetail,
            history = c.history.value,
            group = c.selectEpGroup.value;
        final favorite = c.isFavorite.value,
            source = c.extension?.name ?? widget.package;
        final structure = c.officialStructure.value;
        final catalog = c.unifiedCatalog.value,
            catalogLoading = c.catalogLoading.value;
        final historyIntent = widget.historyPlayback;
        final resumeEpisode = historyIntent == null
            ? null
            : c.historyPlaybackSelection(historyIntent)?.canonical?.key;
        final aniListId = structure?.seedId ?? int.tryParse(c.aniListID.value);
        return ValueListenableBuilder(
          valueListenable: JiruHubStorage.settings.listenable(
            keys: [
              SettingKey.episodeProgress,
              SettingKey.homePerformanceProfile,
              SettingKey.homeAnimations,
              SettingKey.listMode,
              SettingKey.detailSpoilers,
              SettingKey.detailAutoplay,
              SettingKey.homeYouTubePreview,
              SettingKey.homeMetadata,
              SettingKey.tmdbKey,
              SettingKey.language,
              SettingKey.animeThemesEnabled,
              SettingKey.enableNSFW,
              UnifiedCatalogStore.qualityKey,
              UnifiedCatalogStore.qualityLearningKey,
              UnifiedCatalogStore.qualityProbeKey,
              UnifiedCatalogStore.preferencesKey,
              UnifiedCatalogStore.equivalencesKey,
              UnifiedCatalogStore.timelinesKey,
            ],
          ),
          builder: (context, box, _) {
            final profile = HomePerformanceProfile.parse(box.get(SettingKey.homePerformanceProfile));
            final autoplay = JiruHubStorage.detailAutoplay;
            final previewsAllowed = embeddedYouTubeAvailable && profile.autoplay &&
                AnimeDiscovery.metadataEnabled && box.get(SettingKey.homeYouTubePreview) == true &&
                box.get(SettingKey.homeAnimations) != false && !MediaQuery.disableAnimationsOf(context) &&
                widget.historyPlayback == null && widget.scenePlayback == null;
            return AnimeDetailView(
            detail: detail,
            trailerControl: !previewsAllowed ? null : IconButton(
              tooltip: 'detail.autoplay'.i18n,
              isSelected: autoplay,
              selectedIcon: Builder(builder: (context) =>
                  Icon(Icons.motion_photos_on, color: Theme.of(context).colorScheme.primary)),
              icon: const Icon(Icons.motion_photos_off_outlined),
              onPressed: () => JiruHubStorage.setSetting(SettingKey.detailAutoplay, !autoplay),
            ),
            preview: !previewsAllowed || !autoplay || _trailer != null || _openingEpisode
                ? null : (presentation) {
              final release = presentation.aniListId;
              if (release == null || release <= 0) return null;
              return DetailTrailerPreview(
                key: ValueKey((release, profile, tmdb?.id, tmdb?.mediaType, structure?.seedId)),
                profile: profile, scroll: c.scrollController,
                allowed: () => mounted && c.sourceAvailable && !_openingEpisode &&
                    _trailer == null && !_music.playing && !_music.loading &&
                    AnimeDiscovery.metadataEnabled && JiruHubStorage.detailAutoplay &&
                    box.get(SettingKey.homeYouTubePreview) == true,
                resolve: (token, current) => resolveDetailTrailer(
                  title: presentation.title, budget: profile.previewResolveTimeout,
                  current: current, cancelToken: token, structure: structure,
                  selectedRelease: release, tmdb: tmdb, aniListId: release,
                ),
              );
            },
            restoreVisit: widget.historyPlayback == null && widget.scenePlayback == null,
            hideSpoilers: box.get(SettingKey.detailSpoilers) == true,
            onHideSpoilers: (value) => JiruHubStorage.setSetting(SettingKey.detailSpoilers, value),
            onCompany: (box.get(SettingKey.tmdbKey) as String? ?? '').isEmpty ? null : _company,
            tmdb: tmdb,
            history: history,
            group: group,
            aniListId: aniListId,
            musicSection: _musicPanel(),
            onMusicSelected: _requestMusic,
            onReleaseChanged: _selectMusicRelease,
            musicDismissEpoch: _musicDismissEpoch,
            structure: structure,
            catalog:
                box.get(SettingKey.homeMetadata) == true || c.localCatalogOnly
                ? catalog
                : null,
            catalogLoading: catalogLoading,
            resumeEpisode: resumeEpisode,
            onFindSeasonSources: c.localCatalogOnly ? null : c.findSeasonSources,
            canonicalProgress: catalog == null
                ? const {}
                : EpisodeProgressStore.canonicalSnapshot(
                    catalog,
                    JiruHubStorage.getSetting(SettingKey.episodeProgress),
                  ),
            originPackage: widget.package,
            onUnifiedPlay: _playUnified,
            unifiedBusy: _openingEpisode,
            onEditTimelines:
                structure != null && !c.localCatalogOnly && !_openingEpisode
                ? _editTimelines
                : null,
            equivalences: c.catalogEquivalences,
            onEditEquivalences:
                structure != null &&
                    tmdb?.mediaType == 'tv' &&
                    box.get(SettingKey.homeMetadata) == true
                ? _editEquivalences
                : null,
            progress: EpisodeProgressStore.decodeTitle(
              JiruHubStorage.getSetting(SettingKey.episodeProgress),
              widget.package,
              widget.url,
            ),
            sourceName: source,
            scrollController: c.scrollController,
            onGroup: (value) => c.selectEpGroup.value = value,
            onPlay: _playEpisode,
            favorite: favorite,
            onFavorite: _favorite,
            episodeDownload: (group, index) => EpisodeDownloadButton(
              request: c.originalDownloadRequest(group, index),
            ),
            unifiedDownload: (episode, preference) => EpisodeDownloadButton(
              request: c.unifiedDownloadRequest(episode, preference),
            ),
            onTrailer: AnimeDiscovery.metadataEnabled ? _openTrailer : null,
            trailerBusy: _trailer != null,
            onBind: c.modifyTMDBBinding,
            tracking: DetailTrackingButton(tag: _controllerTag),
            loadSeason:
                (box.get(SettingKey.tmdbKey) as String? ?? '').isNotEmpty
                ? (id, season) {
                    if (!c.sourceAvailable || c.tmdbDetail?.id != id)
                      return Future.value(<int, TmdbEpisodeArtwork>{});
                    _seasonRequest?.cancel('Season changed');
                    final token = _seasonRequest = CancelToken();
                    return TmdbApi.getSeasonEpisodes(id, season, cancelToken: token);
                  }
                : null,
            loadReleaseArtwork: AnimeDiscovery.metadataEnabled
                ? KitsuEpisodeArtwork.shared.request : null,
            artworkFallback: AnimeDiscovery.metadataEnabled
                ? AnimeDiscovery.episodeThumbnails : null,
            originUrl: widget.url,
            onRelated: (item) {
              final source = c.extension;
              if (!c.sourceAvailable || source == null || item.url == widget.url) return;
              unawaited(DetailPage.open(context,
                package: widget.package, url: item.url,
                hint: source.nsfw ? null :
                    SearchCatalogHint.fromSource(source: source, item: item),
              ));
            },
            onPerson: _openPerson,
            onWork: (work) => openDetailWork(context, work,
              origin: (package: widget.package, url: widget.url)),
            extrasKey: (
              tmdb?.id,
              tmdb?.mediaType,
              aniListId,
              box.get(SettingKey.homeMetadata),
              box.get(SettingKey.tmdbKey)?.hashCode,
              box.get(SettingKey.language),
            ),
            loadExtras: () async {
              final loadTmdb =
                  tmdb != null &&
                  (box.get(SettingKey.tmdbKey) as String? ?? '').isNotEmpty;
              _extraRequest?.cancel('Details changed');
              final token = _extraRequest = CancelToken();
              final tmdbData = loadTmdb
                  ? TmdbApi.getDetailExtras(tmdb.id, tmdb.mediaType, cancelToken: token)
                  : Future.value(const DetailMediaExtras());
              final relationData =
                  aniListId != null && AnimeDiscovery.metadataEnabled
                  ? AnimeDiscovery.relatedWorks(
                      aniListId,
                    ).onError((_, __) => const [])
                  : Future.value(const <DetailWork>[]);
              final media = await tmdbData;
              final relations = await relationData;
              return DetailMediaExtras(
                backdrops: media.backdrops,
                posters: media.posters,
                related: [...relations, ...media.related],
              );
            },
            profile: profile,
            animations: box.get(SettingKey.homeAnimations) != false,
            listMode: box.get(SettingKey.listMode) == 'list',
            onListMode: (value) => JiruHubStorage.setSetting(
              SettingKey.listMode,
              value ? 'list' : 'grid',
            ),
          );
          },
        );
      }
      return Stack(
        children: [
          Animate(
            child: Cover(
              alt: c.detail?.title ?? '',
              url: c.backgorund,
              noText: true,
              headers: c.detail?.headers,
            ),
          ).blur(begin: const Offset(10, 10), end: const Offset(0, 0)),
          Positioned.fill(
            child: DetailBackgroundColor(controller: c.scrollController),
          ),
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  controller: c.scrollController,
                  padding: EdgeInsets.symmetric(
                    horizontal: constraints.maxWidth > 1200 ? 150 : 20,
                    vertical: 16,
                  ),
                  child: Column(
                    children: [
                      const SizedBox(height: 300),
                      SizedBox(
                        height: 330,
                        child: Row(
                          children: [
                            if (c.detail!.cover != null)
                              if (constraints.maxWidth > 600) ...[
                                Container(
                                  width: 230,
                                  height: double.infinity,
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: CacheNetWorkImagePic(
                                    c.detail?.cover ?? '',
                                    headers: c.detail?.headers,
                                    canFullScreen: true,
                                  ),
                                ),
                                const SizedBox(width: 30),
                              ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  SelectableText(
                                    c.detail?.title ?? '',
                                    style: const TextStyle(
                                      fontSize: 30,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  DetailExtensionTile(tag: _controllerTag),
                                  const SizedBox(height: 20),
                                  Row(
                                    children: [
                                      // 收藏按钮
                                      DetailFavoriteButton(tag: _controllerTag),
                                      const SizedBox(width: 8),
                                      DetailTrackingButton(tag: _controllerTag),
                                      const SizedBox(width: 8),

                                      if (c.tmdbDetail != null)
                                        fluent.Button(
                                          child: const Padding(
                                            padding: EdgeInsets.only(
                                              left: 10,
                                              right: 10,
                                              top: 5,
                                              bottom: 5,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text("TMDB"),
                                                SizedBox(width: 8),
                                                Icon(
                                                  fluent.FluentIcons.pop_expand,
                                                ),
                                              ],
                                            ),
                                          ),
                                          onPressed: () {
                                            ExternalBrowserService.open(
                                              Uri.parse(
                                                "https://www.themoviedb.org/${c.tmdbDetail!.mediaType}/${c.tmdbDetail!.id}",
                                              ),
                                            );
                                          },
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 30),
                      if (c.detail?.episodes != null)
                        DetailEpisodes(tag: _controllerTag),
                      const SizedBox(height: 16),
                      Obx(() {
                        if (c.tmdbDetail == null ||
                            c.tmdbDetail!.backdrop == null) {
                          return const SizedBox();
                        }
                        final images = [
                          c.tmdbDetail!.backdrop!,
                          ...c.tmdbDetail!.images,
                        ];
                        return fluent.Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: CardTile(
                            title: 'tmdb.backdrops'.i18n,
                            child: SizedBox(
                              height: 300,
                              child: ListView.builder(
                                scrollDirection: Axis.horizontal,
                                itemBuilder: (context, index) {
                                  final image = images[index];
                                  final url = TmdbApi.getImageUrl(image);
                                  if (url == null) {
                                    return const SizedBox();
                                  }
                                  return Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    margin: const EdgeInsets.only(right: 8),
                                    child: CacheNetWorkImagePic(
                                      url,
                                      height: 200,
                                      canFullScreen: true,
                                    ),
                                  );
                                },
                                itemCount: images.length,
                              ),
                            ),
                          ),
                        );
                      }),
                      Obx(() {
                        if (c.tmdbDetail == null ||
                            c.tmdbDetail!.casts.isEmpty) {
                          return const SizedBox();
                        }
                        return fluent.Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: CardTile(
                            title: 'detail.cast'.i18n,
                            child: SizedBox(
                              height: 150,
                              child: ListView.builder(
                                scrollDirection: Axis.horizontal,
                                itemBuilder: (context, index) {
                                  final cast = c.tmdbDetail!.casts[index];
                                  String? url;
                                  if (cast.profilePath != null) {
                                    url = TmdbApi.getImageUrl(
                                      cast.profilePath!,
                                    );
                                  }
                                  return MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: () => _openPerson(cast),
                                      child: Container(
                                        padding: const EdgeInsets.only(
                                          right: 16,
                                        ),
                                        width: 170,
                                        child: Column(
                                          children: [
                                            Container(
                                              decoration: const BoxDecoration(
                                                shape: BoxShape.circle,
                                              ),
                                              clipBehavior: Clip.antiAlias,
                                              child: CacheNetWorkImagePic(
                                                url ?? '',
                                                width: 100,
                                                height: 100,
                                              ),
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              cast.name,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            Text(
                                              cast.character,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                                itemCount: c.tmdbDetail!.casts.length,
                              ),
                            ),
                          ),
                        );
                      }),
                      Obx(() {
                        if (c.detail?.desc == null) {
                          return const SizedBox();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: CardTile(
                            title: "detail.overview".i18n,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: SelectableText(
                                c.tmdbDetail?.overview ?? c.detail?.desc ?? '',
                                style: const TextStyle(height: 2),
                              ),
                            ),
                          ),
                        );
                      }),
                      Obx(() {
                        if (c.tmdbDetail == null) {
                          return const SizedBox();
                        }
                        return CardTile(
                          title: 'detail.additional-info'.i18n,
                          child: Wrap(
                            children: [
                              ...[
                                _buildInfoTile(
                                  context,
                                  'tmdb.status'.i18n,
                                  c.tmdbDetail!.status,
                                ),
                                _buildInfoTile(
                                  context,
                                  'tmdb.genres'.i18n,
                                  c.tmdbDetail!.genres.join(', '),
                                ),
                                _buildInfoTile(
                                  context,
                                  'tmdb.languages'.i18n,
                                  c.tmdbDetail!.languages.join(', '),
                                ),
                                _buildInfoTile(
                                  context,
                                  'tmdb.release-date'.i18n,
                                  c.tmdbDetail!.releaseDate,
                                ),
                                _buildInfoTile(
                                  context,
                                  'tmdb.original-title'.i18n,
                                  c.tmdbDetail!.originalTitle,
                                ),
                                _buildInfoTile(
                                  context,
                                  'tmdb.runtime'.i18n,
                                  c.tmdbDetail!.runtime.toString(),
                                ),
                              ].map((e) => SizedBox(width: 200, child: e)),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroidDetail,
      desktopBuilder: _buildDesktopDetail,
    );
  }
}

Widget _buildInfoTile(BuildContext context, String title, String value) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      SelectableText(value),
      const SizedBox(height: 16),
    ],
  );
}
