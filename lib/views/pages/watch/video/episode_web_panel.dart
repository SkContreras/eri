import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart' show Obx;
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/episode_web_session.dart';

/// A dedicated rectangle for a native child view. Flutter controls stay
/// outside the surface, including the server chooser and error actions.
class EpisodeWebPanel extends StatefulWidget {
  const EpisodeWebPanel({super.key, required this.controller});
  final VideoPlayerController controller;

  @override
  State<EpisodeWebPanel> createState() => _EpisodeWebPanelState();
}

class _EpisodeWebPanelState extends State<EpisodeWebPanel> with WidgetsBindingObserver {
  final _surface = GlobalKey();
  bool _background = false, _queued = false, _servers = false;
  Animation<double>? _routeAnimation;
  late final c = widget.controller;
  late final web = c.web;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeAnimation?.removeListener(_schedule);
    _routeAnimation = ModalRoute.of(context)?.animation;
    _routeAnimation?.addListener(_schedule);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state == AppLifecycleState.hidden || state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (_background) web.visible(false);
    _schedule();
  }

  void _schedule() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final box = _surface.currentContext?.findRenderObject() as RenderBox?;
      final shown = !_background && (ModalRoute.of(context)?.isCurrent ?? true) &&
          (_routeAnimation?.isCompleted ?? true) && box != null && box.hasSize && !box.size.isEmpty;
      if (!shown) { web.visible(false); return; }
      final origin = box.localToGlobal(Offset.zero);
      final dpr = View.of(context).devicePixelRatio;
      web.layout((origin.dx*dpr).round(), (origin.dy*dpr).round(),
          (box.size.width*dpr).round(), (box.size.height*dpr).round());
      web.visible(true);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _routeAnimation?.removeListener(_schedule);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final width = MediaQuery.sizeOf(context).width;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Theme(
      data: ThemeData.dark(useMaterial3: true),
      child: Material(color: const Color(0xff101117), child: ListenableBuilder(
        listenable: web,
        builder: (context, _) => Obx(() {
          final index = c.index.value;
          final name = c.currentServerName.value;
          final servers = c.availableServers.keys.toList();
          final active = web.mounted;
          final failed = web.state == EpisodeWebState.failed;
          final blocked = web.state == EpisodeWebState.blocked;
          final loading = web.state == EpisodeWebState.loading;
          final size = web.sample?.resolution;
          _schedule();
          return Column(children: [
            SizedBox(height: 52, child: Row(children: [
              IconButton(tooltip: es ? 'Volver' : 'Back', icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.of(context).maybePop()),
              Expanded(child: Column(mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.playList[index].name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text([if (name.isNotEmpty) name, c.webPage?.host ?? 'Web'].join('  ·  '),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white70)),
              ])),
              if (width >= 640 && active)
                TextButton(onPressed: web.refresh, child: Text(size ??
                    (loading ? (es ? 'Iniciando…' : 'Starting…') : (es ? 'Calidad no disponible' : 'Unknown quality')))),
              if (servers.isNotEmpty)
                IconButton(tooltip: es ? 'Servidor' : 'Server', icon: const Icon(Icons.dns_outlined),
                    onPressed: () => setState(() => _servers = !_servers)),
              IconButton(tooltip: es ? 'Anterior' : 'Previous', icon: const Icon(Icons.skip_previous),
                  onPressed: index == 0 ? null : () => c.index.value--),
              IconButton(tooltip: es ? 'Siguiente' : 'Next', icon: const Icon(Icons.skip_next),
                  onPressed: index+1 >= c.playList.length ? null : () => c.index.value++),
              if (c.canTryNative)
                TextButton(onPressed: () => c.retryEpisode(EpisodeEngine.native), child: const Text('MPV')),
              if (c.canTryWeb)
                IconButton(tooltip: es ? 'Recargar' : 'Reload', icon: const Icon(Icons.refresh),
                    onPressed: c.startWeb),
              IconButton(tooltip: es ? 'Abrir en navegador' : 'Open in browser',
                  icon: const Icon(Icons.open_in_new), onPressed: c.openBrowserPlayback),
              if (EpisodeEngines.supported)
                IconButton(tooltip: es ? 'Pantalla completa' : 'Full screen',
                    icon: Icon(c.isFullScreen.value ? Icons.fullscreen_exit : Icons.fullscreen),
                    onPressed: c.toggleFullscreen),
            ])),
            if (_servers && servers.isNotEmpty)
              SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final server in servers)
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: ChoiceChip(
                    label: Text(server), selected: server == name, onSelected: (_) {
                      setState(() => _servers = false);
                      unawaited(c.retryEpisode(null, server: server));
                    },
                  )),
              ])),
            if (loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(child: LayoutBuilder(builder: (context, constraints) {
              if (pixelRatio > 0 && constraints.hasBoundedWidth) _schedule();
              return SizedBox.expand(key: _surface, child: active
                  ? const ColoredBox(color: Colors.black)
                  : Center(child: SingleChildScrollView(padding: const EdgeInsets.all(16),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.public, size: 34),
                        const SizedBox(height: 12),
                        Text(c.error.value.isNotEmpty ? c.error.value : blocked
                            ? (es ? 'La página intentó salir del sitio permitido.' : 'Navigation outside the site was blocked.')
                            : failed ? (es ? 'El reproductor web no respondió.' : 'The web player did not respond.')
                            : (es ? 'Este episodio necesita una página web.' : 'This episode needs a web page.')),
                        const SizedBox(height: 14),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          if (c.canTryWeb)
                            FilledButton(onPressed: c.startWeb, child: Text(es ? 'Reproducir aquí' : 'Play here')),
                          OutlinedButton(onPressed: c.openBrowserPlayback,
                              child: Text(es ? 'Abrir en el navegador' : 'Open in browser')),
                        ]),
                      ]))));
            })),
          ]);
        }),
      )),
    );
  }
}
