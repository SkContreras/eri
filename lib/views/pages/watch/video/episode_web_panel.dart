import 'server_choice_panel.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:get/get.dart' show Obx;
import 'package:jiruhub/views/widgets/extension/web_surface.dart';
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

class _EpisodeWebPanelState extends State<EpisodeWebPanel> {
  bool _servers = false;
  late final c = widget.controller;
  late final web = c.web;

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final width = MediaQuery.sizeOf(context).width;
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
              if (c.episodeDiscussion != null)
                IconButton(tooltip: es ? 'Comentarios del episodio' : 'Episode comments',
                  icon: const Icon(Icons.chat_bubble_outline_rounded),
                  onPressed: () => c.showComments.value = !c.showComments.value),
              if (servers.isNotEmpty)
                IconButton(tooltip: es ? 'Servidor' : 'Server', icon: const Icon(Icons.dns_outlined),
                    onPressed: () => setState(() => _servers = !_servers)),
              if (width < 580)
                PopupMenuButton<String>(
                  onSelected: (action) {
                    switch (action) {
                      case 'back': c.choosePrevious?.call();
                      case 'next': c.chooseNext?.call();
                      case 'native': unawaited(c.retryEpisode(EpisodeEngine.native));
                      case 'reload': unawaited(c.startWeb());
                      case 'external': unawaited(c.openBrowserPlayback());
                      case 'full': c.toggleFullscreen();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'back', enabled: c.previousIndex != null,
                        child: Text(es ? 'Anterior' : 'Previous')),
                    PopupMenuItem(value: 'next', enabled: c.nextIndex != null,
                        child: Text(es ? 'Siguiente' : 'Next')),
                    if (c.canTryNative) const PopupMenuItem(value: 'native', child: Text('MPV')),
                    if (c.canTryWeb) PopupMenuItem(value: 'reload', child: Text(es ? 'Recargar' : 'Reload')),
                    PopupMenuItem(value: 'external', child: Text(es ? 'Abrir en navegador' : 'Open in browser')),
                    if (EpisodeEngines.supported)
                      PopupMenuItem(value: 'full', child: Text(es ? 'Pantalla completa' : 'Full screen')),
                  ],
                )
              else ...[
                IconButton(tooltip: es ? 'Anterior' : 'Previous', icon: const Icon(Icons.skip_previous),
                    onPressed: c.choosePrevious),
                IconButton(tooltip: es ? 'Siguiente' : 'Next', icon: const Icon(Icons.skip_next),
                    onPressed: c.chooseNext),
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
              ],
            ])),
            if (_servers && servers.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .33),
                child: ServerChoicePanel(
                  names: servers, current: name,
                  source: c.runtime.extension.name, package: c.runtime.extension.package, site: c.runtime.extension.webSite,
                  icon: c.runtime.extension.icon, engines: c.engines, quality: c.serverQualityLabel,
                  select: (server) {
                    setState(() => _servers = false);
                    unawaited(c.retryEpisode(null, server: server));
                  },
                ),
              ),
            if (loading) const LinearProgressIndicator(minHeight: 2),
            if (web.state == EpisodeWebState.ready) WebPlaybackBar(session: web),
            Expanded(child: WebSurface(session: web, child: active
                  ? const ColoredBox(color: Colors.black)
                  : Center(child: SingleChildScrollView(padding: const EdgeInsets.all(16),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.public, size: 34),
                        const SizedBox(height: 12),
                        Text(c.error.value.isNotEmpty ? c.error.value : blocked
                            ? (es ? 'La página intentó salir del sitio permitido.' : 'Navigation outside the site was blocked.')
                            : failed ? (es ? 'El reproductor web no respondió.' : 'The web player did not respond.')
                            : VanguardGuard.shared.protected
                            ? (es ? 'El vídeo web integrado está en pausa por compatibilidad con Vanguard. Puedes abrir el episodio en el navegador.'
                                : 'Embedded web video is paused for Vanguard compatibility. You can open the episode in your browser.')
                            : (es ? 'Este episodio necesita una página web.' : 'This episode needs a web page.')),
                        const SizedBox(height: 14),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          if (c.canTryWeb)
                            FilledButton(onPressed: c.startWeb, child: Text(es ? 'Reproducir aquí' : 'Play here')),
                          OutlinedButton(onPressed: c.openBrowserPlayback,
                              child: Text(es ? 'Abrir en el navegador' : 'Open in browser')),
                        ]),
                      ]))))),
          ]);
        }),
      )),
    );
  }
}
