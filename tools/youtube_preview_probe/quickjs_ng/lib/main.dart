import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:quickjs_engine/quickjs_engine.dart' as ng;
import 'package:webview_core/webview_core.dart';

ng.JavascriptRuntime? _runtime;
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    print('[QuickJS-NG] initializing');
    _runtime = ng.getJavascriptRuntime(xhr: false);
    final r = _runtime!.evaluate('2+2');
    final passed = !r.isError && r.stringResult.trim() == '4';
    print('[QuickJS-NG] arithmetic=$passed');
    if (!passed) throw StateError('Arithmetic check failed');
    runApp(const MaterialApp(home: Probe()));
  } catch (e, stack) {
    print('[QuickJS-NG] failure: $e\n$stack');
    runApp(MaterialApp(home: Scaffold(body: Center(child: Text('Initialization failed: $e')))));
  }
}

class Probe extends StatefulWidget {
  const Probe({super.key});
  @override
  State<Probe> createState() => _ProbeState();
}

class _ProbeState extends State<Probe> with WidgetsBindingObserver {
  static const identity = String.fromEnvironment('SAMEERI_APP_ID');
  final id = TextEditingController();
  final events = <String>[];
  WebViewController? _controller;
  int _generation = 0;
  Timer? _deadline;
  bool _busy = false;
  bool _foreground = true;
  Future<void> _queue = Future.value();
  bool get _validIdentity => RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9.-]+$').hasMatch(identity);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  void _log(String event) {
    print('[QuickJS-NG] $event');
    if (mounted) setState(() {
      events.add(event);
      if (events.length > 40) events.removeAt(0);
    });
  }

  Future<void> _stop() async {
    ++_generation;
    _deadline?.cancel();
    final previous = _controller;
    if (mounted) setState(() { _controller = null; _busy = false; });
    else { _controller = null; _busy = false; }
    _queue = _queue.then((_) async {
      if (previous == null) return;
      try { await previous.runJavaScript('window.stopPreview?.("closed")').timeout(const Duration(seconds: 2)); } catch (_) {}
      try { await previous.dispose(); } catch (_) {}
    });
    await _queue;
  }

  Future<void> _start() async {
    if (!_foreground || _busy || !_validIdentity || !RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id.text.trim())) return;
    final pendingStop = _stop();
    final requested = _generation;
    await pendingStop;
    if (!mounted || !_foreground || _busy || requested != _generation) return;
    final generation = ++_generation;
    setState(() { _busy = true; events.clear(); });
    _deadline = Timer(const Duration(seconds: 45), () { _log('watchdog'); unawaited(_stop()); });
    try {
      final controller = WebViewController();
      setState(() => _controller = controller);
      bool current() => mounted && _foreground && generation == _generation;
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!current()) return;
      await controller.addJavaScriptChannel('SameeriPreview', onMessageReceived: (message) {
        if (!current()) return;
        final event = message.message;
        _log(event);
        if (event == 'playing') {
          final r = _runtime!.evaluate('6*7');
          _log('concurrent arithmetic=${!r.isError && r.stringResult.trim() == '42'}');
        }
        if (event == 'ended' || event == 'limit' || event == 'autoplayBlocked' ||
            event == 'hidden' || event == 'timeout' || event.startsWith('error:')) {
          unawaited(_stop());
        }
      });
      if (!current()) return;
      // Actual registered application identity, supplied by the tester.
      final origin = 'https://${identity.toLowerCase()}';
      await controller.loadHtmlString(_html(id.text.trim(), origin), baseUrl: '$origin/');
    } catch (_) {
      if (mounted && generation == _generation) { _log('nativeError'); await _stop(); }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) unawaited(_stop());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final previous = _controller;
    _controller = null;
    ++_generation;
    _deadline?.cancel();
    if (previous != null) unawaited(previous.dispose());
    id.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('ERI stage 10 — QuickJS-NG probe')),
    body: LayoutBuilder(builder: (context, constraints) {
      final fits = constraints.maxWidth >= 520 && constraints.maxHeight >= 450;
      if (!fits && _busy) {
        WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(_stop()); });
      }
      return Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: TextField(
          controller: id, enabled: !_busy,
          decoration: const InputDecoration(labelText: 'YouTube video ID (11 characters)'))),
        Wrap(spacing: 12, children: [
          FilledButton(onPressed: fits && !_busy && _validIdentity ? _start : null,
            child: const Text('Start muted autoplay')),
          OutlinedButton(onPressed: _busy ? _stop : null, child: const Text('Stop / release')),
        ]),
        if (!_validIdentity) const Text('Set SAMEERI_APP_ID to the real registered application ID.'),
        if (fits)
          SizedBox(width: 480, height: 270,
            child: _controller == null
              ? const ColoredBox(color: Colors.black12, child: Center(child: Text('Static image fallback')))
              : WebViewWidget(key: ValueKey(_generation), controller: _controller!)),
        Expanded(child: ListView(children: [for (final e in events) Text(e)])),
      ]);
    }),
  );
}

String _html(String video, String origin) => '''
<!doctype html><html><head><meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>html,body,#player{width:100%;height:100%;margin:0;background:#111;overflow:hidden}</style>
</head><body><div id="player"></div><script>
const videoId=${jsonEncode(video)}, appOrigin=${jsonEncode(origin)};
let player, ready=false, started=false, stopped=false, deadline, limit;
function send(e){window.SameeriPreview?.postMessage(e)}
function stopPreview(e){if(stopped)return;stopped=true;clearTimeout(deadline);clearTimeout(limit);try{player?.destroy()}catch(_){}send(e)}
function attempt(){if(stopped||started||!ready||document.hidden)return;started=true;player.mute();player.playVideo()}
window.onYouTubeIframeAPIReady=()=>{if(stopped)return;
 player=new YT.Player('player',{videoId,playerVars:{autoplay:0,controls:1,playsinline:1,origin:appOrigin},events:{
 onReady:e=>{ready=true;send('ready');attempt()},
 onStateChange:e=>{if(stopped)return;if(e.data===YT.PlayerState.PLAYING){clearTimeout(deadline);send('playing');if(!limit)limit=setTimeout(()=>stopPreview('limit'),30000)}
 if(e.data===YT.PlayerState.ENDED)stopPreview('ended')},
 onError:e=>stopPreview('error:'+e.data),onAutoplayBlocked:()=>stopPreview('autoplayBlocked')
 }});
};
document.addEventListener('visibilitychange',()=>{if(document.hidden)stopPreview('hidden');else attempt()});
window.addEventListener('pagehide',()=>stopPreview('hidden'));
deadline=setTimeout(()=>stopPreview('timeout'),12000);
const script=document.createElement('script');script.src='https://www.youtube.com/iframe_api';script.onerror=()=>stopPreview('error:api');document.head.appendChild(script);
</script></body></html>''';
