// Explicit standalone diagnostic entrypoint. Never imported by main.dart.
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_js/javascriptcore/jscore_runtime.dart';
import 'package:media_kit/media_kit.dart';
import 'package:webview_core/webview_core.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/services/media/linux_release_webview_events.dart';
import 'package:jiruhub/services/media/webview_core_youtube_host.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/youtube_bridge_protocol.dart';

const _origin = 'https://com.skcontreras.sameeri';
const _video = '_D0hm_akpFw';
const _html = '''<!doctype html><html><head><meta charset="utf-8">
<title>ERI offline probe</title></head>
<body style="background:#087f23;color:white;font:24px sans-serif">
<p>HTML OK — WebView integration probe</p><script>
function announce(){if(window.SameeriPreview){
window.SameeriPreview.postMessage('offlineReady');return true;}return false;}
if(!announce()){let n=0;const t=setInterval(()=>{
if(announce()||++n>=20)clearInterval(t);},200);}
</script></body></html>''';

class _Controller extends WebViewController {
  _Controller() {
    if (!kDebugMode && Platform.isLinux) LinuxReleaseWebViewEvents.register(this);
  }
  final created = Completer<void>();
  @override
  void handleViewCreated(int id) {
    super.handleViewCreated(id);
    if (id == controllerId && !isDisposed && !created.isCompleted) created.complete();
  }
  @override
  Future<void> dispose() async {
    LinuxReleaseWebViewEvents.unregister(controllerId);
    await super.dispose();
  }
}

// Keep the selected engine alive for the entire isolated test process.
JavascriptRuntime? _runtime;
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final stage = int.tryParse(Platform.environment['SAMEERI_PROBE_STAGE'] ?? '1');
  if (stage == null || stage < 1 || stage > 7) {
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('Select SAMEERI_PROBE_STAGE=1..7')))));
    return;
  }
  try {
    if (stage >= 5) {
      MediaKit.ensureInitialized();
      print('[IntegrationProbe] MediaKit initialized');
    }
    if (stage == 6 || stage == 7) {
      final engine = stage == 6 ? 'JavaScriptCore' : 'QuickJS';
      print('[IntegrationProbe] initializing $engine');
      _runtime = stage == 6 ? JavascriptCoreRuntime() : QuickJsRuntime2();
      final result = _runtime!.evaluate('2+2');
      final passed = !result.isError && result.stringResult.trim() == '4';
      print('[IntegrationProbe] $engine arithmetic=$passed');
      if (!passed) throw StateError('$engine failed arithmetic check');
      print('[IntegrationProbe] $engine runtime initialized');
    }
    runApp(MaterialApp(home: _Probe(stage: stage)));
  } catch (e, stack) {
    // This entrypoint evaluates fixed local code, not extensions or user data.
    print('[IntegrationProbe] initialization failed: $e');
    print(stack);
    runApp(MaterialApp(home: Scaffold(body: Center(child: Text('Initialization failed: ${e.runtimeType}')))));
  }
}

class _Probe extends StatefulWidget {
  const _Probe({required this.stage});
  final int stage;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with WidgetsBindingObserver {
  final _lines = <String>[];
  Widget? _surface;
  _Controller? _controller;
  WebViewCoreYouTubeHost? _host;
  StreamSubscription<PreviewEvent>? _subscription;
  Timer? _deadline;
  bool _busy = false;
  bool _foreground = true;
  bool _stopping = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _log('stage ${widget.stage} ready');
  }

  void _log(String message) {
    print('[IntegrationProbe] stage=${widget.stage} $message');
    if (mounted) setState(() {
      _lines.add(message);
      if (_lines.length > 70) _lines.removeAt(0);
    });
  }

  bool _current(int generation) =>
      mounted && _busy && _foreground && generation == _generation;

  Future<void> _stop(String reason) async {
    if (_stopping || !_busy) return;
    _stopping = true;
    ++_generation;
    _deadline?.cancel();
    final controller = _controller;
    final host = _host;
    final subscription = _subscription;
    _controller = null;
    _host = null;
    _subscription = null;
    if (mounted) setState(() { _surface = null; });
    try {
      await subscription?.cancel();
      if (host != null) {
        try { await host.stop().timeout(const Duration(seconds: 3)); } catch (_) {}
        await host.dispose().timeout(const Duration(seconds: 6));
      }
      if (controller != null) await controller.dispose().timeout(const Duration(seconds: 6));
    } catch (e) {
      _log('dispose error: ${e.runtimeType}');
    } finally {
      _stopping = false;
      if (mounted) setState(() { _busy = false; });
      _log('stopped: $reason');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && _busy) unawaited(_stop('focus/lifecycle lost'));
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    if (_busy || !_foreground) return;
    final generation = ++_generation;
    setState(() { _busy = true; _lines.clear(); });
    _deadline = Timer(const Duration(seconds: 35), () => unawaited(_stop('watchdog')));
    try {
      if (widget.stage <= 3) {
        final controller = _Controller();
        _controller = controller;
        await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
        if (!_current(generation)) return;
        await controller.addJavaScriptChannel('SameeriPreview',
          onMessageReceived: (message) {
            if (_current(generation) && message.message == 'offlineReady') _log('PASS offlineReady');
          });
        if (!_current(generation)) return;
        if (widget.stage == 3) {
          const policy = YouTubePreviewNavigation(_origin);
          await controller.setNavigationDelegate(NavigationDelegate(
            onNavigationRequest: (request) {
              final allowed = policy.allows(request.url, mainFrame: request.isMainFrame, initial: true);
              _log('navigation allowed=$allowed mainFrame=${request.isMainFrame}');
              return allowed ? NavigationDecision.navigate : NavigationDecision.prevent;
            },
            onPageStarted: (_) => _log('pageStarted'),
            onPageFinished: (_) => _log('pageFinished'),
            onProgress: (progress) => _log('progress=$progress'),
            onWebResourceError: (_) => _log('resourceError'),
          ));
          await controller.enableZoom(false);
        }
        if (!_current(generation)) return;
        if (widget.stage == 1) {
          await controller.loadHtmlString(_html, baseUrl: '$_origin/');
          _log('HTML queued before mount');
        }
        if (!_current(generation)) return;
        setState(() => _surface = WebViewWidget(
          key: ValueKey(controller.controllerId), controller: controller));
        await controller.created.future.timeout(const Duration(seconds: 4));
        if (!_current(generation)) return;
        _log('nativeCreated');
        if (widget.stage != 1) {
          await controller.loadHtmlString(_html, baseUrl: '$_origin/').timeout(const Duration(seconds: 3));
          _log('HTML requested after mount');
        }
        for (var i = 0; i < 3; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          if (!_current(generation)) return;
          try {
            final result = await controller.evaluateJavaScript('2+2').timeout(const Duration(seconds: 2));
            _log('arithmetic=${result == '4'}');
            final title = await controller.getTitle().timeout(const Duration(seconds: 2));
            _log('titleMatches=${title == 'ERI offline probe'}');
          } catch (e) { _log('evaluation failed: ${e.runtimeType}'); }
        }
      } else {
        final host = await WebViewCoreYouTubeHost.prepare(
          origin: _origin, profile: HomePerformanceProfile.balanced);
        if (!_current(generation)) { await host.dispose(); return; }
        _host = host;
        _subscription = host.events.listen((event) {
          if (!_current(generation)) return;
          _log('production event=${event.type.name}');
          if (event.type == PreviewEventType.error ||
              event.type == PreviewEventType.stopped ||
              event.type == PreviewEventType.completed) {
            unawaited(_stop(event.type.name));
          }
        });
        setState(() => _surface = host.surface);
        await host.setVisible(true);
        if (!_current(generation)) return;
        await host.loadVideo(_video).timeout(const Duration(seconds: 10));
        if (!_current(generation)) return;
        _log('production load returned');
        await host.play().timeout(const Duration(seconds: 5));
        _log('production play requested');
      }
    } catch (e) {
      if (_current(generation)) {
        _log('FAIL ${e.runtimeType}');
        await _stop('failed');
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deadline?.cancel();
    final subscription = _subscription;
    final host = _host;
    final controller = _controller;
    ++_generation;
    _busy = false;
    if (subscription != null) unawaited(subscription.cancel());
    if (host != null) unawaited(host.dispose());
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('ERI integration probe — stage ${widget.stage}')),
    body: LayoutBuilder(builder: (context, constraints) {
      final fits = constraints.maxWidth >= 500 && constraints.maxHeight >= 400;
      if (!fits && _busy && !_stopping) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_stop('undersized'));
        });
      }
      return Column(children: [
        const Text('Keep this window focused during the test.'),
        Wrap(spacing: 12, children: [
          FilledButton(onPressed: !_busy && _foreground && fits ? _start : null,
            child: const Text('Start stage')),
          OutlinedButton(onPressed: _busy && !_stopping ? () => _stop('manual') : null,
            child: const Text('Stop / release')),
        ]),
        if (fits) SizedBox(width: 480, height: 270,
          child: _surface ?? const ColoredBox(color: Colors.black12,
            child: Center(child: Text('No active surface')))),
        Expanded(child: ListView(children: [for (final line in _lines) Text(line)])),
      ]);
    }),
  );
}
