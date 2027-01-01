import 'package:jiruhub/services/media/android_home_preview.dart';
import 'dart:io';
import 'dart:math' as math;
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:extended_image/extended_image.dart';
import 'package:jiruhub/data/services/image_disk_cache.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:window_manager/window_manager.dart';
import 'package:jiruhub/models/home_media_preferences.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'preview_visibility.dart';
import 'preview_visibility_observer.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'dart:ui' show ImageFilter;

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/views/widgets/music/music_workspace.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/data/providers/trailers/trailer_resolver.dart';
import 'package:jiruhub/data/services/detail_trailer.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/widgets/home/android_trailer.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_recovery.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'youtube_preview_view.dart';
import 'youtube_preview_layout.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/data/providers/hero_tmdb_synopsis.dart';
import 'hero_artwork.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
export 'package:jiruhub/models/featured.dart';

/// Responsive geometry, independent of the media player.
double featuredHeroHeight(double width, double viewportHeight, double textScale) {
  final preferred = (width * .32 + 168).clamp(360.0, 680.0).toDouble();
  final ceiling = (viewportHeight * .82).clamp(360.0, 680.0).toDouble();
  final base = preferred < ceiling ? preferred : ceiling;
  return base + (textScale.clamp(1.0, 3.0) - 1) * 190;
}

/// Prefer an available, permitted Spanish translation without hiding the source.
String featuredHeroOverview(Featured item, {
  required Object? locale,
  required bool showPreviewActions,
  required String? spanishSynopsis,
}) {
  if (showPreviewActions &&
      spanishSynopsis != null &&
      spanishSynopsis.trim().isNotEmpty &&
      HeroTmdbSynopsis.permitted(item, locale)) {
    return spanishSynopsis;
  }
  return item.overview;
}

class FeaturedHero extends StatefulWidget {
  const FeaturedHero({
    super.key, required this.item, this.onView, this.onFavorite,
    this.isFavorite = false, this.autoplay = false,
    this.profile = HomePerformanceProfile.balanced, this.active = true,
    this.showPreviewActions = true, this.onScrollPauseChanged,
    this.animations = true, this.onMediaState, this.tmdbArtwork = false, this.mediaController, this.youtubeAllowed = false, this.previewSeconds = 0, this.fullPreview = false,
  });
  final Featured item;
  final VoidCallback? onView, onFavorite;
  final bool isFavorite, autoplay, active, animations, tmdbArtwork;
  final HomePerformanceProfile profile;
  final ValueChanged<FeaturedMediaState>? onMediaState;
  final ValueChanged<bool>? onScrollPauseChanged;
  final FeaturedMediaController? mediaController;
  final bool youtubeAllowed, showPreviewActions;
  final int previewSeconds;
  final bool fullPreview;

  @override
  State<FeaturedHero> createState() => _FeaturedHeroState();
}

class _FeaturedHeroState extends State<FeaturedHero> with SingleTickerProviderStateMixin, WidgetsBindingObserver, WindowListener {
  final _pc = Get.find<PaletteController>();
  late final AnimationController _entrance;
  bool _systemReduceMotion = false;
  bool _foreground = true, _routeVisible = true;
  bool get _visible => widget.active && _foreground && _routeVisible;
  bool _windowVisible = false, _heroVisible = false;
  bool _nativeVisible = false;
  bool get _desktop => Platform.isLinux || Platform.isWindows || Platform.isMacOS;
  bool get _previewVisible => _visible && _windowVisible && _heroVisible;
  bool _canCheckWindow(AppLifecycleState? state) => state == null ||
      state == AppLifecycleState.resumed || (_desktop && state == AppLifecycleState.inactive);
  final _heroBounds = GlobalKey();
  final _youtubeBounds = GlobalKey();
  late final _visibilityObserver = PreviewVisibilityObserver(_checkGeometry);
  Size? _visibilityLayoutSize;
  bool _geometryFits = false;
  Rect? _playerBounds;
  bool _autoplayInView = false;
  ScrollPosition? _homeScroll;
  bool _scrollPaused = false;

  void _observeHomeScroll() {
    final next = Scrollable.maybeOf(context,axis:Axis.vertical)?.position;
    if (identical(next,_homeScroll)) return;
    _homeScroll?.removeListener(_scheduleScrollCheck);
    _homeScroll = next;
    next?.addListener(_scheduleScrollCheck);
    _scheduleScrollCheck();
  }

  void _scheduleScrollCheck() => _visibilityObserver.request();

  void _checkGeometry() {
    if (!mounted || !_visible || !_windowVisible) return;
    final hero = _heroBounds.currentContext;
    final bounds = _playerBounds;
    final fits = bounds != null;
    final nativeBox = _youtubeBounds.currentContext;
    final visible = PreviewVisibility.visibleFraction(hero) > 0;
    // The player is centered on wide screens, but at the top in stacked
    // layouts. Use its real clip, not the distance from the start of Home.
    final fraction = !visible || !fits ? 0.0
        : nativeBox != null
            ? PreviewVisibility.visibleFraction(nativeBox, youtube: true)
            : PreviewVisibility.visibleFraction(hero, area: bounds, youtube: true);
    final paused = !visible || (fits && (Platform.isAndroid ? fraction <= .5 : fraction == 0));
    final changed = paused != _scrollPaused;
    final autoplay = fraction > .5;
    final geometryChanged = fits != _geometryFits || autoplay != _autoplayInView;
    _geometryFits = fits;
    _autoplayInView = autoplay;
    final native = nativeBox != null && fraction > 0 &&
        (autoplay || _manualPreview || _mediaController.hasStarted);
    final visibilityChanged = visible != _heroVisible;
    if (visibilityChanged || native != _nativeVisible) {
      PreviewDiagnostics.trace(PreviewTraceStage.visibility, visible: visible,
        nativeVisible: native, active: _visible, focused: _windowVisible);
    }
    if (visibilityChanged || changed) {
      setState(() {
        _heroVisible = visible;
        _scrollPaused = paused;
        if (!visible) _invalidateTrailer();
      });
    }
    // Pause before hiding. On return, restore native visibility before play.
    if (changed && paused) _mediaController.setScrollPaused(true);
    if (native != _nativeVisible) {
      _nativeVisible = native;
      _mediaController.setSurfaceVisible(native);
    }
    if (changed) {
      if (!paused) _mediaController.setScrollPaused(false);
      widget.onScrollPauseChanged?.call(paused);
    }
    if (geometryChanged || changed || visibilityChanged) _syncPreview();
    _syncVisibilityWatchdog();
  }

  void _syncVisibilityWatchdog() {
    _visibilityObserver.watchNativeSurface(
      _visible && _windowVisible && _youtubeSurface);
  }
  int _windowEpoch = 0;
  bool _manualPreview = false;
  bool _blockedUntilSelection = false;
  bool get _canEmbed => homeEmbedAvailable && widget.youtubeAllowed && (!Platform.isAndroid || _hasYouTube(widget.item));
  Duration get _previewLimit => HomeMediaPreferences.effectiveLimit(widget.profile, widget.previewSeconds);

  void _windowUnavailable() {
    ++_windowEpoch;
    if (mounted && (_windowVisible || _heroVisible)) {
      setState(() { _windowVisible = false; _heroVisible = false; });
    } else {
      _windowVisible = false;
      _heroVisible = false;
    }
    _nativeVisible = false;
    _manualPreview = false;
    _invalidateTrailer();
    _mediaController.setSurfaceVisible(false);
    _mediaController.suspend();
    _previewKey = null;
    _syncVisibilityWatchdog();
  }

  Future<void> _refreshWindow() async {
    final epoch = ++_windowEpoch;
    bool visible = !_desktop;
    if (_desktop) {
      try {
        visible = (await windowManager.isVisible()) &&
            !(await windowManager.isMinimized()) && (await windowManager.isFocused());
      } catch (_) { visible = false; }
    }
    if (!mounted || epoch != _windowEpoch) return;
    PreviewDiagnostics.trace(PreviewTraceStage.windowCheck, focused: visible, active: _visible);
    if (!visible) { _windowUnavailable(); return; }
    if (!_windowVisible) setState(() => _windowVisible = true);
    _visibilityObserver.request();
  }

  @override
  void onWindowMinimize() => _windowUnavailable();
  @override
  void onWindowBlur() => _windowUnavailable();
  @override
  void onWindowClose() => _windowUnavailable();
  @override
  void onWindowRestore() { unawaited(_refreshWindow()); }
  @override
  void onWindowFocus() { unawaited(_refreshWindow()); }
  @override
  void onWindowResize() => _visibilityObserver.request();
  @override
  void didChangeMetrics() => _visibilityObserver.request();
  bool get _reduceMotion => _systemReduceMotion || !widget.profile.animations || !widget.animations || !_visible;
  int _imageIndex = 0;
  int _artworkGeneration = 0;
  HeroTmdbImages _tmdb = HeroTmdbArtwork.empty;
  String? _artworkRequest;
  String? _synopsisRequest;
  String? _spanishSynopsis;
  CancelToken? _synopsisToken;

  void _resolveSynopsis() {
    final item = widget.item;
    final locale = JiruHubStorage.getSetting(SettingKey.language);
    final enabled = _visible && widget.showPreviewActions &&
        HeroTmdbSynopsis.permitted(item, locale);
    final key = enabled
        ? '${item.identity}|${item.artworkYear}|${item.artworkFormat}|${item.trailerSeasonNumber}|'
          '${item.trailerHasPrequel}|${item.artworkAliases.join('|')}|$locale|'
          '${JiruHubStorage.getSetting(SettingKey.tmdbKey).hashCode}'
        : null;
    if (_synopsisRequest == key) return;
    _synopsisRequest = key;
    _spanishSynopsis = null;
    _synopsisToken?.cancel('Featured title or permissions changed');
    _synopsisToken = null;
    if (key == null || locale is! String) return;
    final token = CancelToken();
    _synopsisToken = token;
    unawaited(HeroTmdbSynopsis.resolve(item, locale: locale, token: token).then((overview) {
      if (mounted && identical(_synopsisToken, token) && !token.isCancelled &&
          _visible && HeroTmdbSynopsis.permitted(item, locale) && overview != null) {
        setState(() => _spanishSynopsis = overview);
      }
    }));
  }

  String _displayOverview(Featured item) => featuredHeroOverview(
    item,
    locale: JiruHubStorage.getSetting(SettingKey.language),
    showPreviewActions: widget.showPreviewActions,
    spanishSynopsis: _spanishSynopsis,
  );

  void _resolveArtwork() {
    _resolveSynopsis();
    final item = widget.item;
    final enabled = widget.tmdbArtwork && _visible;
    final key = '$enabled|${item.identity}|${item.artworkYear}|${item.artworkFormat}|${JiruHubStorage.getSetting(SettingKey.language)}|${JiruHubStorage.getSetting(SettingKey.tmdbKey).hashCode}';
    if (_artworkRequest == key) return;
    _artworkRequest = key;
    final generation = ++_artworkGeneration;
    _tmdb = HeroTmdbArtwork.empty;
    _imageIndex = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && generation == _artworkGeneration) _updatePalette(); });
    if (!enabled) return;
    HeroTmdbArtwork.resolve(titles: item.artworkAliases.isEmpty ? [item.title] : item.artworkAliases,
      year: item.artworkYear, format: item.artworkFormat, recommendation: item.anilistId != null).then((value) {
      if (!mounted || generation != _artworkGeneration || !_visible || !widget.tmdbArtwork) return;
      final source = _imageIndex < _images.length ? _images[_imageIndex].source : null;
      setState(() {
        _tmdb = value;
        final index = _images.indexWhere((image) => image.source == source);
        _imageIndex = index < 0 ? 0 : index;
        if (value.backdrop != null && (_imageIndex >= _images.length || _images[_imageIndex].poster)) {
          final better = _images.indexWhere((image) => image.source == value.backdrop);
          if (better >= 0) _imageIndex = better;
        }
      });
      _updatePalette();
    });
  }
  List<({String source, bool poster})> get _images => [
    if (widget.item.backdrop.trim().isNotEmpty) (source: widget.item.backdrop, poster: false),
    if (widget.item.secondaryBackdrop?.trim().isNotEmpty == true && widget.item.secondaryBackdrop != widget.item.backdrop)
      (source: widget.item.secondaryBackdrop!, poster: false),
    if (_tmdb.backdrop != null && _tmdb.backdrop != widget.item.backdrop && _tmdb.backdrop != widget.item.secondaryBackdrop)
      (source: _tmdb.backdrop!, poster: false),
    if (widget.item.cover?.trim().isNotEmpty == true) (source: widget.item.cover!, poster: true),
  ];

  ImageProvider<Object> _provider(String source) {
    final uri = Uri.tryParse(source);
    if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
      final headers = PublicCoverRequest.headers(source,
        source == widget.item.cover ? widget.item.coverHeaders : null);
      return ResizeImage(ExtendedNetworkImageProvider(source, headers: headers,
        cache: true, cacheKey: ImageDiskCache.requested(PublicCoverRequest.cacheKey(source, headers))),
        width: widget.profile.imageWidth, allowUpscaling: false);
    }
    if (uri != null && uri.scheme == 'file') return FileImage(File.fromUri(uri));
    return FileImage(File(source));
  }

  String _imageKey(String source) => PublicCoverRequest.cacheKey(source,
      source == widget.item.cover ? widget.item.coverHeaders : null) ?? source;

  void _updatePalette() {
    if (!_visible) return;
    final images = _images;
    _pc.selectFeatured(widget.item.identity,
        _imageIndex < images.length ? _imageKey(images[_imageIndex].source) : null);
  }

  late final _mediaController = widget.mediaController ?? FeaturedMediaController(createSession: createHomePreviewSession);
  bool get _youtubeSurface => _mediaController.surfaceSource == TrailerSource.youtube;
  String? _previewKey;
  bool _openingTrailer = false;
  int _trailerGeneration = 0;

  void _invalidateTrailer() {
    ++_trailerGeneration;
    _openingTrailer = false;
  }
  Future<void> _openTrailer(Featured item) async {
    if (_openingTrailer || !_previewVisible || PlaybackIsolation.shared.episodeReserved) return;
    setState(() => _openingTrailer = true);
    final generation = ++_trailerGeneration;
    final identity = item.identity;
    bool current() => mounted && _previewVisible && !PlaybackIsolation.shared.episodeReserved && generation == _trailerGeneration &&
      widget.item.identity == identity;
    try {
      final asset = item.youtubeId == null
        ? await resolveDetailTrailer(title: item.title, featured: item,
            aniListId: item.trailerAniListId ?? item.anilistId,
            budget: widget.profile.previewResolveTimeout, current: current,
            cancelToken: CancelToken())
        : await TrailerResolver.youtube(id: item.youtubeId, malId: item.malId,
        budget: widget.profile.previewResolveTimeout,
        anilistId: item.trailerAniListId ?? item.anilistId,
        seasonNumber: item.trailerSeasonNumber, hasPrequel: item.trailerHasPrequel,
        recommendation: item.anilistId != null, stillCurrent: current,
        titles: item.artworkAliases.isEmpty ? [item.title] : item.artworkAliases,
        year: item.artworkYear, format: item.artworkFormat);
      if (!current()) return;
      if (asset == null) { _trailerError(); return; }
      _blockedUntilSelection = true;
      _manualPreview = false;
      _mediaController.suspend();
      if (Platform.isAndroid) await _music?.stop();
      if (!current()) return;
      final opened = await showTrailer(context, asset);
      if (!opened && current()) _trailerError();
    } catch (_) { if (current()) _trailerError(); }
    finally { if (mounted && generation == _trailerGeneration) setState(() => _openingTrailer = false); }
  }

  MusicController? _music;
  MusicPlaybackState? _musicState;

  MusicPlaybackState? get _activeMusic =>
      _music?.usesPlayback == true ? _music?.state : null;

  void _musicChanged() {
    final next = _activeMusic;
    if (!mounted || next == _musicState) return;
    final changedOwner = (next == null) != (_musicState == null);
    setState(() => _musicState = next);
    if (!changedOwner) return;
    if (next != null) _manualPreview = false;
    _previewKey = null;
    _syncPreview();
  }

  void _mediaChanged() {
    if (!mounted) return;
    setState(() {});
    _syncVisibilityWatchdog();
    _visibilityObserver.request();
    final callback = widget.onMediaState;
    final state = _mediaController.state;
    final key = _previewKey;
    if (callback != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && key == _previewKey && state == _mediaController.state) {
          widget.onMediaState?.call(state);
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_desktop) windowManager.addListener(this);
    _windowVisible = !_desktop;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(_refreshWindow()); });
    _foreground = _canCheckWindow(WidgetsBinding.instance.lifecycleState);
    _mediaController.addListener(_mediaChanged);
    PlaybackIsolation.shared.addListener(_episodeReservationChanged);
    VanguardGuard.shared.addListener(_compatibilityChanged);
    _entrance = AnimationController(vsync: this, duration: const Duration(milliseconds: 550), value: 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updatePalette();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observeHomeScroll();
    final music = MusicWorkspace.playerOf(context);
    if (!identical(music, _music)) {
      _music?.removeListener(_musicChanged);
      _music = music;
      _musicState = _activeMusic;
      _music?.addListener(_musicChanged);
    }
    _systemReduceMotion = MediaQuery.of(context).disableAnimations;
    final wasVisible = _visible;
    _routeVisible = (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.of(context);
    if (wasVisible && !_visible) {
      _invalidateTrailer(); _manualPreview = false; _heroVisible = false;
      _mediaController.setSurfaceVisible(false);
    } else if (!wasVisible && _visible) {
      _blockedUntilSelection = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _visible) _updatePalette();
      });
      if (_desktop) _windowVisible = false;
      unawaited(_refreshWindow());
    }
    _visibilityObserver.request();
    _syncVisibilityWatchdog();
    if (_reduceMotion) { _entrance.stop(); _entrance.value = 1; }
    _syncPreview();
    _resolveArtwork();
  }

  @override
  void didUpdateWidget(covariant FeaturedHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selectionChanged = oldWidget.item.identity != widget.item.identity ||
        oldWidget.item.adult != widget.item.adult ||
        oldWidget.item.youtubeId != widget.item.youtubeId ||
        oldWidget.item.malId != widget.item.malId ||
        oldWidget.item.trailerAniListId != widget.item.trailerAniListId ||
        oldWidget.item.trailerSeasonNumber != widget.item.trailerSeasonNumber ||
        oldWidget.item.trailerHasPrequel != widget.item.trailerHasPrequel ||
        oldWidget.item.artworkYear != widget.item.artworkYear ||
        oldWidget.item.artworkFormat != widget.item.artworkFormat;
    final previewChanged = selectionChanged || oldWidget.autoplay != widget.autoplay ||
        oldWidget.profile != widget.profile || oldWidget.youtubeAllowed != widget.youtubeAllowed ||
        oldWidget.previewSeconds != widget.previewSeconds || oldWidget.fullPreview != widget.fullPreview ||
        oldWidget.active != widget.active;
    if (previewChanged) {
      // Never resume an old title or stale permission after scrolling back.
      if (_scrollPaused) _mediaController.suspend();
      _previewKey = null;
      _manualPreview = false;
      _blockedUntilSelection = false;
      _invalidateTrailer();
    }
    if (oldWidget.item.identity != widget.item.identity && !_reduceMotion) {
      _entrance.forward(from: 0);
    }
    if (oldWidget.item.backdrop != widget.item.backdrop ||
        oldWidget.item.secondaryBackdrop != widget.item.secondaryBackdrop ||
        oldWidget.item.cover != widget.item.cover ||
        PublicCoverRequest.cacheKey(oldWidget.item.cover, oldWidget.item.coverHeaders) !=
            PublicCoverRequest.cacheKey(widget.item.cover, widget.item.coverHeaders)) {
      _imageIndex = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updatePalette();
      });
    }
    if (oldWidget.profile != widget.profile || oldWidget.active != widget.active || oldWidget.animations != widget.animations) {
      if (_reduceMotion) { _entrance.stop(); _entrance.value = 1; }
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && _visible) _updatePalette(); });
    }
    if (previewChanged) _syncPreview();
    _resolveArtwork();
    _visibilityObserver.request();
    _syncVisibilityWatchdog();
  }

  void _episodeReservationChanged() {
    if (PlaybackIsolation.shared.episodeReserved) {
      _invalidateTrailer();
      _manualPreview = false;
      _nativeVisible = false;
      _mediaController.setSurfaceVisible(false);
      _previewKey = null;
      _syncVisibilityWatchdog();
      return;
    }
    // The home route may become visible while the episode is still disposing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_visible || PlaybackIsolation.shared.episodeReserved) return;
      _syncPreview();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _compatibilityChanged() {
    if (!mounted) return;
    _previewKey = null;
    _manualPreview = false;
    _syncPreview();
    setState(() {});
  }

  void _syncPreview() {
    if (VanguardGuard.shared.protected || _musicState != null ||
        (Platform.isAndroid && (!widget.showPreviewActions || !_canEmbed))) {
      // Autoplay must not interrupt a song or race it for the playback lease.
      _mediaController.suspend();
      return;
    }
    // Scroll is reversible. A route change, a new episode, revoked permission
    // or an undersized window must still release the native session.
    if (_visible && _windowVisible && _geometryFits &&
        !PlaybackIsolation.shared.episodeReserved && widget.profile.autoplay &&
        widget.youtubeAllowed && (widget.autoplay || _manualPreview)) {
      if (_scrollPaused) return;
      // Keep the initial autoplay threshold. Once started, a partially
      // visible player stays usable, including after a user-initiated pause.
      if (!_autoplayInView && !_manualPreview && !_mediaController.hasStarted) {
        if (_mediaController.state.holdsCarousel) _mediaController.suspend();
        return;
      }
    }
    final enabled = !PlaybackIsolation.shared.episodeReserved && widget.profile.autoplay &&
        (_manualPreview || (widget.autoplay && !_systemReduceMotion && !_blockedUntilSelection)) &&
        _previewVisible && _geometryFits && !_scrollPaused;
    final key = '$enabled|${widget.profile.name}|${widget.item.identity}|${widget.item.youtubeId}|${widget.item.malId}|${widget.item.trailerAniListId}|${widget.item.trailerSeasonNumber}|${widget.item.trailerHasPrequel}|${widget.item.artworkYear}|${widget.item.artworkFormat}|${widget.youtubeAllowed}|${widget.previewSeconds}|${widget.fullPreview}';
    if (_previewKey == key && _mediaController.state != FeaturedMediaState.suspended) return;
    _previewKey = key;
    _nativeVisible = false;
    _mediaController.setSurfaceVisible(false);
    if (!_previewVisible || !_geometryFits || PlaybackIsolation.shared.episodeReserved) {
      _mediaController.suspend();
    } else {
      _mediaController.selectAnime(widget.item, enabled: enabled, profile: widget.profile,
        allowYouTube: _canEmbed && !widget.item.adult, limit: _previewLimit, fullPreview: widget.fullPreview, immediate: _manualPreview);
    }
  }

  static const _previewPermissionRequired = 'Los avances están desactivados.';

  String? _previewUnavailable(Featured item) {
    if (VanguardGuard.shared.protected) {
      return VanguardGuard.shared.state == VanguardState.unknown
          ? 'Avances en pausa. No se pudo consultar el estado de Vanguard.'
          : 'Avances en pausa. Se detectó el servicio o el controlador de Vanguard.';
    }
    if (!widget.profile.autoplay) return 'El perfil de rendimiento desactiva los avances.';
    if (PlaybackIsolation.shared.episodeReserved) return 'Hay otra reproducción activa.';
    if (!_visible) return 'El avance no está en la pantalla activa.';
    if (!_windowVisible) return 'Activa la ventana de Sameeri para reproducir.';
    if (_scrollPaused || !_heroVisible) return 'El reproductor está fuera de la vista.';
    if (!_geometryFits) return 'Amplía la ventana para reproducir el avance.';
    if (!_allowsTrailerLookup(item)) return _previewPermissionRequired;
    if (!_hasYouTube(item)) return 'No hay una fuente de avance disponible.';
    if (!widget.youtubeAllowed) return _previewPermissionRequired;
    if (PreviewRecovery.shared.safeMode) return 'YouTube está pausado durante esta sesión en modo seguro.';
    if (!embeddedYouTubeAvailable) return 'Esta compilación no admite YouTube integrado.';
    return null;
  }

  String? get _previewFailure {
    final reason = _mediaController.error?.reason;
    if (reason == null) return null;
    return switch (reason) {
      PreviewFailureReason.embeddingDenied => 'YouTube no permite reproducir este avance dentro de la aplicación.',
      PreviewFailureReason.clientIdentity => 'YouTube no reconoció la identidad del reproductor.',
      PreviewFailureReason.nativeInfrastructure => 'No se pudo iniciar el reproductor integrado.',
      PreviewFailureReason.protocolError => 'El reproductor integrado envió una respuesta inválida.',
      PreviewFailureReason.graphics => 'El reproductor encontró un problema gráfico.',
      PreviewFailureReason.timeout => 'El avance tardó demasiado en cargar.',
      PreviewFailureReason.autoplayBlocked => 'YouTube bloqueó el inicio de la reproducción.',
      PreviewFailureReason.rateLimited => 'El proveedor limitó temporalmente las consultas.',
      PreviewFailureReason.circuitOpen => 'Reproducción suspendida temporalmente por fallos repetidos.',
      PreviewFailureReason.playerBusy => 'El reproductor está ocupado. Inténtalo de nuevo en un momento.',
      PreviewFailureReason.unsupported => 'La fuente no es compatible con el reproductor integrado.',
      PreviewFailureReason.invalidReference => 'El enlace del avance no es válido.',
      PreviewFailureReason.unavailableReference => 'YouTube ya no tiene disponible este avance.',
      PreviewFailureReason.unavailable => 'No se encontró un avance disponible.',
      _ => 'No se pudo reproducir el avance.',
    };
  }

  void _manualPlay() {
    final blocked = _previewUnavailable(widget.item) != null;
    PreviewDiagnostics.trace(PreviewTraceStage.manualRequested, blocked: blocked,
      visible: _previewVisible, focused: _windowVisible, active: _visible);
    if (blocked) return;
    _manualPreview = true;
    _blockedUntilSelection = false;
    _previewKey = null;
    if (_musicState != null) {
      // _musicChanged synchronizes this same selection after queuing release.
      _music!.pauseForPreview();
      return;
    }
    _syncPreview();
  }

  void _openDetails() {
    _blockedUntilSelection = true;
    _manualPreview = false;
    _invalidateTrailer();
    _mediaController.setSurfaceVisible(false);
    _mediaController.suspend();
    widget.onView?.call();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() => _foreground = _canCheckWindow(state));
    // Desktop inactive also occurs while focus moves into the embedded
    // WebView. Native blur/minimize still suspend immediately; verify focus
    // instead of destroying a valid player on this transient Flutter event.
    if (!_foreground) _windowUnavailable();
    if (_foreground) unawaited(_refreshWindow());
    if (_reduceMotion) { _entrance.stop(); _entrance.value = 1; }
    _syncPreview();
    _resolveArtwork();
  }

  @override
  void dispose() {
    ++_artworkGeneration;
    _synopsisToken?.cancel('Featured title disposed');
    ++_windowEpoch;
    _visibilityObserver.dispose();
    _homeScroll?.removeListener(_scheduleScrollCheck);
    if (_desktop) windowManager.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    PlaybackIsolation.shared.removeListener(_episodeReservationChanged);
    VanguardGuard.shared.removeListener(_compatibilityChanged);
    _music?.removeListener(_musicChanged);
    _mediaController.removeListener(_mediaChanged);
    if (widget.mediaController == null) {
      _mediaController.dispose();
    } else {
      _mediaController.suspend();
      _mediaController.setScrollPaused(false);
    }
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    return KeyedSubtree(key: _heroBounds, child: Obx(() {
      final c = _pc.current;
      return LayoutBuilder(builder: (context, constraints) {
        final compact = constraints.maxWidth < 650;
        final scale = (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(1.0, 3.0).toDouble();
        final viewportHeight = MediaQuery.sizeOf(context).height;
        final heroHeight = constraints.constrainHeight(
          featuredHeroHeight(constraints.maxWidth, viewportHeight, scale),
        );
        final layoutSize = Size(constraints.maxWidth, heroHeight);
        if (_visibilityLayoutSize != layoutSize) {
          _visibilityLayoutSize = layoutSize;
          _visibilityObserver.request();
        }
        final geometry = YouTubePreviewGeometry.calculate(
          constraints.maxWidth, math.min(heroHeight, viewportHeight),
        );
        final bounds = Platform.isAndroid
            ? mobilePreviewBounds(layoutSize, viewportHeight)
            : geometry.fits ? geometry.playerBounds(layoutSize) : null;
        if (_playerBounds != bounds) {
          _playerBounds = bounds;
          _visibilityObserver.request();
        }
        // Keep the native widget mounted and clipped by the scroll viewport.
        final youtube = _visible && _windowVisible && _youtubeSurface && bounds != null
            ? _mediaController.surface : null;
        final backdrop = AnimatedContainer(
          duration: _reduceMotion ? Duration.zero : const Duration(milliseconds: 550),
          padding: const EdgeInsets.all(1.4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(colors: [
              c.accent.withOpacity(.30), Colors.white.withOpacity(.12),
              c.accentAlt.withOpacity(.18),
            ]),
            boxShadow: [BoxShadow(color: c.accent.withOpacity(.22),
                blurRadius: 24, spreadRadius: -8)],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18.6),
            child: Stack(fit: StackFit.expand, children: [
              AnimatedContainer(duration: _reduceMotion ? Duration.zero : const Duration(milliseconds: 550), color: c.background),
              Align(
                alignment: Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: 1, heightFactor: 1,
                  child: FadeTransition(opacity: Tween<double>(begin: .2, end: 1).animate(_entrance), child: _media()),
                ),
              ),
              AnimatedContainer(duration: _reduceMotion ? Duration.zero : const Duration(milliseconds: 550), decoration: BoxDecoration(gradient: LinearGradient(
                colors: [c.background.withOpacity(.98), c.background.withOpacity(.83),
                  c.background.withOpacity(.28), c.background.withOpacity(compact ? .30 : .03)],
                stops: const [0, .32, .65, 1],
              ))),
              AnimatedContainer(duration: _reduceMotion ? Duration.zero : const Duration(milliseconds: 550), decoration: BoxDecoration(gradient: LinearGradient(
                begin: Alignment.topCenter, end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.transparent, c.background.withOpacity(.94)],
                stops: const [0, .48, 1],
              ))),
              if (_imageIndex < _images.length &&
                  _images[_imageIndex].poster && !compact && constraints.maxWidth >= 900 && scale <= 1.3)
                Positioned(right: 46, top: 42, bottom: 42,
                  width: (constraints.maxWidth * .23).clamp(130.0, 280.0).toDouble(),
                  child: HeroArtwork(provider: _provider(_images[_imageIndex].source),
                    cover: false, alignment: Alignment.center, onFailure: () {})),
            ]),
          ),
        );
        final info = _info(c, it, youtube != null && geometry.fits ? !geometry.sideBySide : compact);
        if (Platform.isAndroid && youtube != null && bounds != null) {
          return MobileTrailerCard(height: heroHeight, bounds: bounds,
            title: it.title, accent: c.accent, onView: _openDetails,
            onClose: _mediaController.skip,
            player: KeyedSubtree(key: _youtubeBounds, child: youtube));
        }
        return YouTubePreviewLayout(
          height: heroHeight,
          geometry: geometry,
          backdrop: backdrop,
          surface: youtube == null ? null : KeyedSubtree(key: _youtubeBounds, child: youtube),
          information: info,
          onClose: _mediaController.skip,
          fallback: Stack(fit: StackFit.expand, children: [
            Padding(
              padding: Platform.isAndroid && compact ? const EdgeInsets.fromLTRB(16, 12, 16, 14)
                  : EdgeInsets.fromLTRB(compact ? 18 : 48, 24, compact ? 18 : constraints.maxWidth * .36, 36),
              child: FadeTransition(opacity: _entrance, child: info),
            ),
          ]),
        );
      });
    }));
  }

  Widget _media() {
    final images = _images;
    final current = _imageIndex < images.length ? images[_imageIndex] : null;
    final identity = widget.item.identity;
    final imageIndex = _imageIndex;
    final image = current == null ? const SizedBox.expand() : HeroArtwork(
      key: ValueKey(identity), gapless: true,
      provider: _provider(current.source),
      onDecoded: !_visible ? null : (frame) {
        if (!mounted || !_visible || identity != widget.item.identity ||
            imageIndex != _imageIndex || imageIndex >= _images.length ||
            _images[imageIndex].source != current.source) return;
        _updatePalette();
        final cacheOnly = VanguardGuard.shared.protected ||
            widget.profile == HomePerformanceProfile.economy;
        unawaited(_pc.sampleFeatured(identity, _imageKey(current.source),
            cacheOnly ? null : frame, aspect: _visibilityLayoutSize?.aspectRatio ?? 2));
      },
      alignment: current.poster ? Alignment.center : Alignment.centerRight,
      onFailure: () {
        if (!mounted || identity != widget.item.identity || imageIndex != _imageIndex ||
            imageIndex >= _images.length || _images[imageIndex].source != current.source) return;
        setState(() => _imageIndex++);
        _updatePalette();
      },
    );
    return Stack(fit: StackFit.expand, children: [
      if (current != null)
        ClipRect(child: ImageFiltered(
          enabled: current.poster && widget.profile.animations,
          imageFilter: ImageFilter.blur(sigmaX: 9, sigmaY: 9), child: image)),
    ]);
  }

  Widget _info(SameeriPalette c, Featured it, bool compact) => Align(
    alignment: Alignment.bottomLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 620),
      child: SingleChildScrollView(
        primary: false,
        child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (Platform.isAndroid && widget.showPreviewActions && _hasYouTube(it))
            Row(children: [
              Expanded(child: Align(alignment: Alignment.centerLeft, child: _chip(c, it.reason))),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                tooltip: 'Ver tráiler',
                onPressed: _openingTrailer ? null : () => _openTrailer(it),
                icon: _openingTrailer
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.ondemand_video_rounded),
              ),
            ])
          else
            _chip(c, it.reason),
          const SizedBox(height: 16),
          _title(it, compact),
          const SizedBox(height: 14),
          Wrap(spacing: 14, runSpacing: 5, children: [
            if (it.match != null)
              Tooltip(
                message: 'Posición relativa de afinidad entre las recomendaciones actuales; no es una probabilidad.',
                child: Text('Percentil ${it.match} de afinidad', style: TextStyle(
                  color: c.accentAlt, fontSize: 14, fontWeight: FontWeight.w700)),
              ),
            for (final m in it.meta)
              Text(m, style: const TextStyle(color: Colors.white70, fontSize: 14)),
          ]),
          const SizedBox(height: 12),
          Text(_displayOverview(it), maxLines: Platform.isAndroid && compact ? 2 : compact ? 3 : 4, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 15, height: 1.5)),
          SizedBox(height: Platform.isAndroid && compact ? 10 : 20),
          Wrap(spacing: 14, runSpacing: 8, children: [
            _primary(c),
            if (widget.onFavorite != null || widget.isFavorite) _secondary(),
            if (!Platform.isAndroid && widget.showPreviewActions && !_mediaController.state.holdsCarousel)
              Tooltip(
                message: _previewUnavailable(it) ?? 'Reproducir dentro de Sameeri',
                child: TextButton.icon(
                  onPressed: _previewUnavailable(it) == null ? _manualPlay : null,
                  icon: const Icon(Icons.play_circle_outline),
                  label: Text(_musicState == MusicPlaybackState.playing ||
                      _musicState == MusicPlaybackState.loading
                      ? 'Pausar música y ver avance' : 'Reproducir avance'),
                ),
              ),
            if (!Platform.isAndroid && widget.showPreviewActions && _hasYouTube(it))
              YouTubePreviewView(opening: _openingTrailer,
                onOpen: () => _openTrailer(it)),
          ]),
          if (!Platform.isAndroid && widget.showPreviewActions && !_mediaController.state.holdsCarousel)
            _previewStatus(it),

        ]),
      ),
    ),
  );

  Widget _previewStatus(Featured item) {
    final message = _previewFailure ?? _previewUnavailable(item) ??
        (_musicState != null ? 'Puedes retomar la canción desde donde la dejaste.' : null);
    if (message == null) return const SizedBox.shrink();
    final description = Text(message,
      style: const TextStyle(color: Colors.white70, fontSize: 12));
    if (message != _previewPermissionRequired) return description;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      children: [
        description,
        TextButton(
          onPressed: () {
            Get.find<MainController>().changeTab(Platform.isAndroid ? 3 : 4);
            if (!Platform.isAndroid) router.go('/settings');
          },
          child: const Text('Ajustes'),
        ),
      ],
    );
  }

  bool _allowsTrailerLookup(Featured item) =>
      item.anilistId != null ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled;

  bool _hasYouTube(Featured it) => !it.adult && _allowsTrailerLookup(it) &&
      (it.youtubeId != null || it.malId != null || it.anilistId != null ||
          it.title.trim().isNotEmpty);

  Widget _title(Featured item, bool compact) {
    final text = Text(item.title, maxLines: Platform.isAndroid ? 2 : 3, overflow: TextOverflow.ellipsis,
      style: TextStyle(color: Colors.white, fontSize: Platform.isAndroid ? 27 : compact ? 34 : 52,
        height: 1.04, fontWeight: FontWeight.w800, letterSpacing: -1));
    final logo = Uri.tryParse(item.titleLogo ?? _tmdb.logo ?? '');
    if (logo == null || logo.scheme != 'https' || logo.host.isEmpty) return text;
    return Semantics(label: item.title, image: true, child: Image.network(
      logo.toString(), cacheWidth: 500, height: Platform.isAndroid ? 58 : compact ? 70 : 110, fit: BoxFit.contain,
      alignment: Alignment.centerLeft,
      frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : text,
      errorBuilder: (_, __, ___) => text));
  }

  void _trailerError() {
    showPlatformSnackbar(
      context: context,
      title: 'Tráiler',
      content: 'No se pudo abrir el tráiler.',
      severity: fluent.InfoBarSeverity.error,
    );
  }

  Widget _chip(SameeriPalette c, String text) => ClipRRect(
    borderRadius: BorderRadius.circular(20),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: widget.profile.animations ? 12 : 0, sigmaY: widget.profile.animations ? 12 : 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(.07),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withOpacity(.18)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.auto_awesome, size: 15, color: c.accent),
          const SizedBox(width: 8),
          Flexible(child: Text(text, maxLines: Platform.isAndroid ? 2 : null, overflow: TextOverflow.ellipsis, style: const TextStyle(
            color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600))),
        ]),
      ),
    ),
  );

  Widget _primary(SameeriPalette c) => _action(
    onTap: widget.onView == null ? null : _openDetails, radius: 26,
    child: Container(
      constraints: const BoxConstraints(minHeight: 52), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(colors: [c.accent, c.accentSoft]),
        boxShadow: [BoxShadow(color: c.accent.withOpacity(.5),
          blurRadius: 24, offset: const Offset(0, 6))],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.play_arrow_rounded, size: 30, color: c.onAccent),
        const SizedBox(width: 10),
        Flexible(child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('EXPLORAR', style: TextStyle(color: c.onAccent, fontSize: 10,
            fontWeight: FontWeight.w700, letterSpacing: .8)),
          Text('Ver', style: TextStyle(color: c.onAccent, fontSize: 18,
            fontWeight: FontWeight.w800, height: 1.1)),
        ])),
      ]),
    ),
  );

  Widget _secondary() => _action(
    onTap: widget.onFavorite, radius: 26,
    child: Container(
      constraints: const BoxConstraints(minHeight: 52), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(.08),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: Colors.white.withOpacity(.22)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(widget.isFavorite ? Icons.check : Icons.add, size: 22, color: Colors.white),
        const SizedBox(width: 8),
        Flexible(child: Text(widget.isFavorite ? 'En mi lista' : 'Mi lista',
          style: const TextStyle(color: Colors.white, fontSize: 16,
            fontWeight: FontWeight.w700))),
      ]),
    ),
  );

  Widget _action({required Widget child, required double radius, VoidCallback? onTap}) =>
    Opacity(
      opacity: onTap == null ? .45 : 1,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(radius),
          child: child),
      ),
    );

}
