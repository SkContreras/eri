import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_core/webview_core.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/home_trailer_audio.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/models/trailer_asset.dart' show TrailerSource;
import 'package:jiruhub/models/trailer_error.dart';
import 'preview_player.dart';
import 'preview_native_health.dart';
import 'preview_progress_watch.dart';
import 'preview_circuit_breaker.dart';
import 'preview_recovery.dart';
import 'desktop_release_webview_events.dart';
import 'preview_diagnostics.dart';
import 'youtube_preview_player.dart';
import 'youtube_bridge_protocol.dart';

/// Windows requires an explicit composition-controller acknowledgement.
class _PreviewWebViewController extends WebViewController {
  _PreviewWebViewController() {
    DesktopReleaseWebViewEvents.register(this);
  }
  final nativeCreated = Completer<void>();
  late final PreviewNativeHealth health;

  void bind(void Function(TrailerError) failure) {
    health = PreviewNativeHealth(controllerId, _ready, failure,
      probeRenderer: () async => !isDisposed && nativeCreated.isCompleted &&
          await evaluateJavaScript('true') == 'true',
    )..attach();
  }

  void _ready() {
    if (isDisposed || nativeCreated.isCompleted) return;
    super.handleViewCreated(controllerId);
    nativeCreated.complete();
  }

  @override
  Future<void> dispose() async {
    health.detach();
    DesktopReleaseWebViewEvents.unregister(controllerId);
    await super.dispose();
  }

  @override
  void handleViewCreated(int id) {
    if (!Platform.isWindows && id == controllerId) _ready();
  }
}

/// Dedicated player for the packaged YouTube document. The Linux WebKit
/// adapter identifies it by its single channel and navigation delegate.
class WebViewCoreYouTubeHost implements ReusableYouTubePreviewHost, VisibilityAwareYouTubeHost, PreferredPreviewAudio, YouTubeMusicPlayback, ConfigurablePreviewDuration {
  WebViewCoreYouTubeHost._(this._controller, this.origin, this._limitMs, this._nonce, this._html, this._music);
  final _PreviewWebViewController _controller;
  final String _html;
  final String origin;
  int? _limitMs;
  @override
  void setPreviewLimit(Duration? limit) => _limitMs = limit?.inMilliseconds;
  final String _nonce;
  final bool _music;
  final _events = StreamController<PreviewEvent>.broadcast();
  late final _progress = PreviewProgressWatch(() {
    if (_disposed || !_visible || _active == null) return;
    _controller.health.timeout(NativeStage.playbackProgress);
  });
  final _timeline = StreamController<YouTubeTimeline>.broadcast();
  @override
  Stream<YouTubeTimeline> get timeline => _timeline.stream;
  final _bridge = Completer<void>();
  int _generation = 0;
  int? _active;
  int? _loadedGeneration;
  String? _expectedVideoId;
  bool _disposed = false;
  bool _trustedDocument = true;
  bool _visible = false;
  bool _ready = false;
  bool _playRequested = false;
  bool _started = false;
  bool _waitingForInteraction = false;
  int? _audioGeneration;
  int? _stopGeneration;
  Completer<void>? _stopAck;
  @override
  bool get preferredMuted => !_music && JiruHubStorage.trailerAudio.muted;

  void _saveAudio(HomeTrailerAudio audio) {
    if (_music || JiruHubStorage.trailerAudio == audio) return;
    unawaited(JiruHubStorage.setSetting(SettingKey.homeTrailerAudio, audio.toMap())
      .catchError((Object _) {}));
  }
  bool _bridgeReady = false;
  bool _htmlRequested = false;
  bool _handshakeConfirmed = false;
  Completer<TrailerError?>? _resetAck;
  int? _resetGeneration;
  bool _reuseFailed = false;

  @override
  bool get supportsReuse => !_disposed && _trustedDocument && _handshakeConfirmed && !_reuseFailed;
  Future<void> _queue = Future.value();
  Future<void>? _disposeWork;
  static const _channel = 'SameeriPreview';

  /// Configure before mounting the widget so no untrusted navigation or
  /// channel registration races the initial native document.
  static Future<WebViewCoreYouTubeHost> prepare({
    required String origin, required HomePerformanceProfile profile,
    bool music = false,
  }) async {
    if (!YouTubeBridgeCommand.validOrigin(origin) || (!music && (!profile.autoplay ||
        profile.previewLimit <= Duration.zero ||
        profile.previewLimit > const Duration(seconds: 30)))) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
    if (VanguardGuard.shared.blockNow || PreviewRecovery.shared.safeMode ||
        !PreviewCircuitBreaker.shared.allows(TrailerSource.youtube)) {
      throw const TrailerError(TrailerErrorKind.circuitOpen);
    }
    PreviewDiagnostics.trace(PreviewTraceStage.nativePrepare);
    final random = Random.secure();
    final nonce = List.generate(32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final template = await rootBundle.loadString(YouTubePreviewPlayer.htmlAsset);
    PreviewDiagnostics.trace(PreviewTraceStage.assetLoaded);
    const marker = '__SAMEERI_DOCUMENT_NONCE__';
    if (marker.allMatches(template).length != 1) {
      throw const TrailerError(TrailerErrorKind.unavailable);
    }
    final html = template.replaceFirst(marker, nonce);
    if (VanguardGuard.shared.blockNow) {
      throw const TrailerError(TrailerErrorKind.circuitOpen);
    }
    final controller = _PreviewWebViewController();
    final host = WebViewCoreYouTubeHost._(controller, origin,
      profile.previewLimit.inMilliseconds, nonce, html, music);
    controller.bind((error) {
      host._nativeFailure = error;
      host._rejectDocument(error: error);
    });
    final policy = YouTubePreviewNavigation(origin);
    try {
      await controller.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          // WebView Core 1.1.0 Linux reports iframe navigation actions as
          // main-frame actions. Permit only the exact active embed URL;
          // actual top-level load callbacks still invalidate the document.
          final allowed = policy.allows(request.url,
            mainFrame: request.isMainFrame, initial: !host._bridgeReady) ||
            (Platform.isLinux && host._handshakeConfirmed && host._active != null &&
              host._expectedVideoId != null &&
              policy.allowsActiveEmbed(request.url, host._expectedVideoId!));
          PreviewDiagnostics.trace(PreviewTraceStage.navigationDecision, allowed: allowed, mainFrame: request.isMainFrame);
          return allowed ? NavigationDecision.navigate : NavigationDecision.prevent;
        },
        onPageStarted: (url) {
          PreviewDiagnostics.trace(PreviewTraceStage.pageStarted);
          if (!policy.allows(url, mainFrame: true, initial: !host._bridgeReady)) {
            host._rejectDocument();
          }
        },
        onPageFinished: (url) {
          PreviewDiagnostics.trace(PreviewTraceStage.pageFinished);
        },
        onWebResourceError: (error) {
          PreviewDiagnostics.trace(PreviewTraceStage.resourceError, mainFrame: error.isForMainFrame);
          if (error.isForMainFrame == true) host._rejectDocument();
        },
      ));
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.enableZoom(false);
      await controller.addJavaScriptChannel(_channel,
        onMessageReceived: (message) => host._receive(message.message));
      PreviewDiagnostics.trace(PreviewTraceStage.channelRegistered);
      if (VanguardGuard.shared.blockNow) {
        throw const TrailerError(TrailerErrorKind.circuitOpen);
      }
      return host;
    } catch (_) {
      PreviewDiagnostics.trace(PreviewTraceStage.nativePrepareFailed);
      try { await host.dispose(); } catch (_) {}
      throw const TrailerError(TrailerErrorKind.infrastructure);
    }
  }

  Widget get surface => WebViewWidget(
    key: ValueKey<int>(_controller.controllerId), controller: _controller);

  TrailerError? _nativeFailure;
  NativeStage? _waitingFor;

  Future<void> _connectBridge() async {
    if (_handshakeConfirmed) return;
    PreviewDiagnostics.trace(PreviewTraceStage.nativeWait);
    _waitingFor = NativeStage.nativeWait;
    // Includes the real WebView2 cold start. Bound the whole setup separately.
    await _controller.nativeCreated.future.timeout(const Duration(seconds: 7));
    if (_disposed || !_trustedDocument) {
      throw const TrailerError(TrailerErrorKind.infrastructure);
    }
    PreviewDiagnostics.trace(PreviewTraceStage.nativeCreated);
    if (!_htmlRequested) {
      _htmlRequested = true;
      PreviewDiagnostics.trace(PreviewTraceStage.htmlLoadStart);
      _waitingFor = NativeStage.htmlLoad;
      await _controller.loadHtmlString(_html, baseUrl: '$origin/')
          .timeout(const Duration(seconds: 2));
      PreviewDiagnostics.trace(PreviewTraceStage.htmlLoadReturned);
    }
    PreviewDiagnostics.trace(PreviewTraceStage.bridgeWait, generation: _active, ready: _bridgeReady);
    if (PreviewDiagnostics.terminalEnabled) unawaited(_probeDocument());
    _waitingFor = NativeStage.bridgeWait;
    await _bridge.future.timeout(const Duration(seconds: 5));
    if (_disposed || !_trustedDocument || !_bridgeReady) {
      throw const TrailerError(TrailerErrorKind.infrastructure);
    }
    // The nonce is generated locally, never sourced from a bridge message.
    _waitingFor = NativeStage.acknowledge;
    final result = await _controller.evaluateJavaScript(
      "window.SameeriPreviewBridge.acknowledge('$_nonce')")
        .timeout(const Duration(seconds: 2));
    if (result != 'true' || _disposed || !_trustedDocument) {
      throw const TrailerError(TrailerErrorKind.infrastructure);
    }
    _handshakeConfirmed = true;
    PreviewDiagnostics.trace(PreviewTraceStage.handshakeConfirmed);
  }
  // Observational only: no navigation, no player commands and no raw values
  // printed. Run alongside the existing handshake deadline.
  Future<void> _probeDocument() async {
    for (var attempt = 1; attempt <= 3; attempt++) {
      if (_disposed || !_trustedDocument || _bridgeReady) return;
      await Future<void>.delayed(Duration(milliseconds: attempt == 1 ? 150 : 700));
      if (_disposed || !_trustedDocument || _bridgeReady) return;
      try {
        final arithmetic = await _controller.evaluateJavaScript('2 + 2')
            .timeout(const Duration(milliseconds: 500));
        if (_disposed || !_trustedDocument || _bridgeReady) return;
        final title = await _controller.getTitle()
            .timeout(const Duration(milliseconds: 500));
        if (_disposed || !_trustedDocument || _bridgeReady) return;
        final result = await _controller.evaluateJavaScript("""
          (() => {
            const channel = window.SameeriPreview;
            const present = !!channel && typeof channel.postMessage === 'function';
            let sent = false;
            if (present && document.title === 'Sameeri — YouTube preview') {
              try {
                channel.postMessage(JSON.stringify({type:'diagnosticProbe',nonce:'$_nonce'}));
                sent = true;
              } catch (_) {}
            }
            return JSON.stringify({
              state: document.readyState,
              channel: present,
              script: typeof window.SameeriPreviewBridge === 'object',
              sent: sent,
              width: document.documentElement.clientWidth,
              height: document.documentElement.clientHeight
            });
          })()
        """).timeout(const Duration(milliseconds: 600));
        if (_disposed || !_trustedDocument) return;
        final decoded = jsonDecode(result ?? 'null');
        final data = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
        PreviewDiagnostics.trace(PreviewTraceStage.documentProbe, attempt: attempt,
          arithmetic: arithmetic == '4', titleMatches: title == 'Sameeri — YouTube preview',
          documentState: data['state'] is String ? data['state'] as String : 'unavailable',
          channelPresent: data['channel'] == true, scriptPresent: data['script'] == true,
          probeSent: data['sent'] == true,
          width: data['width'] is int ? data['width'] as int : null,
          height: data['height'] is int ? data['height'] as int : null);
      } catch (_) {
        PreviewDiagnostics.trace(PreviewTraceStage.documentProbe, attempt: attempt,
          documentState: 'unavailable');
      }
    }
  }

  @override
  Stream<PreviewEvent> get events => _events.stream;

  void _emit(PreviewEvent event) {
    if (!_disposed) _events.add(event);
  }

  void _rejectDocument({
    TrailerError error = const TrailerError(TrailerErrorKind.infrastructure),
  }) {
    if (_disposed || !_trustedDocument) return;
    PreviewDiagnostics.trace(PreviewTraceStage.documentRejected);
    _trustedDocument = false;
    _active = null;
    _emit(PreviewEvent.failure(error));
    // No outbound JS is executed against a document we no longer trust.
    unawaited(dispose().catchError((Object _) {}));
  }

  void _receive(String raw) {
    if (_disposed || !_trustedDocument) return;
    if (PreviewDiagnostics.terminalEnabled && _htmlRequested &&
        raw == jsonEncode({'type':'diagnosticProbe','nonce':_nonce})) {
      PreviewDiagnostics.trace(PreviewTraceStage.probeChannelReceived);
      return;
    }
    final result = YouTubeBridgeMessage.inspect(raw, expectedNonce: _nonce);
    final msg = result.message;
    if (msg == null) {
      final generation = result.authenticatedGeneration;
      final resetAck = generation == _resetGeneration ? _resetAck : null;
      if (generation != null &&
          (generation == _active || resetAck != null && !resetAck.isCompleted)) {
        const error = TrailerError(TrailerErrorKind.protocolError);
        PreviewDiagnostics.trace(PreviewTraceStage.bridgeProtocolError, generation: generation);
        if (resetAck != null && !resetAck.isCompleted) resetAck.complete(error);
        _rejectDocument(error: error);
      } else {
        PreviewDiagnostics.trace(PreviewTraceStage.bridgeRejected);
      }
      return;
    }
    PreviewDiagnostics.trace(PreviewTraceStage.bridgeMessage, generation: msg.generation,
      bridgeType: msg.type, code: msg.value is int ? msg.value as int : null);
    if (msg.type == 'bridgeReady') {
      if (!_htmlRequested) return;
      if (!_bridgeReady && !_bridge.isCompleted) {
        _bridgeReady = true;
        _bridge.complete();
      }
      return;
    }
    if (msg.type == 'resetDone') {
      final ack = _resetAck;
      if (msg.generation == _resetGeneration && ack != null && !ack.isCompleted) ack.complete();
      return;
    }
    if (!_handshakeConfirmed) return;
    // Accept the final audio snapshot during acknowledged teardown, but
    // never allow a prior generation to override a newly loaded trailer.
    if (msg.type == 'audioChanged') {
      if (!_music && msg.generation == _audioGeneration && msg.value is HomeTrailerAudio) {
        _saveAudio(msg.value as HomeTrailerAudio);
      }
      return;
    }
    if (msg.type == 'stopped' && msg.generation == _stopGeneration) {
      final ack = _stopAck;
      if (ack != null && !ack.isCompleted) ack.complete();
      return;
    }
    if (msg.generation != _active) return;
    if (msg.type == 'ended' || msg.type == 'stopped' ||
        msg.type == 'error' || msg.type == 'autoplayBlocked' ||
        (msg.type == 'stateChanged' && (msg.value == 2 || msg.value == 3))) {
      _progress.stop();
    }
    switch (msg.type) {
      case 'timeline':
        if (_ready && _visible) {
          final time = msg.value as YouTubeTimeline;
          if (_music) {
            _timeline.add(time);
          } else {
            _progress.progress(time.position);
          }
        }
        break;
      case 'loading':
        _emit(const PreviewEvent(PreviewEventType.loading));
        break;
      case 'ready':
        if (_ready) return;
        _ready = true;
        _emit(const PreviewEvent(PreviewEventType.ready));
        break;
      case 'stateChanged':
        if (msg.value == 1) {
          if (!_ready || !_visible ||
              (!_music && !_playRequested && !_started && !_waitingForInteraction)) return;
          _started = true;
          _waitingForInteraction = false;
          if (!_music) _progress.playing();
          _emit(const PreviewEvent(PreviewEventType.playing));
        } else if (msg.value == 2 && (_started || _music)) {
          _playRequested = false;
          _emit(const PreviewEvent(PreviewEventType.paused));
        }
        else if (msg.value == 3 && _ready && _visible && (_playRequested || _started)) {
          _emit(const PreviewEvent(PreviewEventType.buffering));
        }
        // The HTML emits a separate ended event.
        break;
      case 'ended':
        _active = null;
        _expectedVideoId = null;
        _emit(const PreviewEvent(PreviewEventType.completed));
        break;
      case 'stopped':
        _active = null;
        _expectedVideoId = null;
        _emit(const PreviewEvent(PreviewEventType.stopped));
        break;
      case 'autoplayBlocked':
        if (_ready && _visible) {
          _playRequested = false;
          _waitingForInteraction = true;
          _emit(const PreviewEvent(PreviewEventType.interactionRequired));
        }
        break;
      case 'error':
        _active = null;
        _expectedVideoId = null;
        final code = msg.value;
        final kind = code == 'loadTimeout' ? TrailerErrorKind.loadTimeout :
          (code == 101 || code == 150 || code == 153 || code == 100 ||
           code == 'autoplayBlocked') ? TrailerErrorKind.unavailable : TrailerErrorKind.playback;
        _emit(PreviewEvent.failure(TrailerError(kind, code: code)));
        break;
    }
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final work = _queue.then((_) => action());
    _queue = work.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return work;
  }

  Future<void> _send(YouTubeBridgeCommand command) async {
    if (_disposed || !_trustedDocument || !_handshakeConfirmed) return;
    PreviewDiagnostics.trace(PreviewTraceStage.commandStart, generation: _active);
    await _controller.runJavaScript(command.javascript).timeout(const Duration(seconds: 2));
    PreviewDiagnostics.trace(PreviewTraceStage.commandDone, generation: _active);
  }

  @override
  Future<void> loadVideo(String videoId) async {
    if (_disposed || !_trustedDocument || _reuseFailed || _active != null) {
      throw const TrailerError(TrailerErrorKind.unavailable);
    }
    final generation = ++_generation;
    _audioGeneration = generation;
    final command = _music
        ? YouTubeBridgeCommand.loadMusic(generation, videoId, origin)
        : YouTubeBridgeCommand.load(generation, videoId, origin, _limitMs,
            audio: JiruHubStorage.trailerAudio);
    _active = generation;
    _expectedVideoId = videoId;
    _ready = false;
    _started = false;
    _waitingForInteraction = false;
    _playRequested = false;
    try {
      await _connectBridge();
      _waitingFor = null;
      PreviewDiagnostics.trace(PreviewTraceStage.bridgeConnected, generation: generation, ready: _bridgeReady);
      await _enqueue(() async {
        if (_active != generation || _disposed) return;
        await _send(command);
        if (_active == generation && !_disposed) {
          _loadedGeneration = generation;
          await _send(YouTubeBridgeCommand.visibility(generation, _visible));
        }
      });
    } on TimeoutException {
      final stage = _waitingFor;
      if (stage != null && !_disposed) _controller.health.timeout(stage);
      PreviewDiagnostics.trace(PreviewTraceStage.bridgeTimeout, generation: generation, ready: _bridgeReady);
      if (_active == generation) await stop();
      throw _nativeFailure ?? TrailerError(_bridgeReady ? TrailerErrorKind.loadTimeout : TrailerErrorKind.infrastructure);
    } on TrailerError {
      if (_active == generation) await stop();
      if (_nativeFailure != null) throw _nativeFailure!;
      rethrow;
    } catch (_) {
      if (_active == generation) await stop();
      throw const TrailerError(TrailerErrorKind.infrastructure);
    }
  }

  /// Only trusted Flutter layout/lifecycle code may call this. Never accept
  /// a visibility assertion from the web channel.
  @override
  Future<void> setVisible(bool visible) {
    PreviewDiagnostics.trace(PreviewTraceStage.hostVisibility, visible: visible, generation: _active);
    _visible = visible;
    if (!visible) _progress.stop();
    final generation = _active;
    // Flutter can report visibility while the bridge handshake is still
    // running. Remember it, but do not send commands before load is accepted.
    if (generation == null || !_handshakeConfirmed ||
        _loadedGeneration != generation) return Future.value();
    return _enqueue(() async {
      if (_active == generation && _loadedGeneration == generation && !_disposed) {
        await _send(YouTubeBridgeCommand.visibility(generation, _visible));
      }
    });
  }

  @override
  Future<void> play() {
    final generation = _active;
    if (generation == null) return Future.value();
    PreviewDiagnostics.trace(PreviewTraceStage.hostPlay, generation: generation, visible: _visible, ready: _ready);
    _playRequested = true;
    return _enqueue(() async {
      if (_active == generation && _playRequested) {
        await _send(YouTubeBridgeCommand.play(generation));
      }
    });
  }

  @override
  Future<void> pause() {
    _playRequested = false;
    final generation = _active;
    return _enqueue(() async {
      if (generation != null && _active == generation) {
        await _send(YouTubeBridgeCommand.pause(generation));
      }
    });
  }

  @override
  Future<void> setMuted(bool muted) {
    final generation = _active;
    return _enqueue(() async {
      if (generation != null && _active == generation) {
        await _send(YouTubeBridgeCommand.mute(generation, muted));
      }
    });
  }

  @override
  Future<void> seek(Duration position) {
    final generation = _active;
    return _enqueue(() async {
      if (_music && generation != null && _active == generation && _ready) {
        await _send(YouTubeBridgeCommand.seek(generation, position));
      }
    });
  }

  /// A generation-specific acknowledgement proves the iframe was removed.
  /// A lost acknowledgement makes this document permanently non-reusable.
  @override
  Future<void> resetForReuse() {
    if (!supportsReuse || _generation == 0) {
      return Future.error(const TrailerError(TrailerErrorKind.unavailable));
    }
    final generation = _generation;
    _progress.stop();
    _expectedVideoId = null;
    _active = null;
    _ready = false;
    _started = false;
    _waitingForInteraction = false;
    _playRequested = false;
    return _enqueue(() async {
      if (!supportsReuse || generation != _generation) {
        throw const TrailerError(TrailerErrorKind.unavailable);
      }
      final ack = Completer<TrailerError?>();
      _resetAck = ack;
      _resetGeneration = generation;
      try {
        await _send(YouTubeBridgeCommand.reset(generation));
        final error = await ack.future.timeout(const Duration(seconds: 2));
        if (error != null) throw error;
        if (_disposed || !_trustedDocument) {
          throw const TrailerError(TrailerErrorKind.unavailable);
        }
      } catch (_) {
        _reuseFailed = true;
        rethrow;
      } finally {
        _resetAck = null;
        _resetGeneration = null;
      }
    });
  }

  @override
  Future<void> stop() {
    final generation = _active;
    _progress.stop();
    _expectedVideoId = null;
    _active = null; // Synchronous invalidation before asynchronous teardown.
    _visible = false;
    _playRequested = false;
    return _enqueue(() async {
      if (generation == null || !_handshakeConfirmed || _disposed || !_trustedDocument) return;
      // The HTML publishes its last audio sample before the stopped event.
      // Give that authenticated acknowledgement time to reach storage before
      // native disposal; this bounded wait never replaces native teardown.
      final ack = Completer<void>();
      _stopAck = ack;
      _stopGeneration = generation;
      try {
        await _send(YouTubeBridgeCommand.stop(generation));
        await ack.future.timeout(const Duration(milliseconds:500));
      } on TimeoutException {
        // Still dispose the native player even if the document vanished.
      } finally {
        _stopAck = null;
        _stopGeneration = null;
        _audioGeneration = null;
      }
    });
  }

  @override
  Future<void> dispose() {
    if (_disposeWork != null) return _disposeWork!;
    _disposed = true;
    _audioGeneration = null;
    final stopAck = _stopAck;
    if (stopAck != null && !stopAck.isCompleted) stopAck.complete();
    _progress.stop();
    _expectedVideoId = null;
    _active = null;
    _visible = false;
    if (!_controller.nativeCreated.isCompleted) _controller.nativeCreated.complete();
    if (!_bridge.isCompleted) _bridge.complete();
    final ack = _resetAck;
    if (ack != null && !ack.isCompleted) ack.complete();
    return _disposeWork = _enqueue(() async {
      try {
        if (_bridgeReady && _trustedDocument && _generation > 0) {
          await _controller.runJavaScript(YouTubeBridgeCommand.dispose(_generation).javascript)
            .timeout(const Duration(seconds: 2));
        }
      } catch (_) {} finally {
        try {
          await _controller.removeJavaScriptChannel(_channel).timeout(const Duration(seconds: 2));
        } catch (_) {}
        try { await _controller.dispose(); }
        finally {
          await Future.wait([_events.close(), _timeline.close()]);
        }
      }
    });
  }
}
