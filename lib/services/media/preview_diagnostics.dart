import 'dart:convert';
import 'dart:io';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/models/featured_media_state.dart';
import 'package:jiruhub/utils/log.dart';

enum PreviewDiagnosticEvent {
  selection, stateChanged, initializing, ready, playbackStarted, durationLimit,
  failure, staticArtwork, released, releaseFailed, circuitBlocked,
  alternative, providerQuery, providerLimited, providerFailed,
}
enum PreviewDiagnosticProvider { anilist, tmdb, jikan, animeThemes }

/// No arbitrary strings, exceptions, stack traces, URLs, IDs, request bodies
/// or credentials are accepted. Existing log sink retains its opt-in policy.
enum PreviewTraceStage {
  manualRequested, visibility, windowCheck, geometryRejected,
  releaseEventHandler, nativeEventReceived, pageFinished, documentProbe, probeChannelReceived, probeVideoOverride,
  nativeWait, nativeCreated, handshakeConfirmed,
  nativePrepare, assetLoaded, navigationDecision, pageStarted, resourceError,
  channelRegistered, htmlLoadStart, htmlLoadReturned, nativePrepareFailed,
  documentRejected, bridgeRejected, bridgeProtocolError, bridgeMessage, bridgeWait, bridgeConnected,
  bridgeTimeout, commandStart, commandDone, hostVisibility, hostPlay,
  sessionCreate, sessionCreated, surfaceAttached, muteStart, loadStart,
  loadDone, playStart, playDone, controllerTimeout, controllerException,
}

class PreviewDiagnostics {
  static final _clock = Stopwatch()..start();
  static final bool terminalEnabled =
      Platform.environment['SAMEERI_TRAILER_DEBUG'] == '1';

  // Only typed, allowlisted diagnostic data; never print raw bridge payloads.
  static void trace(PreviewTraceStage stage, {
    bool? visible, bool? nativeVisible, bool? active, bool? focused,
    bool? mainFrame, bool? allowed, bool? ready, bool? hasSurface,
    bool? blocked, int? generation, int? width, int? height,
    int? code, String? bridgeType, String? nativeMethod, int? progress,
    bool? arithmetic, bool? titleMatches, bool? channelPresent, bool? scriptPresent,
    bool? probeSent, String? documentState, int? attempt,
  }) {
    if (!terminalEnabled) return;
    stdout.writeln('[TrailerDebug] ${jsonEncode(<String, Object>{
      'ms': _clock.elapsedMilliseconds, 'stage': stage.name,
      if (visible != null) 'visible': visible,
      if (nativeVisible != null) 'nativeVisible': nativeVisible,
      if (active != null) 'active': active,
      if (focused != null) 'focused': focused,
      if (mainFrame != null) 'mainFrame': mainFrame,
      if (allowed != null) 'allowed': allowed,
      if (ready != null) 'ready': ready,
      if (hasSurface != null) 'hasSurface': hasSurface,
      if (blocked != null) 'blocked': blocked,
      if (generation != null) 'generation': generation,
      if (width != null) 'width': width,
      if (height != null) 'height': height,
      if (nativeMethod != null && const {'onViewCreated','onPageStarted','onPageFinished','onUrlChange','onProgress','onNavigationRequest','onWebResourceError','onJavaScriptMessage'}.contains(nativeMethod)) 'nativeMethod': nativeMethod,
      if (progress != null && progress >= 0 && progress <= 100) 'progress': progress,
      if (arithmetic != null) 'arithmetic': arithmetic,
      if (titleMatches != null) 'titleMatches': titleMatches,
      if (channelPresent != null) 'channelPresent': channelPresent,
      if (scriptPresent != null) 'scriptPresent': scriptPresent,
      if (probeSent != null) 'probeSent': probeSent,
      if (documentState != null && const {'loading','interactive','complete','unavailable'}.contains(documentState)) 'documentState': documentState,
      if (attempt != null) 'attempt': attempt,
      if (code != null && const {-1,0,1,2,3,5,100,101,150,153,429}.contains(code)) 'code': code,
      if (bridgeType != null && const {'bridgeReady','resetDone','loading','ready','stateChanged','ended','stopped','error','autoplayBlocked'}.contains(bridgeType)) 'bridgeType': bridgeType,
    })}');
  }

  static Map<String, Object> fields(PreviewDiagnosticEvent event, {
    int? generation, TrailerSource? source, FeaturedMediaState? state,
    TrailerError? error, PreviewDiagnosticProvider? provider,
  }) => {
    'event': event.name,
    if (generation != null) 'generation': generation,
    if (source != null) 'source': source.name,
    if (state != null) 'state': state.name,
    if (provider != null) 'provider': provider.name,
    if (error != null) 'reason': error.reason.name,
    if (error != null && error.code is int && const {2,5,100,101,150,153,429}.contains(error.code))
      'code': error.code as int,
  };

  static void record(PreviewDiagnosticEvent event, {
    int? generation, TrailerSource? source, FeaturedMediaState? state,
    TrailerError? error, PreviewDiagnosticProvider? provider,
  }) {
    final message = '[Preview] ${jsonEncode(fields(event, generation:generation,
      source:source, state:state, error:error, provider:provider))}';
    if (terminalEnabled) stdout.writeln('[TrailerDebug] ms=${_clock.elapsedMilliseconds} $message');
    if (error != null || event == PreviewDiagnosticEvent.releaseFailed) {
      logger.warning(message);
    } else {
      logger.info(message);
    }
  }
}
