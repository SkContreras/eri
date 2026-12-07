import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

class Featured {
  const Featured({
    required this.title, required this.overview, required this.meta,
    required this.backdrop, required this.reason, required this.match,
    this.previewUrl, this.youtubeId,
  });
  final String title, overview, reason, backdrop;
  final List<String> meta;
  final int? match;
  final String? previewUrl;
  final String? youtubeId;
}

class FeaturedHero extends StatefulWidget {
  const FeaturedHero({
    super.key, required this.item, this.onView, this.onFavorite,
    this.isFavorite = false,
  });
  final Featured item;
  final VoidCallback? onView, onFavorite;
  final bool isFavorite;

  @override
  State<FeaturedHero> createState() => _FeaturedHeroState();
}

class _FeaturedHeroState extends State<FeaturedHero> with SingleTickerProviderStateMixin {
  final _pc = Get.find<PaletteController>();
  late final AnimationController _zoom = AnimationController(vsync: this,
      duration: const Duration(seconds: 14))..repeat(reverse: true);
  Player? _player;
  VideoController? _video;
  Timer? _timer;
  StreamSubscription<int?>? _width;
  bool _videoReady = false, _playing = true, _muted = true;

  @override
  void initState() {
    super.initState();
    final backdrop = widget.item.backdrop;
    if (backdrop.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pc.updateFrom(NetworkImage(backdrop), key: backdrop);
      });
    }
    final url = widget.item.previewUrl;
    if (url != null && url.isNotEmpty) {
      _timer = Timer(const Duration(seconds: 5), () => _start(url));
    }
  }

  Future<void> _start(String url) async {
    if (!mounted) return;
    final player = Player();
    _player = player;
    try {
      final video = VideoController(player);
      setState(() => _video = video);
      _width = player.stream.width.listen((w) {
        if (mounted && (w ?? 0) > 0 && !_videoReady) {
          setState(() => _videoReady = true);
        }
      });
      await player.setVolume(0);
      if (!mounted) return;
      await player.setPlaylistMode(PlaylistMode.loop);
      if (!mounted) return;
      await player.open(Media(url));
    } catch (_) {
      if (mounted) setState(() => _videoReady = false);
    }
  }

  @override
  void dispose() {
    _zoom.dispose();
    _timer?.cancel();
    _width?.cancel();
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    return Obx(() {
      final c = _pc.palette.value;
      return LayoutBuilder(builder: (context, constraints) {
        final compact = constraints.maxWidth < 650;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 700),
          height: compact ? 390 : 350,
          padding: const EdgeInsets.all(1.4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(colors: [
              c.accent.withOpacity(.8), Colors.white.withOpacity(.1),
              c.accentAlt.withOpacity(.8),
            ]),
            boxShadow: [BoxShadow(color: c.accent.withOpacity(.22),
                blurRadius: 40, spreadRadius: -4)],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22.6),
            child: Stack(fit: StackFit.expand, children: [
              ColoredBox(color: c.background),
              Align(
                alignment: Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: compact ? 1 : .66, heightFactor: 1,
                  child: _media(),
                ),
              ),
              DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
                colors: [c.background, c.background.withOpacity(.92),
                  c.background.withOpacity(.55), c.background.withOpacity(compact ? .25 : 0)],
                stops: const [0, .36, .6, 1],
              ))),
              Padding(
                padding: EdgeInsets.fromLTRB(compact ? 20 : 44, 22, 20, 26),
                child: _info(c, it, compact),
              ),
              if (_videoReady)
                Positioned(right: 24, bottom: 22, child: Row(children: [
                  _round(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    _playing ? 'Pausar' : 'Reproducir', () async {
                      await _player?.playOrPause();
                      if (mounted) setState(() => _playing = !_playing);
                    }),
                  const SizedBox(width: 10),
                  _round(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                    _muted ? 'Activar sonido' : 'Silenciar', () async {
                      await _player?.setVolume(_muted ? 100 : 0);
                      if (mounted) setState(() => _muted = !_muted);
                    }),
                ])),
            ]),
          ),
        );
      });
    });
  }

  Widget _media() => Stack(fit: StackFit.expand, children: [
    if (widget.item.backdrop.isNotEmpty)
      ClipRect(child: AnimatedBuilder(
        animation: _zoom,
        child: Image.network(widget.item.backdrop, fit: BoxFit.cover,
          alignment: Alignment.centerRight,
          errorBuilder: (_, __, ___) => const SizedBox()),
        builder: (_, child) => Transform.scale(
          scale: _videoReady || MediaQuery.of(context).disableAnimations
            ? 1 : 1 + .08 * Curves.easeInOut.transform(_zoom.value),
          child: child),
      )),
    if (_video != null)
      AnimatedOpacity(
        opacity: _videoReady ? 1 : 0,
        duration: const Duration(milliseconds: 900),
        child: Video(controller: _video!, controls: NoVideoControls, fit: BoxFit.cover),
      ),
  ]);

  Widget _info(SameeriPalette c, Featured it, bool compact) => Align(
    alignment: Alignment.centerLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 540),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          _chip(c, it.reason),
          const SizedBox(height: 16),
          Text(it.title, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Colors.white, fontSize: compact ? 34 : 46,
                height: 1.02, fontWeight: FontWeight.w800, letterSpacing: -1)),
          const SizedBox(height: 14),
          Wrap(spacing: 14, runSpacing: 5, children: [
            if (it.match != null)
              Text('${it.match}% para ti', style: TextStyle(
                color: c.accentAlt, fontSize: 14, fontWeight: FontWeight.w700)),
            for (final m in it.meta)
              Text(m, style: const TextStyle(color: Colors.white70, fontSize: 14)),
          ]),
          const SizedBox(height: 12),
          Text(it.overview, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 15, height: 1.35)),
          const SizedBox(height: 20),
          Wrap(spacing: 14, runSpacing: 8, children: [
            _primary(c),
            if (widget.onFavorite != null || widget.isFavorite) _secondary(),
            if (it.youtubeId != null)
              OutlinedButton.icon(
                onPressed: () async {
                  final uri = Uri.https('www.youtube.com', '/watch', {'v': it.youtubeId!});
                  try {
                    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
                    if (!opened && mounted) _trailerError();
                  } catch (_) { if (mounted) _trailerError(); }
                },
                icon: const Icon(Icons.ondemand_video_rounded, color: Colors.white),
                label: const Text('Tráiler', style: TextStyle(color: Colors.white)),
              ),
          ]),
          if (_videoReady) const SizedBox(height: 48),
        ]),
      ),
    ),
  );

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
      filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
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
          Flexible(child: Text(text, style: const TextStyle(
            color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600))),
        ]),
      ),
    ),
  );

  Widget _primary(SameeriPalette c) => _action(
    onTap: widget.onView, radius: 26,
    child: Container(
      height: 52, padding: const EdgeInsets.symmetric(horizontal: 26),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(colors: [c.accent, c.accentSoft]),
        boxShadow: [BoxShadow(color: c.accent.withOpacity(.5),
          blurRadius: 24, offset: const Offset(0, 6))],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.play_arrow_rounded, size: 30, color: c.onAccent),
        const SizedBox(width: 10),
        Column(mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('EXPLORAR', style: TextStyle(color: c.onAccent, fontSize: 10,
            fontWeight: FontWeight.w700, letterSpacing: .8)),
          Text('Ver', style: TextStyle(color: c.onAccent, fontSize: 18,
            fontWeight: FontWeight.w800, height: 1.1)),
        ]),
      ]),
    ),
  );

  Widget _secondary() => _action(
    onTap: widget.onFavorite, radius: 26,
    child: Container(
      height: 52, padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(.08),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: Colors.white.withOpacity(.22)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(widget.isFavorite ? Icons.check : Icons.add, size: 22, color: Colors.white),
        const SizedBox(width: 8),
        Text(widget.isFavorite ? 'En mi lista' : 'Mi lista',
          style: const TextStyle(color: Colors.white, fontSize: 16,
            fontWeight: FontWeight.w700)),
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

  Widget _round(IconData i, String label, VoidCallback f) => Tooltip(
    message: label,
    child: _action(onTap: f, radius: 23, child: Container(
      width: 46, height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle, color: Colors.black.withOpacity(.45),
        border: Border.all(color: Colors.white.withOpacity(.25)),
      ),
      child: Icon(i, size: 22, color: Colors.white),
    )),
  );
}
