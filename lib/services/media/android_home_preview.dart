import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'preview_recovery.dart';
import 'preview_player.dart';
import 'preview_session.dart';
import 'youtube_preview_player.dart';

bool get homeEmbedAvailable => Platform.isAndroid
    ? !PreviewRecovery.shared.safeMode && !VanguardGuard.shared.protected
    : embeddedYouTubeAvailable;

Future<PreviewSession?> createHomePreviewSession(
  TrailerSource source,
  HomePerformanceProfile profile,
) async {
  if (!Platform.isAndroid) return createDesktopPreviewSession(source, profile);
  if (!homeEmbedAvailable ||
      !profile.autoplay ||
      JiruHubStorage.getSetting(SettingKey.homeYouTubePreview) != true)
    return null;
  final package = await PackageInfo.fromPlatform();
  final host = AndroidHomePreview(package.packageName);
  return PreviewSession(YouTubePreviewPlayer(host), surface: host.surface);
}

/// One WebView per selection. The shared media controller owns the timeout,
/// playback lease, scroll pause, alternative sources and carousel rotation.
class AndroidHomePreview
    implements VisibilityAwareYouTubeHost, PreferredPreviewAudio {
  AndroidHomePreview(this.package);
  final String package;
  final _events = StreamController<PreviewEvent>.broadcast();
  final _video = ValueNotifier<String?>(null);
  InAppWebViewController? _controller;
  Timer? _timer;
  bool _visible = false,
      _playing = false,
      _muted = true,
      _closed = false,
      _ready = false,
      _polling = false;
  int? _last;
  @override
  bool get preferredMuted => !JiruHubStorage.trailerAudio.soundEnabled;
  @override
  Stream<PreviewEvent> get events => _events.stream;

  @override
  Future<void> loadVideo(String videoId) async {
    if (_closed || TrailerAsset.youtube(videoId) == null) {
      throw const TrailerError(TrailerErrorKind.unavailable);
    }
    _video.value = videoId;
  }

  Widget get surface => ValueListenableBuilder<String?>(
    key: ObjectKey(this),
    valueListenable: _video,
    builder: (_, id, child) {
      if (id == null || _closed) return const SizedBox.expand();
      final origin = 'https://$package';
      return InAppWebView(
        initialSettings: InAppWebViewSettings(
          mediaPlaybackRequiresUserGesture: false,
          useShouldOverrideUrlLoading: true,
          allowFileAccess: false,
          allowContentAccess: false,
          thirdPartyCookiesEnabled: false,
        ),
        initialData: InAppWebViewInitialData(
          baseUrl: WebUri('$origin/'),
          data:
              '''
<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
<style>html,body,#player{margin:0;width:100%;height:100%;border:0;background:#000}</style>
<div id="player"></div>
<script>
let player, ready=false, failed=false, retried=false, requested=false;
function onYouTubeIframeAPIReady(){
 player=new YT.Player('player',{host:'https://www.youtube-nocookie.com',videoId:'$id',
 playerVars:{origin:'$origin',playsinline:1,rel:0,fs:0,controls:1},
 events:{onReady:()=>{ready=true},onError:()=>{failed=true},
 onAutoplayBlocked:()=>{if(requested && !retried){retried=true;player.mute();player.playVideo()}}}});
}
function statusCode(){return failed?-3:ready?player.getPlayerState():-2}
</script><script src="https://www.youtube.com/iframe_api"></script>''',
        ),
        shouldOverrideUrlLoading: (_, a) async =>
            a.isForMainFrame && a.request.url.toString() != '$origin/'
            ? NavigationActionPolicy.CANCEL
            : NavigationActionPolicy.ALLOW,
        onWebViewCreated: (c) {
          if (_closed) return;
          _controller = c;
          _ready = false;
          _last = null;
          _timer?.cancel();
          _timer = Timer.periodic(
            const Duration(milliseconds: 300),
            (_) => _poll(),
          );
        },
      );
    },
  );

  Future<void> _poll() async {
    if (_polling || _closed) return;
    _polling = true;
    try {
      final code = await _controller?.evaluateJavascript(
        source: "typeof statusCode==='function'?statusCode():-2",
      );
      if (_closed || code is! num || code == -2 || code == _last) return;
      _last = code.toInt();
      if (code == -3) {
        _fail();
        return;
      }
      if (!_ready) {
        _ready = true;
        _events.add(const PreviewEvent(PreviewEventType.ready));
        await _audio();
        await _sync();
        return;
      }
      final type = switch (_last) {
        0 => PreviewEventType.completed,
        1 => PreviewEventType.playing,
        2 => PreviewEventType.paused,
        3 => PreviewEventType.buffering,
        _ => null,
      };
      if (type != null && !_closed) _events.add(PreviewEvent(type));
    } catch (_) {
      _fail();
    } finally {
      _polling = false;
    }
  }

  void _fail() {
    _timer?.cancel();
    if (!_closed) {
      _events.add(
        const PreviewEvent.failure(TrailerError(TrailerErrorKind.playback)),
      );
    }
  }

  Future<void> _execute(String command) async {
    if (_ready && !_closed) {
      try {
        await _controller?.evaluateJavascript(source: command);
      } catch (_) {
        _fail();
      }
    }
  }

  Future<void> _sync() => _execute(
    _visible && _playing
        ? 'requested=true;player.playVideo()'
        : 'requested=false;player.pauseVideo()',
  );
  Future<void> _audio() => _execute(
    _muted
        ? 'player.mute()'
        : 'player.setVolume(${JiruHubStorage.trailerAudio.volume});player.unMute()',
  );
  @override
  Future<void> setMuted(bool muted) {
    _muted = muted;
    return _audio();
  }

  @override
  Future<void> setVisible(bool visible) {
    _visible = visible;
    return _sync();
  }

  @override
  Future<void> play() {
    _playing = true;
    return _sync();
  }

  @override
  Future<void> pause() {
    _playing = false;
    return _sync();
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    await _execute('player.stopVideo()');
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _controller = null;
    _video.dispose();
    await _events.close();
  }
}
