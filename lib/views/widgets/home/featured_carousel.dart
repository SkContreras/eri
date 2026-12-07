import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/controllers/featured_carousel_controller.dart';
import 'featured_hero.dart';
import 'package:jiruhub/models/home_performance_profile.dart';

class FeaturedCarousel extends StatefulWidget {
  const FeaturedCarousel({super.key, required this.items,
    required this.onView, required this.autoplay,
    this.profile = HomePerformanceProfile.balanced});
  final List<Featured> items;
  final ValueChanged<String> onView;
  final bool autoplay;
  final HomePerformanceProfile profile;

  @override
  State<FeaturedCarousel> createState() => _FeaturedCarouselState();
}

class _FeaturedCarouselState extends State<FeaturedCarousel>
    with WidgetsBindingObserver {
  late FeaturedCarouselController _controller;
  bool _routeVisible = true;

  @override
  void initState() {
    super.initState();
    _controller = FeaturedCarouselController(widget.items.length);
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.active) return;
      _preload();
    });
  }

  bool _preloading = false;
  String? _lastPreload;
  Future<void> _preload() async {
    if (widget.items.length < 2 || widget.profile.preloadCount == 0 || _preloading || !_controller.active) return;
    final next = widget.items[(_controller.index + 1) % widget.items.length];
    final source = next.backdrop.isNotEmpty ? next.backdrop : next.cover;
    final uri = Uri.tryParse(source ?? '');
    if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
      final key = '${widget.profile.name}|$source';
      if (_lastPreload == key) return;
      _lastPreload = key;
      _preloading = true;
      try {
        await precacheImage(ResizeImage(NetworkImage(source!), width: widget.profile.imageWidth, allowUpscaling: false),
          context, onError: (_, __) { _lastPreload = null; });
      } finally { _preloading = false; }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = (ModalRoute.of(context)?.isCurrent ?? true) && TickerMode.of(context);
    _controller.setActive(_routeVisible &&
        (WidgetsBinding.instance.lifecycleState == null ||
         WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.active) _preload();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _controller.setActive(_routeVisible && state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final item = widget.items[_controller.index];
    return Focus(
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
          FeaturedHero(
            key: const ValueKey('featured-hero'),
            item: item,
            profile: widget.profile,
            active: _controller.active,
            autoplay: widget.autoplay && _controller.active,
            onView: () => widget.onView(item.title),
          ),
          if (widget.items.length > 1)
            Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
              IconButton(tooltip: 'Anterior', onPressed: _controller.previous,
                icon: const Icon(Icons.chevron_left)),
              for (var i = 0; i < widget.items.length; i++)
                IconButton(
                  tooltip: 'Destacado ${i + 1}',
                  onPressed: () => _controller.select(i),
                  icon: Icon(i == _controller.index
                    ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    size: 16),
                ),
              IconButton(tooltip: 'Siguiente', onPressed: _controller.next,
                icon: const Icon(Icons.chevron_right)),
              Text('${_controller.index + 1} / ${widget.items.length}'),
            ]),
        ]),
      ),
    );
  }
}
