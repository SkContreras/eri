import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/episode_web_session.dart';

/// Native browser windows sit above Flutter. Keep their rectangle inside
/// the page, clear of toolbars, and hide them when a route covers the view.
class WebSurface extends StatefulWidget {
  const WebSurface({super.key, required this.session, required this.child});
  final EpisodeWebSession session;
  final Widget child;

  @override
  State<WebSurface> createState() => _WebSurfaceState();
}

class _WebSurfaceState extends State<WebSurface> with WidgetsBindingObserver {
  final _surface = GlobalKey();
  bool _background = false, _queued = false;
  Animation<double>? _routeAnimation;
  ScrollPosition? _scroll;
  EpisodeWebSession get web => widget.session;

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
    _scroll?.removeListener(_schedule);
    _scroll = Scrollable.maybeOf(context)?.position;
    _scroll?.addListener(_schedule);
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
      final view = View.of(context);
      final dpr = view.devicePixelRatio;
      // A native child cannot be clipped by a Flutter scroll viewport. Keep
      // it hidden whenever it would cover unrelated UI or leave the window.
      if (_scroll != null && (origin.dy < 0 || origin.dx < 0 ||
          (origin.dx + box.size.width) * dpr > view.physicalSize.width + 1 ||
          (origin.dy + box.size.height) * dpr > view.physicalSize.height + 1)) {
        web.visible(false);
        return;
      }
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
    web.visible(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      _schedule();
      return SizedBox.expand(key: _surface, child: widget.child);
    });
  }
}

/// Kept outside the native rectangle so status and recovery stay accessible
/// even when a provider renders a blank page or an opaque nested player.
class WebPlaybackBar extends StatelessWidget {
  const WebPlaybackBar({super.key, required this.session});
  final EpisodeWebSession session;

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final web = session;
    String label(WebPlayback? state) => switch (state) {
      WebPlayback.waiting => es ? 'Esperando video' : 'Waiting for video',
      WebPlayback.openPlayer => es ? 'Pulsa reproducir en la página' : 'Press play on the page',
      WebPlayback.unverified => es ? 'Video sin confirmar' : 'Playback unverified',
      WebPlayback.playing => es ? 'Reproduciendo' : 'Playing',
      WebPlayback.paused => es ? 'En pausa' : 'Paused',
      WebPlayback.ended => es ? 'Finalizado' : 'Ended',
      WebPlayback.stalled => es ? 'El video no avanza' : 'Video stalled',
      WebPlayback.mediaError => es ? 'Error de video' : 'Video error',
      null => es ? 'Sin probar' : 'Untested',
    };
    if (web.httpStatus >= 400) {
      final explanation = web.denied
          ? (es ? 'Acceso restringido por el sitio' : 'Access restricted by site')
          : (es ? 'Error al cargar la página' : 'Page load error');
      return Padding(padding: const EdgeInsets.all(8),
          child: Text('HTTP ${web.httpStatus} · $explanation'));
    }
    final failed = web.playback == WebPlayback.mediaError || web.playback == WebPlayback.stalled;
    final next = failed || web.playback == WebPlayback.unverified ? web.alternative : null;
    final status = web.browsing && web.servers.isEmpty && web.playback == WebPlayback.waiting
        ? (es ? 'Página cargada' : 'Page loaded') : label(web.playback);
    return SizedBox(height: 46, child: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      scrollDirection: Axis.horizontal,
      children: [
        Center(child: Text(status, style: TextStyle(color: failed ? Colors.orangeAccent : Colors.white))),
        IconButton(tooltip: es ? 'Comprobar video' : 'Check video',
            icon: const Icon(Icons.sync, size: 18),
            onPressed: web.requested == null ? web.refresh : null),
        if (next != null)
          TextButton(onPressed: () => web.selectServer(next),
              child: Text(es ? 'Probar ${next.label}' : 'Try ${next.label}')),
        for (final server in web.servers)
          Padding(padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Center(child: ChoiceChip(
              label: Text('${server.label} · ${label(web.observations[server])}'),
              selected: (web.requested ?? web.server) == server,
              onSelected: web.requested != null ? null : (_) {
                if (server == web.server) {
                  web.refresh();
                } else {
                  web.selectServer(server);
                }
              },
            ))),
      ],
    ));
  }
}
