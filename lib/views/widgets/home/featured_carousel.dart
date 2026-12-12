import 'dart:io';
import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/image_disk_cache.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/controllers/featured_carousel_controller.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'featured_feedback_controls.dart';
import 'featured_hero.dart';
import 'package:jiruhub/models/home_performance_profile.dart';

class FeaturedCarousel extends StatefulWidget {
  const FeaturedCarousel({super.key, required this.items,
    required this.onView, required this.autoplay,
    this.profile = HomePerformanceProfile.balanced, this.rotation = true,
    this.interval = const Duration(seconds: 12), this.animations = true,
    this.youtubeAllowed = false, this.previewSeconds = 0, this.fullPreview = false, this.onFeedback,
    this.onRefresh, this.refreshing = false,
    this.initialIndex = 0, this.onSelectionChanged, this.onManualSkip, this.tmdbArtwork = false});
  final List<Featured> items;
  final ValueChanged<Featured> onView;
  final bool autoplay, rotation, animations;
  final Duration interval;
  final bool youtubeAllowed;
  final bool fullPreview;
  final int previewSeconds;
  final int initialIndex;
  final bool tmdbArtwork;
  final ValueChanged<Featured>? onSelectionChanged, onManualSkip;
  final void Function(Featured, String)? onFeedback;
  final VoidCallback? onRefresh;
  final bool refreshing;
  final HomePerformanceProfile profile;

  @override
  State<FeaturedCarousel> createState() => _FeaturedCarouselState();
}

class _FeaturedCarouselState extends State<FeaturedCarousel>
    with WidgetsBindingObserver {
  late FeaturedCarouselController _controller;
  final _mediaController = FeaturedMediaController();
  bool _routeVisible = true;
  int _lastGeneration = 0;

  @override
  void initState() {
    super.initState();
    _controller = FeaturedCarouselController.forItems(widget.items, rotation: widget.rotation, interval: widget.interval, initialIndex: widget.initialIndex);
    WidgetsBinding.instance.addObserver(this);
    _controller.beforeSelectionChange = _mediaController.suspend;
    _controller.mediaWatchdog = widget.fullPreview ? null : widget.profile.previewWatchdog;
    _controller.onManualSkip = (item) => widget.onManualSkip?.call(item);
    _controller.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    if (_lastGeneration != _controller.generation) {
      _lastGeneration = _controller.generation;
      final item = _controller.current;
      if (item != null) widget.onSelectionChanged?.call(item);
    }
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.active) return;
      _preload();
    });
  }

  bool _preloading = false;
  String? _lastPreload;
  Future<void> _preload() async {
    if (widget.items.length < 2 || widget.profile.preloadCount == 0 || _preloading || !_controller.active || _controller.scrollPaused) return;
    final next = _controller.items[(_controller.index + 1) % _controller.count];
    final source = next.backdrop.isNotEmpty ? next.backdrop : next.cover;
    final uri = Uri.tryParse(source ?? '');
    if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
      final headers = PublicCoverRequest.headers(source,
        source == next.cover ? next.coverHeaders : null);
      final requestKey = PublicCoverRequest.cacheKey(source, headers);
      final key = '${widget.profile.name}|$requestKey';
      if (_lastPreload == key) return;
      _lastPreload = key;
      _preloading = true;
      final generation = _controller.generation;
      final profile = widget.profile;
      try {
        await precacheImage(ResizeImage(ExtendedNetworkImageProvider(source!,
          headers: headers, cache: true, cacheKey: ImageDiskCache.requested(requestKey)),
          width: widget.profile.imageWidth, allowUpscaling: false),
          context, onError: (_, __) { _lastPreload = null; });
      } finally {
        _preloading = false;
        if (mounted && _controller.active &&
            (generation != _controller.generation || profile != widget.profile)) {
          _preload();
        }
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.of(context);
    _syncActive(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.active) _preload();
    });
  }

  void _syncActive(AppLifecycleState? state) {
    final resumed=state==null||state==AppLifecycleState.resumed;
    final transientDesktopFocus=_routeVisible&&state==AppLifecycleState.inactive&&
        (Platform.isLinux||Platform.isWindows||Platform.isMacOS);
    // Keep rotation paused while inactive, but let the Hero's trusted
    // native window visibility check decide whether the player must stop.
    _controller.setActive(_routeVisible&&resumed,suspendPreview:!transientDesktopFocus);
    if(_controller.active){
      _controller.setMediaBusy(_controller.generation,_mediaController.state.holdsCarousel);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncActive(state);

  @override
  void didUpdateWidget(covariant FeaturedCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items) {
      _controller.updateItems(widget.items);
      _lastGeneration = _controller.generation;
    }
    _controller.mediaWatchdog = widget.fullPreview ? null : widget.profile.previewWatchdog;
    _controller.configure(rotation: widget.rotation, interval: widget.interval);
    if (oldWidget.profile != widget.profile) {
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _preload(); });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_changed);
    _controller.dispose();
    _mediaController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final item = _controller.current!;
    final selection = _controller.generation;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _controller.previous();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          _controller.next();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        onEnter: (_) => _controller.hover(true),
        onExit: (_) => _controller.hover(false),
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          if (widget.items.length > 1)
            SizedBox(width: 36, child: IconButton(
              padding: EdgeInsets.zero, tooltip: 'Anterior',
              onPressed: _controller.previous, icon: const Icon(Icons.chevron_left))),
          Expanded(key: const ValueKey('carousel-hero'), child: FeaturedHero(
            key: const ValueKey('featured-hero'),
            item: item,
            mediaController: _mediaController,
            tmdbArtwork: widget.tmdbArtwork,
            profile: widget.profile,
            animations: widget.animations,
            youtubeAllowed: widget.youtubeAllowed, previewSeconds: widget.previewSeconds, fullPreview: widget.fullPreview,
            autoplay: widget.autoplay,
            onView: () => widget.onView(item),
            onScrollPauseChanged: _controller.setScrollPaused,
            onMediaState: (state) => _controller.setMediaBusy(selection,
              state.holdsCarousel),
          )),
          if (widget.items.length > 1)
            SizedBox(width: 36, child: IconButton(
              padding: EdgeInsets.zero, tooltip: 'Siguiente',
              onPressed: _controller.next, icon: const Icon(Icons.chevron_right))),
          ]),
          if (widget.onFeedback != null || widget.onRefresh != null)
            FeaturedFeedbackControls(
              onFeedback: widget.onFeedback == null
                  ? null : (action) => widget.onFeedback!(item, action),
              onRefresh: widget.onRefresh,
              refreshing: widget.refreshing,
            ),
          if (widget.items.length > 1)
            Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (var i = 0; i < widget.items.length; i++)
                IconButton(
                  tooltip: 'Destacado ${i + 1}',
                  onPressed: () => _controller.select(i),
                  icon: Icon(i == _controller.index
                    ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    size: 16),
                ),
              Text('${_controller.index + 1} / ${widget.items.length}'),
            ]),
        ]),
      ),
    );
  }
}
