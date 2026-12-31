import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';

Uri trailerEmbedUrl(TrailerAsset asset) => Uri.https(
  'www.youtube-nocookie.com',
  '/embed/${asset.reference}',
  {'playsinline': '1', 'rel': '0', 'autoplay': '1'},
);

Future<bool> showTrailer(BuildContext context, TrailerAsset asset) async {
  if (!Platform.isAndroid) return YouTubePreviewPlayer.openExternal(asset);
  final package = await PackageInfo.fromPlatform();
  if (!context.mounted) return false;
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      builder: (_) => _TrailerScreen(asset, package.packageName),
    ),
  );
  return true;
}

class _TrailerScreen extends StatefulWidget {
  const _TrailerScreen(this.asset, this.packageName);
  final TrailerAsset asset;
  final String packageName;

  @override
  State<_TrailerScreen> createState() => _TrailerScreenState();
}

class _TrailerScreenState extends State<_TrailerScreen>
    with WidgetsBindingObserver {
  InAppWebViewController? controller;
  int attempt = 0;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) controller?.pause();
    if (state == AppLifecycleState.resumed) controller?.resume();
  }

  Future<void> external() async {
    await controller?.pause();
    if (!mounted) return;
    if (await YouTubePreviewPlayer.openExternal(widget.asset)) {
      if (mounted) Navigator.of(context).pop();
    } else if (mounted) {
      await controller?.resume();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se pudo abrir YouTube.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final base = WebUri('https://${widget.packageName}/');
    final src = trailerEmbedUrl(
      widget.asset,
    ).toString().replaceAll('&', '&amp;');
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Tráiler'),
        actions: [
          IconButton(
            tooltip: 'Reintentar',
            onPressed: () => setState(() {
              controller = null;
              attempt++;
              failed = false;
            }),
            icon: const Icon(Icons.refresh),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: external,
            icon: const Icon(Icons.open_in_new),
            label: const Text('YouTube'),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: failed
              ? const Text(
                  'No se pudo cargar el tráiler. Reintenta o abre YouTube.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white),
                )
              : InAppWebView(
                  key: ValueKey(attempt),
                  initialSettings: InAppWebViewSettings(
                    mediaPlaybackRequiresUserGesture: false,
                    useShouldOverrideUrlLoading: true,
                    allowFileAccess: false,
                    allowContentAccess: false,
                    thirdPartyCookiesEnabled: false,
                  ),
                  initialData: InAppWebViewInitialData(
                    baseUrl: base,
                    data:
                        '''
<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{margin:0;background:black}iframe{border:0;width:100%;height:100vh;display:block}</style>
<iframe src="$src" title="Tráiler" referrerpolicy="strict-origin-when-cross-origin"
 allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe>''',
                  ),
                  onWebViewCreated: (c) => controller = c,
                  shouldOverrideUrlLoading: (_, action) async =>
                      action.isForMainFrame && action.request.url != base
                      ? NavigationActionPolicy.CANCEL
                      : NavigationActionPolicy.ALLOW,
                  onReceivedError: (c, request, error) {
                    if (mounted &&
                        controller == c &&
                        (request.isForMainFrame == true ||
                            request.url.toString() ==
                                trailerEmbedUrl(widget.asset).toString())) {
                      controller = null;
                      setState(() => failed = true);
                    }
                  },
                ),
        ),
      ),
    );
  }
}
