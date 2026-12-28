import 'package:jiruhub/services/accounts/appearance.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/stored_artwork_headers.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/pages/search/discover_effects.dart';
import 'package:jiruhub/views/pages/search/discover_grid_layout.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'package:jiruhub/views/pages/search/discover_motion.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'package:jiruhub/views/widgets/home/home_scroll_cache.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

/// One bounded palette cache for the home screen; no change to the Hero's
/// global palette. Stored local screenshots are explicitly opted into.
class HomePosterScope extends StatefulWidget {
  const HomePosterScope({super.key, required this.profile, required this.animations,
    required this.child});
  final HomePerformanceProfile profile;
  final bool animations;
  final Widget child;
  /// Dialog routes have a separate inherited-widget tree; carry the current
  /// profile into the dialog without sharing a palette worker with Home.
  static Widget dialog(BuildContext context, Widget child) {
    final scope = DiscoverEffectsScope.maybeOf(context);
    return HomePosterScope(profile: HomePerformanceProfile.parse(scope?.effects.name),
      animations: scope?.animations ?? true, child:child);
  }
  @override
  State<HomePosterScope> createState() => _HomePosterScopeState();
}

class _HomePosterScopeState extends State<HomePosterScope> with WidgetsBindingObserver {
  final _cache = DiscoverPaletteCache(capacity:0,maxPending:0,shareArtwork:true);
  bool _foreground = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (!mounted || active == _foreground) return;
    setState(() => _foreground = active);
    if (!active) _cache.configure(capacity:0,maxPending:0);
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cache.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final effects = DiscoverEffects.fromProfile(widget.profile);
    final active = _foreground && TickerMode.of(context);
    final sample = active && effects.dynamicLighting;
    _cache.configure(capacity:sample ? effects.paletteCapacity : 0,
      maxPending:sample ? effects.maxPendingPalettes : 0);
    return DiscoverEffectsScope(effects:effects,active:active,
      animations:widget.animations, child:_HomePaletteScope(
        cache:sample ? _cache : null,
        session:(effects,active),child:widget.child));
  }
}

class _HomePaletteScope extends InheritedWidget {
  const _HomePaletteScope({required this.cache,required this.session,required super.child});
  final DiscoverPaletteCache? cache;
  final Object session;
  @override
  bool updateShouldNotify(_HomePaletteScope oldWidget) =>
    oldWidget.cache != cache || oldWidget.session != session;
}

/// Local paths are accepted only for a stored library or history record, never
/// for a remote extension/catalog result. Public URLs still use Cover's
/// credential-free allowlist and the exact same thumbnail decoder as Discover.
File? storedArtworkFile(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final path = value.trim();
  final uri = Uri.tryParse(path);
  if (uri?.scheme == 'file') {
    try { return File.fromUri(uri!); } catch (_) { return null; }
  }
  if (path.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path)) return File(path);
  return null;
}

class HomeMediaPoster extends StatefulWidget {
  const HomeMediaPoster({super.key,required this.title,required this.onTap,
    this.cover,this.subtitle='',this.storedArtwork=false,this.progressLabel,
    this.progress,this.onRate,this.headers,this.sourcePackage,this.sourceUrl,
    this.headerStore, this.thumbnailFallback});
  /// Landscape artwork only, sharing header resolution and the bounded decoder.
  final Widget? thumbnailFallback;
  final String title,subtitle;
  final String? cover,progressLabel;
  final String? sourcePackage,sourceUrl;
  final Map<String,String>? headers;
  final StoredArtworkHeaders? headerStore;
  final bool storedArtwork;
  final double? progress;
  final VoidCallback onTap;
  final VoidCallback? onRate;
  @override
  State<HomeMediaPoster> createState() => _HomeMediaPosterState();
}

class _HomeMediaPosterState extends State<HomeMediaPoster> {
  Map<String,String>? _storedHeaders;
  bool _headersReady = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _restoreHeaders();
  }

  @override
  void didUpdateWidget(covariant HomeMediaPoster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.sourcePackage,oldWidget.sourceUrl,oldWidget.cover,oldWidget.headers) !=
        (widget.sourcePackage,widget.sourceUrl,widget.cover,widget.headers) ||
        oldWidget.headerStore != widget.headerStore) {
      _restoreHeaders();
    }
  }

  void _restoreHeaders() {
    final generation = ++_generation;
    _storedHeaders = null;
    _headersReady = true;
    final package = widget.sourcePackage, url = widget.sourceUrl, image = widget.cover;
    if (widget.headers != null || package == null || url == null || image == null ||
        storedArtworkFile(image) != null) {
      return;
    }
    // Resolve the existing local record before starting HTTP. Otherwise the
    // same poster first sends an anonymous request, then a second with Referer.
    _headersReady = false;
    (widget.headerStore ?? StoredArtworkHeaders.shared)
      .headersFor(package:package,url:url,image:image)
      .then((headers) {
        if (mounted && generation == _generation) {
          setState(() {
            _storedHeaders = headers;
            _headersReady = true;
          });
        }
      });
  }

  @override
  Widget build(BuildContext context) {
    final fallback = widget.thumbnailFallback;
    if (fallback != null) {
      final image = widget.cover;
      if (!_headersReady || image == null || image.trim().isEmpty) return fallback;
      final file = widget.storedArtwork ? storedArtworkFile(image) : null;
      final uri = Uri.tryParse(image);
      if (file == null && (uri == null || uri.host.isEmpty ||
          (uri.scheme != 'https' && uri.scheme != 'http'))) return fallback;
      return DiscoverThumbnail(url: image, localFile: file,
        headers: widget.headers ?? _storedHeaders, errorFallback: fallback);
    }
    final scope = context.dependOnInheritedWidgetOfExactType<_HomePaletteScope>();
    return MediaPoster(title:widget.title,subtitle:widget.subtitle,
      detailTarget: widget.sourcePackage != null && widget.sourceUrl != null
          ? (widget.sourcePackage!, widget.sourceUrl!) : null,
      cover:_headersReady ? widget.cover : null,
      headers:widget.headers ?? _storedHeaders,
      localArtwork:widget.storedArtwork ? storedArtworkFile(widget.cover) : null,
      paletteCache:scope?.cache,lightingSession:scope?.session,
      progressLabel:widget.progressLabel,progress:widget.progress,
      onRate:widget.onRate,onTap:widget.onTap);
  }
}

/// Shared horizontal layout; keeps the same 1.54 poster proportions as
/// Discover, with a bounded lazy list. No per-item TextPainter measurements.
class HomePosterRail extends StatelessWidget {
  const HomePosterRail({super.key,required this.itemCount,required this.itemBuilder,
    this.controller,this.progress=false,this.navigation=false});
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ScrollController? controller;
  final bool progress,navigation;

  void _move(BuildContext context,int direction) {
    final scroll = controller;
    if (scroll == null || !scroll.hasClients || !scroll.position.hasContentDimensions) return;
    final pos = scroll.position;
    final target = (pos.pixels + direction * pos.viewportDimension * .85)
      .clamp(0.0,pos.maxScrollExtent).toDouble();
    if (DiscoverMotion.enabled(context)) {
      scroll.animateTo(target,duration:const Duration(milliseconds:240),curve:Curves.easeOut);
    } else { scroll.jumpTo(target); }
  }

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) return const SizedBox.shrink();
    return LayoutBuilder(builder:(context,constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final layout = DiscoverGridLayout.resolve(constraints.maxWidth,preferredColumns: CatalogDensity.of(context), textScaler:scaler);
      final width = layout.cardWidth.clamp(108.0,220.0).toDouble();
      final height = width * DiscoverGridLayout.posterRatio +
        (scaler.scale(14)-14).clamp(0.0,40.0).toDouble()*3 +
        (progress ? 20 + (scaler.scale(12)-12).clamp(0.0,36.0).toDouble()*2 : 0);
      final gap = layout.horizontalGap;
      final overflow = itemCount*(width+gap)-gap+16 > constraints.maxWidth;
      return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if (navigation && controller != null && overflow)
          Row(mainAxisAlignment:MainAxisAlignment.end,children:[
            IconButton(tooltip:'Ver anteriores',onPressed:()=>_move(context,-1),
              icon:const Icon(Icons.chevron_left)),
            IconButton(tooltip:'Ver más',onPressed:()=>_move(context,1),
              icon:const Icon(Icons.chevron_right)),
          ]),
        HomeScrollCache.rail(
          context, Size(constraints.maxWidth, height+16),
          SizedBox(height:height+16,child:ListView.separated(
            controller:controller,scrollDirection:Axis.horizontal,
            padding:const EdgeInsets.fromLTRB(8,8,8,8),
            cacheExtent:DiscoverEffectsScope.maybeOf(context)?.effects.cacheExtent ?? 220,
            addAutomaticKeepAlives:false,itemCount:itemCount,
            separatorBuilder:(_,__)=>SizedBox(width:gap),
            itemBuilder:(context,index)=>SizedBox(width:width,child:itemBuilder(context,index)),
          )),
        ),
      ]);
    });
  }
}
