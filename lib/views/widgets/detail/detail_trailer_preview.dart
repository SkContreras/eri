import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_recovery.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/services/media/preview_circuit_breaker.dart';
import 'package:jiruhub/views/widgets/home/preview_visibility.dart';
import 'package:jiruhub/views/widgets/home/preview_visibility_observer.dart';

/// A single preview per visible release. The native player owns the
/// entire rectangle. No Flutter controls or labels are painted over it.
class DetailTrailerPreview extends StatefulWidget {
  const DetailTrailerPreview({super.key, required this.scroll, required this.profile,
      required this.resolve, required this.allowed, this.controller});
  final ScrollController scroll;
  final HomePerformanceProfile profile;
  final bool Function() allowed;
  final Future<TrailerAsset?> Function(CancelToken token, bool Function() current) resolve;
  final FeaturedMediaController? controller;

  @override
  State<DetailTrailerPreview> createState() => _DetailTrailerPreviewState();
}

class _DetailTrailerPreviewState extends State<DetailTrailerPreview> with WidgetsBindingObserver {
  late final _player = widget.controller ?? FeaturedMediaController();
  late final _visibility = PreviewVisibilityObserver(_check);
  final _bounds = GlobalKey();
  Timer? _delay;
  CancelToken? _request;
  bool _attempted = false;
  bool _active = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.scroll.addListener(_visibility.request);
    _player.addListener(_visibility.request);
    VanguardGuard.shared.addListener(_check);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        !MediaQuery.disableAnimationsOf(context);
    _visibility.request();
  }

  @override
  void didUpdateWidget(covariant DetailTrailerPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scroll != widget.scroll) {
      oldWidget.scroll.removeListener(_visibility.request);
      widget.scroll.addListener(_visibility.request);
    }
    _visibility.request();
  }

  bool get _eligible {
    final state = WidgetsBinding.instance.lifecycleState;
    return mounted && _active && (state == null || state == AppLifecycleState.resumed) &&
        widget.profile.autoplay && widget.allowed() &&
        !VanguardGuard.shared.protected && !PreviewRecovery.shared.safeMode &&
        PreviewCircuitBreaker.shared.allows(TrailerSource.youtube) &&
        !PlaybackIsolation.shared.episodeReserved &&
        PreviewVisibility.check(_bounds.currentContext, youtube: true);
  }

  void _stop() {
    _delay?.cancel();
    _delay = null;
    _request?.cancel('Preview hidden');
    _request = null;
    _visible = false;
    _player.setSurfaceVisible(false);
    if (_player.state.holdsCarousel) _player.suspend();
    _visibility.watchNativeSurface(false);
  }

  void _check() {
    if (!mounted) return;
    if (!_eligible) {
      _stop();
      return;
    }
    _visible = true;
    if (!_attempted && _delay == null) {
      _delay = Timer(widget.profile.previewDelay, _start);
    }
    final surface = _player.surface != null;
    _player.setSurfaceVisible(surface);
    _visibility.watchNativeSurface(surface);
  }

  Future<void> _start() async {
    _delay = null;
    if (!_visible || !_eligible || _attempted) return;
    _attempted = true;
    final token = _request = CancelToken();
    bool current() => !token.isCancelled && _visible && _eligible;
    try {
      final asset = await widget.resolve(token, current);
      if (asset != null && current()) {
        _player.select(asset, enabled: true, profile: widget.profile, immediate: true);
      }
    } catch (_) {
      // Leave the artwork and the explicit Watch trailer action available.
    } finally {
      if (identical(token, _request)) _request = null;
    }
  }

  @override
  void didChangeMetrics() => _visibility.request();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _stop();
    _visibility.request();
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_visibility.request);
    WidgetsBinding.instance.removeObserver(this);
    VanguardGuard.shared.removeListener(_check);
    _player.removeListener(_visibility.request);
    _visibility.dispose();
    _stop();
    if (widget.controller == null) _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
    key: _bounds,
    aspectRatio: 16 / 9,
    child: ListenableBuilder(
      listenable: _player,
      builder: (_, _) => _player.surface ?? const SizedBox.expand(),
    ),
  );
}
