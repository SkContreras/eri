import 'package:jiruhub/edition.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/episode_web_session.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/extension/web_surface.dart';

/// Only called by an explicit user action. No browser is allocated during
/// multi-source search, and no cookies are exported to the extension.
Future<void> openExtensionWeb(BuildContext context, String package,
    {String? detail, String query = ''}) async {
  if (isTvEdition) return;
  final source = ExtensionUtils.runtimes[package];
  if (source == null || !SearchSourceAccess.canOpen(package)) return;
  final site = source.extension.webSite;
  final page = extensionDocument(site, detail: detail, query: query);
  if (page == null) return;
  final prefs = EpisodeEngines.load(package, site);
  if (!EpisodeEngines.supported || prefs.sessions == EpisodeSessionMode.disabled) {
    await ExternalBrowserService.open(page);
    return;
  }
  final isolation = PlaybackIsolation.shared;
  if (isolation.episodeReserved || isolation.shutdown.isShuttingDown) return;
  final lease = isolation.reserveEpisode();
  final session = EpisodeWebSession(
    browsing: true,
    allowed: () => lease.isActive && !lease.shutdown.isShuttingDown &&
        identical(source, ExtensionUtils.runtimes[package]) && SearchSourceAccess.canOpen(package),
  );
  final registration = lease.shutdown.register(name: 'extension-web', close: () async {
    try {
      await session.stop();
    } finally {
      lease.release();
    }
  });
  try {
    await Navigator.of(context, rootNavigator: true).push<void>(PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, _, _) => _ExtensionWebPage(
        source: source, page: page, prefs: prefs, session: session, lease: lease,
      ),
    ));
  } finally {
    await registration.close();
    session.dispose();
  }
}

class _ExtensionWebPage extends StatefulWidget {
  const _ExtensionWebPage({required this.source, required this.page, required this.prefs,
      required this.session, required this.lease});
  final ExtensionService source;
  final Uri page;
  final EpisodeEngines prefs;
  final EpisodeWebSession session;
  final EpisodePlaybackLease lease;

  @override
  State<_ExtensionWebPage> createState() => _ExtensionWebPageState();
}

class _ExtensionWebPageState extends State<_ExtensionWebPage> {
  EpisodeWebSession get web => widget.session;
  late final StreamSubscription<dynamic> _permissions;
  bool _revoked = false, _opening = false, _timedOut = false;

  @override
  void initState() {
    super.initState();
    _permissions = JiruHubStorage.settings.watch(key: SettingKey.enableNSFW).listen((_) => _check());
    ExtensionUtils.runtimeChanges.addListener(_check);
    unawaited(_open());
  }

  void _check() {
    if (!mounted || _revoked || web.allowed!()) return;
    setState(() => _revoked = true);
    unawaited(web.stop());
  }

  Future<void> _open() async {
    if (_opening || _revoked) return;
    _opening = true;
    try {
      await widget.lease.ready.timeout(const Duration(seconds: 12));
      if (!mounted || _revoked || !web.allowed!()) return;
      if (_timedOut) setState(() => _timedOut = false);
      await web.open(widget.page, widget.prefs.profile, widget.prefs.sessions);
    } on TimeoutException {
      if (mounted) setState(() => _timedOut = true);
    } finally {
      _opening = false;
    }
  }

  @override
  void dispose() {
    ExtensionUtils.runtimeChanges.removeListener(_check);
    unawaited(_permissions.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    return Theme(data: ThemeData.dark(useMaterial3: true), child: Material(
      color: const Color(0xff101117),
      child: SafeArea(child: ListenableBuilder(listenable: web, builder: (context, _) {
        final blocked = web.state == EpisodeWebState.blocked;
        final failed = _timedOut || blocked || web.state == EpisodeWebState.failed;
        return Column(children: [
          SizedBox(height: 52, child: Row(children: [
            IconButton(tooltip: es ? 'Cerrar' : 'Close', icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop()),
            Expanded(child: Text('${widget.source.extension.name} · ${widget.page.host}',
                maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (!_revoked) ...[
              if (web.sample != null) Text(web.sample!.resolution),
              IconButton(tooltip: es ? 'Atrás' : 'Back', icon: const Icon(Icons.arrow_back),
                  onPressed: web.mounted ? () async {
                    if (!await web.back() && context.mounted) Navigator.of(context).maybePop();
                  } : null),
              IconButton(tooltip: es ? 'Recargar' : 'Reload', icon: const Icon(Icons.refresh),
                  onPressed: () async {
                    if (!await web.reload() && mounted) await _open();
                  }),
              IconButton(tooltip: es ? 'Abrir enlace inicial en navegador' : 'Open original link in browser',
                  icon: const Icon(Icons.open_in_new), onPressed: () async {
                    if (!web.allowed!()) return;
                    await web.stop();
                    if (!context.mounted || !web.allowed!()) return;
                    final page = widget.page;
                    Navigator.of(context).pop();
                    await ExternalBrowserService.open(page);
                  }),
            ],
          ])),
          if (web.state == EpisodeWebState.ready) WebPlaybackBar(session: web),
          if (!failed && !_revoked && web.state != EpisodeWebState.ready)
            const LinearProgressIndicator(minHeight: 2),
          Expanded(child: WebSurface(session: web, child: failed || _revoked
              ? Center(child: Text(_revoked
                  ? (es ? 'La extensión ya no está disponible.' : 'Source no longer available.')
                  : blocked ? (es ? 'Se bloqueó la salida del sitio.' : 'Off-site navigation blocked.')
                  : (es ? 'No se pudo abrir la página. Intenta recargar.' : 'Page failed to open. Try reloading.')))
              : const ColoredBox(color: Colors.black))),
        ]);
      })),
    ));
  }
}
