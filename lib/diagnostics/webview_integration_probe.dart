// Explicit standalone diagnostic entrypoint. Never imported by main.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quickjs_engine/quickjs_engine.dart';
import 'package:quickjs_engine/extensions/fetch.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/utils/log.dart';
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

// This experimental branch replaces the old package, not adds a second engine.
JavascriptRuntime? _runtime;
final _extensions = <ExtensionService>[];

Future<void> _checkEngine({required bool minimal}) async {
  print('[IntegrationProbe] engineFactory:start');
  await stdout.flush();
  // Same factory and options as the successful standalone stage 10.
  final runtime = getJavascriptRuntime(xhr: false);
  _runtime = runtime;
  print('[IntegrationProbe] engineFactory:returned');
  
  void check(String name, JsEvalResult result, Object expected) {
    // The FFI bridge may represent the same JS number as 42 or 42.0.
    // Only numeric assertions use numeric comparison; strings stay exact.
    final actual = result.stringResult.trim();
    final matches = expected is num
        ? num.tryParse(actual) == expected
        : actual == expected;
    final pass = !result.isError && matches;
    print('[IntegrationProbe] $name=${pass ? 'PASS' : 'FAIL'}');
    if (!pass) {
      throw StateError('$name expected $expected, returned $actual (isError=${result.isError})');
    }
  }
  print('[IntegrationProbe] arithmetic:start');
  check('arithmetic', runtime.evaluate('2+2'), 4);
  if (minimal) return;
  print('[IntegrationProbe] fetchInit:start');
  await runtime.enableFetch().timeout(const Duration(seconds: 5));
  print('[IntegrationProbe] fetchInit:returned');
  runtime.onMessage('probeSync', (dynamic args) => (args as List<dynamic>).first as int);
  runtime.onMessage('probeAsync', (dynamic args) async {
    await Future<void>.delayed(const Duration(milliseconds: 30));
    return (args as List<dynamic>).first as int;
  });
  check('syncBridge', runtime.evaluate("sendMessage('probeSync', '[42]')"), 42);
  Future<JsEvalResult> resolved(String name, String script) async {
    print('[IntegrationProbe] $name:start');
    return runtime.handlePromise(
      runtime.evaluate(script), timeout: const Duration(seconds: 5))
      .timeout(const Duration(seconds: 7));
  }
  check('promise', await resolved('promise', 'Promise.resolve(42)'), 42);
  check('asyncBridge', await resolved('asyncBridge', "Promise.resolve(sendMessage('probeAsync', '[42]'))"), 42);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var httpRequests = 0;
  final sub = server.listen((request) async {
    if (request.method != 'GET' || request.uri.path != '/probe') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    httpRequests++;
    request.response.headers.contentType = ContentType.json;
    request.response.write('{"value":42}');
    await request.response.close();
  });
  try {
    final url = 'http://127.0.0.1:${server.port}/probe';
    runtime.onMessage('probeHttp', (dynamic args) async {
      final client = HttpClient();
      try {
        final response = await (await client.getUrl(Uri.parse(url))).close();
        if (response.statusCode != HttpStatus.ok) {
          throw StateError('Loopback HTTP status ${response.statusCode}');
        }
        return await response.transform(utf8.decoder).join();
      } finally { client.close(force: true); }
    });
    check('httpBridge', await resolved('httpBridge',
      "(async()=>{const value=JSON.parse(await sendMessage('probeHttp','[]')).value; if(typeof value!=='number') throw new Error('expected number'); return value;})()"), 42);
    if (httpRequests != 1) throw StateError('Expected one loopback request, got $httpRequests');
    print('[IntegrationProbe] httpRequestCount=PASS');
  } finally {
    await sub.cancel();
    await server.close(force: true);
  }
  for (final asset in ['CryptoJS.min.js', 'jsencrypt.min.js', 'md5.min.js']) {
    print('[IntegrationProbe] asset $asset:start');
    final script = await rootBundle.loadString('assets/js/$asset');
    final result = runtime.evaluate('var window=globalThis; var global=globalThis;\n$script');
    if (result.isError) throw StateError('Asset $asset: ${result.stringResult}');
    print('[IntegrationProbe] asset $asset=PASS');
  }
  check('cryptoMd5', runtime.evaluate("CryptoJS.MD5('abc').toString()"), '900150983cd24fb0d6963f7d28e17f72');
  check('md5Digest', runtime.evaluate("md5('abc')"), '900150983cd24fb0d6963f7d28e17f72');
  check('jsencryptConstructor', runtime.evaluate("typeof JSEncrypt"), 'function');
}

Future<void> _loadBundledExtensions() async {
  // Only the repository copies; never read or write the installed user profile.
  final root = await Directory.systemTemp.createTemp('eri-quickjs-ng-probe-');
  print('[IntegrationProbe] isolated profile: ${root.path}');
  await JiruHubDirectory.ensureInitialized(
    documentsDirectory: Directory('${root.path}/documents'),
    cacheDirectory: Directory('${root.path}/cache'));
  print('[IntegrationProbe] profileStorage:start');
  await JiruHubStorage.ensureInitialized();
  print('[IntegrationProbe] profileStorage:ready');
  MiruLog.ensureInitialized();
  print('[IntegrationProbe] profileNetwork:start');
  await MiruRequest.ensureInitialized();
  print('[IntegrationProbe] profileNetwork:ready');
  final source = Directory('extensions');
  if (!source.existsSync()) throw StateError('Run from the repository root');
  final target = Directory(ExtensionUtils.extensionsDir)..createSync(recursive: true);
  final files = source.listSync().whereType<File>()
      .where((f) => f.path.endsWith('.js')).toList()
    ..sort((a,b) => a.path.compareTo(b.path));
  if (files.length != 7) throw StateError('Expected 7 bundled extension scripts, found ${files.length}');
  var passed = 0;
  for (final file in files) {
    final name = file.uri.pathSegments.last;
    try {
      final script = await file.readAsString();
      final ext = ExtensionUtils.parseExtension(script);
      await File('${target.path}/${ext.package}.js').writeAsString(script);
      final service = ExtensionService();
      print('[IntegrationProbe] extension $name:start');
      await service.initRuntime(ext).timeout(const Duration(seconds: 15));
      final check = service.runtime.evaluate('typeof ${service.className}Instance');
      if (!service.isinit || check.isError || check.stringResult != 'object') {
        throw StateError('Extension instance was not initialized');
      }
      _extensions.add(service);
      passed++;
      print('[IntegrationProbe] extension $name=PASS');
    } catch (e, stack) {
      print('[IntegrationProbe] extension $name=FAIL $e\n$stack');
    }
  }
  print('[IntegrationProbe] extension initialization $passed/${files.length}');
  // Continue to playback even if individual extensions fail.
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final stage = int.tryParse(Platform.environment['SAMEERI_PROBE_STAGE'] ?? '12');
  if (stage == null || !const {5, 12, 13, 14, 15}.contains(stage)) {
    runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('Select stage 5, 12, 13, 14 or 15 on this experimental branch')))));
    return;
  }
  try {
    print('[IntegrationProbe] stage=$stage pid=$pid');
    print('[IntegrationProbe] tempDirectory=${Directory.systemTemp.path}');
    print('[IntegrationProbe] explicitQuickJsLibrary=${Platform.environment['LIBQUICKJSC_PATH'] ?? '(default loader)'}');
    if (stage != 14) {
      print('[IntegrationProbe] MediaKit:start');
      MediaKit.ensureInitialized();
      print('[IntegrationProbe] MediaKit initialized');
    }
    if (stage != 5) await _checkEngine(minimal: stage == 14 || stage == 15);
    if (stage == 13) await _loadBundledExtensions();
    print('[IntegrationProbe] startup:ready');
    runApp(MaterialApp(home: _Probe(stage: stage)));
  } catch (e, stack) {
    print('[IntegrationProbe] initialization failed: $e\n$stack');
    runApp(MaterialApp(home: Scaffold(body: Center(child: Text('Initialization failed: $e')))));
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
          if (widget.stage >= 12 && event.type == PreviewEventType.playing) {
            final result = _runtime!.evaluate('6*7');
            _log('concurrent arithmetic=${!result.isError && num.tryParse(result.stringResult.trim()) == 42}');
          }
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
        if (!_current(generation)) return;
        await host.play().timeout(const Duration(seconds: 5));
        _log('production play requested');
      }
    } catch (e) {
      if (_current(generation)) {
        _log('FAIL ${e.runtimeType}: $e');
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
