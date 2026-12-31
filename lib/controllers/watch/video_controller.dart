import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/media/tv_playback.dart';
import 'package:jiruhub/services/media/tv_video_policy.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/media/mega_playback.dart';
import 'package:jiruhub/services/media/server_choices.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/discord/discord_playback.dart' show DiscordActivity;
import 'package:jiruhub/services/media/episode_activity.dart';
// ignore_for_file: use_build_context_synchronously

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/services/watch_party/playlist.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:dio/dio.dart' show CancelToken;

import 'package:jiruhub/data/providers/aniskip_provider.dart';
import 'package:jiruhub/services/media/episode_cues.dart';
import 'package:jiruhub/services/media/episode_context.dart';
import 'package:dlna_dart/dlna.dart';
import 'package:dlna_dart/xmlParser.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart' hide Response;
import 'package:media_kit/media_kit.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/data/providers/bt_server_provider.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/utils/router.dart';
import 'package:jiruhub/views/dialogs/bt_dialog.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/bt_server.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/data/services/public_video_resolver.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:jiruhub/services/media/episode_subtitles.dart';
import 'package:jiruhub/services/media/viewer_options.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/episode_web_session.dart';
import 'package:jiruhub/services/media/episode_media_info.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/media/episode_video_controller.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/services/media/playback_lifecycle.dart';
import 'package:jiruhub/services/media/torrent_lease.dart';
import 'package:jiruhub/data/services/taste_signal_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/layout.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_sidebar.dart';
import 'package:window_manager/window_manager.dart';
import 'package:path/path.dart' as path;
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/unified_playback_selection.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';

typedef _HlsProbe = ({
  DiscoverCancellation token,
  int generation,
  Future<HlsSourceManifest?> result,
});

class VideoPlayerController extends GetxController {
  final _medals = MedalPlayback(MedalBook.shared);
  int? _medalIndex;
  String _medalId = '';
  String _medalSeries = '';
  FinishedRelease? _medalRelease;

  void _sampleMedals(Duration physical) {
    final i = _progressEpisode;
    final window = playbackWindow;
    if (_closing || _recovering || _qualityChanging || i == null ||
        i != index.value || i < 0 || i >= playList.length ||
        !playbackLease.isActive || !player.state.playing ||
        player.state.buffering || isGettingWatchData.value ||
        (window != null && (!_windowReady || _segmentFinishing))) {
      _medals.reset();
      return;
    }
    if (_medalIndex != i) {
      final key = window?.key ?? canonicalKeys[i] ?? episodeContext?.latestKey?.call(i);
      _medalId = episodeStamp(package:runtime.extension.package,
        detail:detailUrl,group:episodeGroupId,locator:playList[i].url,
        canonical:key);
      _medalSeries = seriesStamp(package:runtime.extension.package, detail:detailUrl,
        root: key == null ? null : episodeContext?.structure?.root.id ?? key.releaseId);
      final release = key == null ? null : episodeContext?.releaseForKey(key);
      _medalRelease = release == null ? null : FinishedRelease.fromCatalog(
        release.id, release.count, finished:release.finished);
      _medalIndex = i;
    }
    _medals.sample(_medalId,
      window?.segment.canonicalPosition(physical.inSeconds) ?? physical.inSeconds,
      window?.binding.canonicalDuration ?? player.state.duration.inSeconds,
      series: _medalSeries,
      release: _medalRelease,
      proof: _party?.medalProof,
      sharedRoom: _party?.active == true && (_party?.people ?? 0) >= 2 &&
          (_party?.phase == PartyPhase.synced || _party?.phase == PartyPhase.hosting));
  }
  final String title;
  final String? cover;
  final DiscordEpisode Function(int)? discordEpisodeFor;
  final EpisodeContext? episodeContext;
  final _activity = EpisodeActivity();
  ValueNotifier<DiscordActivity> get discordActivity=>_activity.discord.activity;

  void _attachActivity() {
    if (isTvEdition) return;
    final i = index.value;
    if (!_hasLocalVideo || !playbackLease.isActive || _nativePlayer == null ||
        i < 0 || i >= playList.length || runtime.extension.nsfw) {
      return;
    }
    _activity.attach(player, () => discordEpisodeFor?.call(i) ?? DiscordEpisode.online(
      title: title, cover: cover, source: playList[i],
      key: canonicalKeys[i], window: playbackWindow, animeId: int.tryParse(anilistID),
    ),animeId: playbackWindow?.key.releaseId ?? canonicalKeys[i]?.releaseId ??
        episodeContext?.releaseAt(i)?.id ?? int.tryParse(anilistID),
      playbackSpeed:()=>currentSpeed.value,
      room:_party,roomChanges:_party?.changes,waiting:()=>_party?.holding==true ||
        (_following && (_party?.phase==PartyPhase.waiting||_party?.waitingForPlayback==true)));
  }
  final List<ExtensionEpisode> playList;
  final String detailUrl;
  final int playIndex;
  final int episodeGroupId;
  final ExtensionService runtime;
  final String anilistID;
  final EpisodePlaybackLease playbackLease;
  final Map<int,CanonicalEpisodeKey> canonicalKeys;
  final Map<int,EpisodeEdition> canonicalEditions;
  final EpisodePlaybackWindow? playbackWindow;
  final Future<bool> Function(CanonicalEpisodeKey)? onSegmentComplete;
  bool get segmented=>playbackWindow!=null;
  bool _windowReady=false,_segmentFinishing=false,_segmentCompleted=false;
  int _lastPhysical=0;
  String _scope(int i)=>jsonEncode([runtime.extension.package,runtime.extension.version,detailUrl,episodeGroupId,playList[i].url]);
  Duration displayPosition(Duration value)=>playbackWindow?.relative(value)??value;
  Duration displayDuration(Duration value)=>playbackWindow==null?value:Duration(seconds:playbackWindow!.segment.length);
  Future<void> _finishWindow()async{
    final window=playbackWindow;
    if(window==null||!_windowReady||_closing||_recovering||_segmentFinishing||_progressEpisode!=playIndex)return;
    _segmentFinishing=true;
    unawaited(_activity.close());
    try{
      await player.pause();
      await EpisodeProgressStore.recordWindow(window,window.segment.end,completed:true);
      _segmentCompleted=true;
      if(!_closing)await onSegmentComplete?.call(window.key);
    }catch(_){if(!_closing)sendMessage(Message(const Text('No se pudo guardar el intervalo.')));}
  }
  ExtensionBangumiWatch? prepared;
  final Set<CanonicalEpisodeKey> recoverableKeys;
  final Future<bool> Function(CanonicalEpisodeKey)? onCatalogRecovery;
  bool _recovering=false;
  DiscoverCancellation? _sourceRequest;
  final switchingSource = ''.obs;
  final switchFailed = false.obs;
  bool _resumedHandoff = false;

  bool get canSwitchExtension => !_closing && !_recovering && !_qualityChanging &&
      !segmented && _party?.active != true && dlnaDevice.value == null && playbackLease.isActive;

  Future<bool> switchExtension({
    String? package,
    ({Duration position, Duration duration})? resume,
  }) async {
    final sources = episodeContext?.sources;
    if (sources == null || !canSwitchExtension || _sourceRequest != null) return false;
    final requested = index.value;
    final generation = _progressLoadGeneration;
    final token = DiscoverCancellation();
    _sourceRequest = token;
    switchFailed.value = false;
    bool current() => !token.cancelled && canSwitchExtension && index.value == requested &&
        generation == _progressLoadGeneration && identical(_sourceRequest,token) &&
        identical(ExtensionUtils.runtimes[runtime.extension.package],runtime) &&
        SearchSourceAccess.canOpen(runtime.extension.package,requireAvailable:true);
    try {
      final prior = sources.previous;
      final local = _hasLocalVideo && _nativePlayer != null;
      final resolving = sources.resolve(
        index:requested,number:watchInfo.numberAt(requested),currentServer:currentServerName.value,
        skipTarget:watchInfo.skipTarget(requested),
        cancellation:token,active:current,released:playbackLease.released,package:package,page:pageFallback,
        position:resume?.position ?? (local ? player.state.position : prior?.position ?? Duration.zero),
        duration:resume?.duration ?? (local ? player.state.duration : prior?.duration ?? Duration.zero),
        onTrying:(name){if(current())switchingSource.value=name;},
      );
      final result = await (Platform.isAndroid && !isTvEdition
          ? resolving.timeout(const Duration(seconds: 21), onTimeout: () {
              token.cancel('Source selection timeout');
              return null;
            })
          : resolving);
      if (!current()) return false;
      if (result != null && sources.replace(result)) {
        _recovering = true;
        _recoveryTimer?.cancel();
        return true;
      }
    } catch (_) {
      // Keep the existing player alive if the requested extension fails.
    } finally {
      if (identical(token,_sourceRequest)) {
        _sourceRequest = null;
        if (!_closing) switchingSource.value = '';
      }
    }
    if (package != null && !_closing && !token.cancelled) switchFailed.value = true;
    return false;
  }

  Timer? _recoveryTimer;
  Future<void> _requestCatalogRecovery()async{
    final key=canonicalKeys[index.value];
    final callback=onCatalogRecovery;
    if(_closing||_recovering||_party?.active==true||key==null||callback==null||!recoverableKeys.contains(key)||dlnaDevice.value!=null)return;
    _recovering=true;
    _recoveryTimer?.cancel();
    try{
      await _recordEpisodeProgress();
      if(_closing)return;
      if(await callback(key))return;
    }catch(_){}
    _recovering=false;
  }
  final _failedMirrors = <String>{};
  final _stall = EpisodeStallMonitor();
  final _episodeEnd = EpisodeEndGuard();
  bool _retryingInterruption = false;
  String? _interruptionNotice;

  bool get interrupted => !segmented && _hasLocalVideo &&
      player.state.completed && !_episodeEnd.reached(player.state);

  Future<void> retryInterrupted() async {
    if (_retryingInterruption || !interrupted) return;
    _retryingInterruption = true;
    try {
      // Native play() after EOF restarts at zero. Reload this episode and
      // let the regular resume path restore the saved position or host clock.
      final server = currentServerName.value;
      await retryEpisode(EpisodeEngine.native,
          server: availableServers.containsKey(server) ? server : null);
    } finally {
      _retryingInterruption = false;
    }
  }

  bool get _canRecoverServer => _hasLocalVideo && canTryNative && !segmented &&
      !_recovering && _sourceRequest == null &&
      _party?.active != true && playbackLease.isActive && !player.state.completed &&
      identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) &&
      SearchSourceAccess.canOpen(runtime.extension.package);

  void _scheduleCatalogRecovery() {
    if (_closing || _recovering || _sourceRequest != null || !_hasLocalVideo || player.state.completed ||
        _recoveryTimer?.isActive == true) {
      return;
    }
    final start = player.state.position, generation = _progressLoadGeneration;
    final session = _qualitySession;
    final wasPlaying = player.state.playing;
    if (player.state.duration > Duration.zero &&
        start >= player.state.duration - const Duration(seconds: 5)) {
      return;
    }
    _recoveryTimer = Timer(const Duration(seconds: 3), () {
      if (!_hasLocalVideo || _recovering || _sourceRequest != null || generation != _progressLoadGeneration ||
          !identical(session, _qualitySession) || !playbackLease.isActive ||
          player.state.completed || (wasPlaying && !player.state.playing) ||
          (player.state.position - start).abs() > const Duration(seconds: 1)) {
        return;
      }
      session?.fail();
      unawaited(_recoverServer(generation));
    });
  }

  void _checkForStall() {
    if ((availableServers.length < 2 && _tvCandidates.isEmpty && episodeContext?.sources == null) ||
        !_canRecoverServer || !player.state.playing ||
        _recoveryTimer?.isActive == true) {
      _stall.reset();
      return;
    }
    if (!_stall.stalled(player.state.position)) return;
    if (player.state.duration > Duration.zero &&
        player.state.position >= player.state.duration - const Duration(seconds: 5)) {
      return;
    }
    _qualitySession?.fail();
    unawaited(_recoverServer(_progressLoadGeneration));
  }

  Future<void> _recoverServer(int generation) async {
    // Opening a failing mirror can reset mpv's position and duration.
    final before = (position: player.state.position, duration: player.state.duration);
    final current = currentServerName.value;
    final episode = index.value;
    if (_canRecoverServer && episode >= 0 && episode < playList.length &&
        ServerChoices.alternatives([...availableServers.keys, ..._tvCandidates.keys], current)
            .any((name) => name != current && !_failedMirrors.contains(name))) {
      _stall.reset();
      _failedMirrors.add(current);
      final resume = (position: player.state.position, duration: player.state.duration,
          playing: player.state.playing);
      final saved = _recordEpisodeProgress();
      _qualityChanging = true;
      isGettingWatchData.value = true;
      _isAutoSeekPosition = true;
      _awaitingSubtitle = false;
      _startupMs = null;
      unawaited(_activity.close());
      try {
        await saved;
        if (_closing || generation != _progressLoadGeneration) return;
        await _finishQuality(failed: true);
        if (_closing || generation != _progressLoadGeneration || !playbackLease.isActive) return;
        _beginQuality();
        final opened = await _openEpisodeServers(playList[episode].url, generation, recovery: resume);
        if (_closing || generation != _progressLoadGeneration || !playbackLease.isActive) return;
        if (opened) {
          _loadEpisodeSubtitles();
          final audio = watchData?.audioTrack;
          if (audio != null) await player.setAudioTrack(AudioTrack.uri(audio));
          return;
        }
        await _finishQuality(failed: true);
      } catch (_) {
        // Existing catalog recovery can still offer another compatible source.
      } finally {
        _qualityChanging = false;
        if (!_closing && generation == _progressLoadGeneration) {
          isGettingWatchData.value = false;
          _refreshResolution();
          _attachActivity();
        }
      }
    }
    if (_closing || generation != _progressLoadGeneration || !playbackLease.isActive) return;
    // Keep the selected audio group on this extension first. When all its
    // mirrors have failed, try the same episode on a compatible extension.
    if (_sourceRequest != null || await switchExtension(resume: before) || _closing ||
        generation != _progressLoadGeneration || !playbackLease.isActive) return;
    final es = JiruHubStorage.getSetting(SettingKey.language) == 'es';
    serverFailedMessage.value = availableServers.length > 1
        ? (es ? 'No se pudo reanudar el video. Elige otro servidor.'
              : 'Could not resume playback. Choose another server.')
        : (es ? 'Error de reproducción. Intenta más tarde.' : 'Playback failed. Try again later.');
    await _requestCatalogRecovery();
  }
  final SourceMode sourceMode;
  EpisodeBufferSession? _buffer;
  int? _startupMs;

  HlsSourceManifest? get _automaticMaster {
    final watch = watchData;
    if (segmented || _qualityVariant != null || watch?.type != ExtensionWatchBangumiType.hls ||
        watch?.audioTrack != null || _party?.active == true ||
        player.state.track.audio.id != 'auto' || player.state.track.video.id != 'auto') {
      return null;
    }
    return _qualityManifest;
  }

  void _sampleBuffer() {
    if (isTvEdition || _buffer == null || !_hasLocalVideo) return;
    final watch = watchData, master = _automaticMaster;
    bool active() => _hasLocalVideo && playbackLease.isActive &&
        player.state.playing && identical(watch, watchData) &&
        watch?.type != ExtensionWatchBangumiType.torrent &&
        (master == null || identical(master, _automaticMaster)) &&
        (!segmented || _windowReady && !_segmentFinishing);
    if (!active()) return;
    unawaited(_buffer!.sample(player.state, active, autoHls: master));
  }

  HlsSourceManifest? preparedManifest;
  final int extractionMs;
  PlaybackQualitySession? _qualitySession;
  Stopwatch? _qualityClock;
  final _playerSubscriptions = <StreamSubscription<dynamic>>[];
  final _settingWorkers = <Worker>[];
  late final _samplingTimers = PlaybackSamplingTimers(
    onQuality: () {
      _sampleQuality();
      _sampleBuffer();
      _checkForStall();
    },
    onTaste: isTvEdition ? null : _sampleTaste,
  );
  DiscoverCancellation? _manifestCancellation;
  HlsSourceManifest? _qualityManifest;
  Uri? _qualityVariant;
  int _qualityEpoch=0;
  String? _qualityServer;
  bool _qualityChanging=false;
  String? _serverIdentity(String url,String name){
    if(name.trim().isNotEmpty)return name;
    return Uri.tryParse(url)?.host;
  }
  void _beginQuality({int extracted=0}){
    _manifestCancellation?.cancel('New playback attempt');
    _qualityClock=Stopwatch()..start();
    _qualityEpoch=UnifiedCatalogStore.qualityEpoch;
    _qualitySession=UnifiedCatalogStore.qualityLearningEnabled?PlaybackQualitySession(extractionMs:extracted):null;
    _qualityServer=null;_qualityManifest=null;_qualityVariant=null;
    qualityMap.clear();currentQuality.value='';
  }
  void _sampleQuality({bool? playing}){
    final session=_qualitySession,clock=_qualityClock;
    if(session==null||clock==null||_closing)return;
    final size = EpisodeMediaInfo.frame(player.state.videoParams);
    session.tick(now:clock.elapsedMilliseconds,positionMs:player.state.position.inMilliseconds,
      playing:playing??player.state.playing,buffering:player.state.buffering,
      eligible:!_qualityChanging&&!isGettingWatchData.value&&dlnaDevice.value==null&&
        _progressEpisode==index.value&&watchData?.type!=ExtensionWatchBangumiType.torrent&&
        (!segmented||_windowReady&&!_segmentFinishing),
      height:size?.height,width:size?.width,speed:currentSpeed.value);
  }
  void _noteQualitySeek() {
    _buffer?.resetSamples();
    _qualitySession?.seek(_qualityClock?.elapsedMilliseconds ?? 0);
  }
  Future<void> _finishQuality({bool failed=false})async{
    final session=_qualitySession;
    if(session==null)return;
    if(failed)session.fail();
    _qualitySession=null;
    final stream=_qualityManifest?.qualityFor(_qualityVariant,session.sampledHeight,session.sampledWidth);
    final sample=session.finish(stream:stream);
    if(sample==null)return;
    await UnifiedCatalogStore.recordQuality(runtime.extension.package,runtime.extension.version,
      sample,server:_qualityServer,epoch:_qualityEpoch);
  }
  Future<void> _failedServer(String? server)async{
    if(server==null||server.isEmpty)return;
    await UnifiedCatalogStore.recordQuality(runtime.extension.package,runtime.extension.version,
      const PlaybackQualityResult(success:false,failed:true),server:server,provider:false,epoch:_qualityEpoch);
  }
  String serverQualityLabel(String name){
    final row=UnifiedCatalogStore.observation(runtime.extension.package,runtime.extension.version,server:name);
    if(row.attempts==0)return '—';
    return [if(row.height!=null)'${row.height}p', '${row.successes}/${row.attempts}',
      if(row.startMs!=null)'${(row.startMs!/1000).toStringAsFixed(1)} s'].join(' · ');
  }
  bool _closing = false;
  int? _progressEpisode;
  int _progressLoadGeneration=0;

  VideoPlayerController({
    required this.title,
    this.cover,
    this.discordEpisodeFor,
    this.episodeContext,
    required this.playList,
    required this.detailUrl,
    required this.playIndex,
    required this.episodeGroupId,
    required this.runtime,
    required this.anilistID,
    required this.playbackLease,
    this.canonicalKeys=const {},this.canonicalEditions=const {},this.playbackWindow,
    this.prepared,this.preparedManifest,this.extractionMs=0,this.sourceMode=SourceMode.auto,
    this.recoverableKeys=const {},this.onCatalogRecovery,this.onSegmentComplete,
    Player? player,
  }) : _nativePlayer = player {
    if (!playbackLease.isActive || playbackLease.shutdown.isShuttingDown) {
      throw StateError('Playback admission closed');
    }
    _shutdownRegistration = playbackLease.shutdown.register(
      name: 'Online episode',
      close: _close,
    );
  }

  static Player _createPlayer(EpisodePlaybackLease lease, Player? player) {
    if (lease.shutdown.isShuttingDown || !lease.isActive) {
      throw StateError('Cannot create a player after playback admission closes.');
    }
    return player ?? (isTvEdition ? Player(configuration: TvVideoPolicy.player) : Player());
  }

  late final PlaybackShutdownRegistration _shutdownRegistration;

  // 播放器
  Player? _nativePlayer;
  Player get player => _nativePlayer!;
  final nativeReady = false.obs;
  Future<void>? _nativeStart;
  Future<void> _ensureNative() => _nativeStart ??= _configureNative();
  late final engines = EpisodeEngines.load(runtime.extension.package, runtime.extension.webSite);
  // Use the existing per-extension quality settings, expiry and reset. Never
  // mix statistics for web controls with direct streams of the same name.
  String _webServerKey(WebServer server) => 'web:${engines.key}:${server.name}';
  late final web = EpisodeWebSession(
    ranking: WebServerRanking(mode: sourceMode, read: (server) {
      if (!engines.remember) return const SourceObservation();
      return UnifiedCatalogStore.observation(runtime.extension.package, runtime.extension.version,
          server: _webServerKey(server));
    }),
    onMeasured: (server, result) {
      if (engines.remember) {
        unawaited(UnifiedCatalogStore.recordQuality(runtime.extension.package, runtime.extension.version,
            result, server: _webServerKey(server), provider: false, epoch: _qualityEpoch));
      }
    },
    allowed: () => !_closing && playbackLease.isActive &&
        identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) &&
        SearchSourceAccess.canOpen(runtime.extension.package),
    onPlayback: () => unawaited(engines.learned(episodePage(browserPlaybackUrl.value),
        currentServerName.value, EpisodeEngine.web)),
    onFailure: () {
      if (_closing) return;
      unawaited(engines.learned(episodePage(browserPlaybackUrl.value),
          currentServerName.value, EpisodeEngine.auto));
      if (_canRetryNative && engines.preferred == EpisodeEngine.auto) {
        unawaited(retryEpisode(EpisodeEngine.native));
      }
    },
  );
  bool _canRetryNative = false;
  Uri? get webPage => episodePage(browserPlaybackUrl.value);
  bool get canTryNative => watchData != null && _nativeStream(watchData!);
  bool get canTryWeb => !isTvEdition && !VanguardGuard.shared.protected &&
      !segmented && engines.sessions != EpisodeSessionMode.disabled &&
      webPage != null && EpisodeEngines.supported;
  String? get pageFallback => watchData?.type == ExtensionWatchBangumiType.browser
      ? watchData?.url : _episodeBrowserFallback;
  bool get canSwitchToWeb => !isTvEdition && _party?.active != true && !VanguardGuard.shared.protected &&
      !segmented && EpisodeEngines.supported &&
      engines.sessions != EpisodeSessionMode.disabled && episodePage(pageFallback) != null;

  Future<void> startWeb() async {
    if (isTvEdition) return;
    final page = webPage;
    if (_closing || page == null || !canTryWeb || !playbackLease.isActive ||
        VanguardGuard.shared.blockNow) return;
    await web.open(page, engines.profile, engines.sessions);
  }

  Future<void> _showPage(String url, EpisodeEngine mode, int generation,
      {bool canRetry = false}) async {
    await _finishQuality();
    if (_closing || generation != _progressLoadGeneration || !playbackLease.isActive) return;
    if(isTvEdition || _party?.active==true || mode==EpisodeEngine.native){
      isGettingWatchData.value=false;
      serverFailedMessage.value=JiruHubStorage.getSetting(SettingKey.language)=='es'
        ?'Elige otro servidor compatible con el reproductor de Eri.'
        :'Choose another server supported by the Eri player.';
      return;
    }
    _canRetryNative = canRetry;
    // Reclaim the whole surface when leaving the native server selector.
    showSidebar.value = false;
    isOpenSidebar.value = false;
    _progressEpisode = null;
    currentQuality.value = '';
    qualityMap.clear();
    browserPlaybackUrl.value = url;
    serverFailedMessage.value = '';
    isGettingWatchData.value = false;
    if (mode == EpisodeEngine.web && canTryWeb) {
      await startWeb();
    } else if (mode == EpisodeEngine.browser && !Platform.isAndroid) {
      await openBrowserPlayback();
    }
  }
  final episodeViewport = EpisodeViewport();
  final anime4K = Anime4KControl(
    blocked: () => VanguardGuard.shared.blockNow,
    blockChanges: VanguardGuard.shared,
  );
  late final videoController = createEpisodeVideoController(
    player,
    viewport: episodeViewport,
    anime4K: anime4K,
    onAnime4KNotice: (notice) {
      if (_closing || !playbackLease.isActive) return;
      final es = JiruHubStorage.getSetting(SettingKey.language) == 'es';
      sendMessage(Message(Text(es ? notice.es : notice.en),
          time: const Duration(seconds: 3)));
    },
  );

  final showSidebar = false.obs;
  final isOpenSidebar = false.obs;
  final isFullScreen = isTvEdition.obs;
  late final index = playIndex.obs;
  final showComments = false.obs;

  late final EpisodeContext watchInfo = episodeContext ?? EpisodeContext(
    detail: ExtensionDetail(title: title, cover: cover),
    episodes: playList, group: episodeGroupId, keys: canonicalKeys,
    boundId: int.tryParse(anilistID),
  );

  EriLink? get episodeDiscussion {
    if (runtime.extension.nsfw) return null;
    final pos = index.value;
    final key = canonicalKeys[pos];
    final release = watchInfo.releaseAt(pos);
    if (key != null) return EriLink.title(key.releaseId, release?.title ?? title, key.number);
    if (canonicalKeys.isNotEmpty || segmented) return null;
    final number = watchInfo.numberAt(pos);
    if (number == null) return null;
    return EriLink.title(release?.id ?? int.tryParse(anilistID),
        release?.title ?? title, number);
  }

  int? get nextIndex => _neighbor(index.value, 1);
  int? get previousIndex => _neighbor(index.value, -1);
  int? _neighbor(int i, int delta) => segmented ? null : watchInfo.neighbor(i, delta);
  VoidCallback? get chooseNext {
    final next = nextIndex;
    return next == null ? null : () => chooseEpisode(next);
  }
  VoidCallback? get choosePrevious {
    final previous = previousIndex;
    return previous == null ? null : () => chooseEpisode(previous);
  }

  // A source handoff can finish before its catalog. Only use a late match
  // when the parent verified the exact source, group, index and episode URL.
  CanonicalEpisodeKey? progressKeyAt(int i) =>
      canonicalKeys[i] ?? (canonicalKeys.isEmpty && !segmented
          ? episodeContext?.latestKey?.call(i) : null);

  Future<void> markWatched(int i, bool value) async {
    if (_closing || i < 0 || i >= playList.length || (segmented && i != playIndex)) return;
    final episode = playList[i];
    await EpisodeProgressStore.markWatched(
      package: runtime.extension.package, url: detailUrl, group: episodeGroupId,
      episodeName: episode.name, episodeUrl: episode.url, watched: value,
      duration: playbackWindow?.binding.canonicalDuration ??
          (i == _progressEpisode && duration.value.inSeconds > 0
              ? duration.value.inSeconds : episode.durationSeconds),
      canonicalKey: progressKeyAt(i), edition: canonicalEditions[i],
      scope: playbackWindow?.binding.scope ?? _scope(i), canonicalOnly: segmented,
    );
  }

  final cues = EpisodeCues();
  final skipEnabled = true.obs;
  bool _introAutoSkip = true;
  final creditsAutoNext = true.obs;
  bool _advancing = false;
  bool _surfaceVisible = true;

  void setEpisodeVisible(bool visible) {
    if (_surfaceVisible == visible) return;
    _surfaceVisible = visible;
    _sampleCues();
  }

  void retrySkips() {
    cues.reset();
    _updateSkips();
  }

  void _updateSkips() {
    if (_closing) return;
    final target = watchInfo.skipTarget(index.value);
    final state = _nativePlayer?.state;
    final blocked = !skipEnabled.value || runtime.extension.nsfw || segmented
        ? CueStatus.off
        : target == null ? CueStatus.unidentified
        : !_hasLocalVideo || state == null || state.duration.inSeconds < 10
        ? CueStatus.waiting : null;
    if (blocked != null) {
      if (cues.status != blocked) cues.reset(blocked);
      return;
    }
    unawaited(cues.request(
      index: index.value, malId: target!.malId, number: target.number,
      duration: state!.duration, refresh: _sampleCues,
    ));
    _sampleCues();
  }

  void _sampleCues() {
    if (_closing || cues.status != CueStatus.ready || _advancing) return;
    final state = _nativePlayer?.state;
    if (state == null) return;
    final usable = _hasLocalVideo && _surfaceVisible && canControlPlayback &&
        playbackLease.isActive && skipEnabled.value && !_recovering && !isOpenSidebar.value;
    final advancing = usable && state.playing && !state.buffering && !state.completed;
    if (cues.sample(state.position, advancing: advancing,
        hasNext: nextIndex != null && canControlPlayback && _party?.active != true,
        autoSkipIntro: _introAutoSkip && _party?.active != true,
        autoNext: creditsAutoNext.value && playMode.value == PlaylistMode.none &&
            _episodeEnd.allowCreditCountdown(state))) {
      if (!advancing) return;
      if (cues.active?.kind == SkipKind.opening) {
        unawaited(skipInterval());
      } else {
        unawaited(advanceFromCredits());
      }
    }
  }

  Future<void> skipInterval() async {
    final interval = cues.active;
    if (interval == null || !_hasLocalVideo || !canControlPlayback || !skipEnabled.value ||
        !interval.contains(player.state.position) || !allowPartyControl()) return;
    cues.stay();
    await seek(interval.end);
  }

  Future<void> advanceFromCredits() async {
    final current = index.value, next = nextIndex, generation = _progressLoadGeneration;
    final interval = cues.active;
    if (_advancing || next == null || !_hasLocalVideo || !canControlPlayback ||
        !skipEnabled.value || _party?.active == true || interval == null ||
        interval.kind != SkipKind.ending || !interval.contains(player.state.position)) return;
    _advancing = true;
    cues.cancelNext();
    try {
      await _recordEpisodeProgress(completed: true);
      if (_closing || current != index.value || generation != _progressLoadGeneration ||
          !playbackLease.isActive || !canControlPlayback || _party?.active == true) return;
      // retryEpisode normally records the source position again. Here the
      // previous episode has already reached its reviewed ending.
      _progressEpisode = null;
      chooseEpisode(next);
    } finally {
      _advancing = false;
    }
  }

  PartySession? _party;
  PartyPlaylist? _partyList;
  PartyPlayer? _boundPlayer;
  late final _sourceKeys=PartyPlaylist(
    package:runtime.extension.package,detail:detailUrl,group:episodeGroupId,
    episodes:playList,canonical:const {},
  );
  PartyDestination? _roomEpisode(){
    final current=index.value;
    final sourceKey=_sourceKeys.at(current), key=_partyEpisodes.at(current);
    if(key==null||segmented)return null;
    return PartyDestination.catalog(runtime.extension.package,detailUrl,
      group:episodeGroupId,sourceKey:sourceKey??key,episode:key);
  }
  final _partySaveClock=Stopwatch();
  int? _lastPartySecond;
  void _checkpointParty({bool pause=false}){
    final session=_party;
    if(_closing || session==null || (session.phase!=PartyPhase.hosting &&
        session.phase!=PartyPhase.synced) || _progressEpisode!=index.value ||
        !_hasLocalVideo || _recovering || _nativePlayer==null ||
        player.state.completed || player.state.buffering || isGettingWatchData.value) return;
    final second=player.state.position.inSeconds;
    if(second<=0 || second==_lastPartySecond ||
        (!pause && !player.state.playing) || _partySaveClock.isRunning &&
        _partySaveClock.elapsedMilliseconds<(pause?2000:30000)) return;
    _lastPartySecond=second;
    _partySaveClock..reset()..start();
    unawaited(_recordEpisodeProgress());
  }

  bool get _following=>_party?.following??false;
  void _clearRoomPlaybackIssue() {
    if (_boundPlayer != null && _party?.active == true &&
        DesktopRoom.shared.issue.value == 'unsupported') {
      DesktopRoom.shared.issue.value = null;
    }
  }
  bool get partySupported=>!segmented && dlnaDevice.value==null &&
      watchData?.type!=ExtensionWatchBangumiType.torrent && browserPlaybackUrl.value==null;

  PartyPlaylist get _partyEpisodes=>_partyList??=PartyPlaylist(
    package:runtime.extension.package,detail:detailUrl,group:episodeGroupId,
    episodes:playList,canonical:canonicalKeys,
  );

  PartyFrame? _partyFrame(){
    if(!_hasLocalVideo||!partySupported||!playbackLease.isActive||_nativePlayer==null)return null;
    final state=player.state;
    final total=state.duration.inMilliseconds;
    if(total<=0||total>86400000)return null;
    // A guest may have loaded the exact source without the host's optional
    // catalogue mapping. Confirm the source episode before using its key.
    final target=_following?_party?.destination:null;
    final key=target?.watching==true&&target!.samePage(_roomEpisode())&&
        target.group==episodeGroupId&&(target.sourceKey==_sourceKeys.at(index.value)||target.episode==_partyEpisodes.at(index.value))
        ?target.episode:_partyEpisodes.at(index.value);
    if(key==null)return null;
    // The desktop session needs the host's play intent even when buffering.
    // It masks that intent for guests until the decoder is ready.
    final playing = state.playing && !state.completed &&
        (_boundPlayer != null || _following || !state.buffering);
    return PartyFrame(key,state.position.inMilliseconds.clamp(0,total).toInt(),total,
      playing,state.rate);
  }

  Stream<void>? get partyChanges=>_party?.changes;
  PartySession get watchParty=>_party??=_makeParty();

  PartySession _makeParty(){
    final bridge=PartyPlayer(
      read:_partyFrame,
      completed: () => _hasLocalVideo && _episodeEnd.reached(player.state),
      select:(key){
        final target=_party?.destination;
        final i=target!=null&&target.episode==key&&target.sourceKey!=null&&
          target.package==runtime.extension.package&&target.detail==detailUrl&&target.group==episodeGroupId
          ?(_sourceKeys.resolve(target.sourceKey!)??_partyEpisodes.resolve(key)):_partyEpisodes.resolve(key);
        if(i==null||!_following||_closing||!partySupported||!playbackLease.isActive)return false;
        if (i == index.value) {
          // Selecting the same GetX index emits no event. An explicit room
          // retry must restart a failed load, never duplicate an active one.
          if (interrupted) {
            unawaited(retryInterrupted());
          } else if (!isGettingWatchData.value && !_qualityChanging &&
              _progressEpisode == null && !_recovering) {
            isGettingWatchData.value = true;
            unawaited(play());
          }
        } else {
          index.value = i;
        }
        return true;
      },
      seek:(ms)async{
        if(!_following||!_hasLocalVideo)return;
        _noteQualitySeek();
        await player.seek(Duration(milliseconds:ms));
      },
      play:()async{if(_party?.active==true&&_hasLocalVideo&&!interrupted)await player.play();},
      pause:()async{if((_following||_party?.holding==true)&&_hasLocalVideo)await player.pause();},
      temporaryRate:(rate){
        if(_closing||!_hasLocalVideo||!playbackLease.isActive)return;
        // Correct only the decoder clock. Preserve currentSpeed and user preferences.
        if(rate==null||_following)player.setRate(rate??currentSpeed.value).ignore();
      },
      rate:(rate)async{
        if(!_following||!_hasLocalVideo)return;
        if(currentSpeed.value==rate){await player.setRate(rate);}
        else{currentSpeed.value=rate;}
      },
    );
    final desktop=DesktopRoom.shared;
    final session=desktop.enabled?desktop.session:PartySession(bridge);
    if(desktop.enabled){
      _boundPlayer=bridge;
      desktop.bind(bridge,()=>_hasLocalVideo&&_nativePlayer!=null&&
        !player.state.buffering&&!player.state.completed&&_progressEpisode==index.value);
    }
    _playerSubscriptions.add(session.changes.listen((_){
      if(_closing)return;
      if(!session.active){
        _partyList=null;
        _lastPartySecond=null;
        _partySaveClock.stop();
      }
    }));
    return session;
  }

  bool get canControlPlayback => !_closing && !_following && _party?.holding!=true;
  bool allowPartyControl(){
    if(_party?.holding==true){
      final es=JiruHubStorage.getSetting(SettingKey.language)=='es';
      sendMessage(Message(Text(es?'Esperando a que todos estén listos.':'Waiting for everyone to be ready.')));
      return false;
    }
    if(!_following)return true;
    final es=JiruHubStorage.getSetting(SettingKey.language)=='es';
    sendMessage(Message(Text(es?'El anfitrión controla la reproducción.':'The host controls playback.')));
    return false;
  }

  void chooseEpisode(int next){
    if(!_closing&&!segmented&&next>=0&&next<playList.length&&allowPartyControl())index.value=next;
  }

  void chooseSpeed(double speed){
    if(allowPartyControl())currentSpeed.value=speed;
  }

  // 快捷键
  late final keyboardShortcuts = <KeyboardKey, VoidCallback>{
    LogicalKeyboardKey.escape: () {
      if (isFullScreen.value) {
        unawaited(toggleFullscreen());
      } else {
        RouterUtils.pop();
      }
    },
    LogicalKeyboardKey.keyF: () => toggleFullscreen(),
    LogicalKeyboardKey.mediaPlay: () {
      if (!_closing && allowPartyControl() && (!segmented || _windowReady && !_segmentFinishing)) {
        unawaited(interrupted ? retryInterrupted() : player.play());
      }
    },
    LogicalKeyboardKey.mediaPause: () {if(!_closing&&allowPartyControl())player.pause();},
    LogicalKeyboardKey.mediaPlayPause: () => playOrPause(),
    LogicalKeyboardKey.mediaTrackNext: () {if (nextIndex case final next?) chooseEpisode(next);},
    LogicalKeyboardKey.mediaTrackPrevious: () {if (previousIndex case final previous?) chooseEpisode(previous);},
    LogicalKeyboardKey.space: () => playOrPause(),
    LogicalKeyboardKey.keyJ: () {
      final rate = position.value +
          Duration(
            milliseconds:
                (((JiruHubStorage.getSetting(SettingKey.keyJ) as num?) ?? -10) * 1000).toInt(),
          );
      seek(rate);
    },
    LogicalKeyboardKey.keyI: () {
      final rate = position.value +
          Duration(
              milliseconds:
                  (((JiruHubStorage.getSetting(SettingKey.keyI) as num?) ?? 10) * 1000).toInt());
      seek(rate);
    },
    LogicalKeyboardKey.arrowLeft: () {
      final rate = position.value +
          Duration(
              milliseconds:
                  (((JiruHubStorage.getSetting(SettingKey.arrowLeft) as num?) ?? -2) * 1000)
                      .toInt());
      seek(rate);
    },
    LogicalKeyboardKey.arrowRight: () {
      final rate = position.value +
          Duration(
              milliseconds:
                  (((JiruHubStorage.getSetting(SettingKey.arrowRight) as num?) ?? 2) * 1000)
                      .toInt());
      seek(rate);
    },
    LogicalKeyboardKey.arrowUp: () {
      final volume = player.state.volume + 5.0;
      player.setVolume(volume.clamp(0.0, 100.0));
    },
    LogicalKeyboardKey.arrowDown: () {
      final volume = player.state.volume - 5.0;
      player.setVolume(volume.clamp(0.0, 100.0));
    },
  };

  // 字幕
  final subtitles = <SubtitleTrack>[].obs;
  final nativeStyledSubtitles = false.obs;
  EpisodeSubtitleRenderer? _subtitleRenderer;
  bool _awaitingSubtitle = false;
  StreamSubscription<SubtitleTrack>? _subtitleChanges;

  // 画质
  final currentQuality = "".obs;
  final qualityMap = <String, String>{}.obs;
  String? get selectedQuality => (_qualityVariant ?? _qualityManifest?.master)?.toString();

  List<({String server, int height})> get tvFileQualities {
    final current = _publicServers[currentServerName.value];
    if ((!isTvEdition && !Platform.isAndroid) || segmented || current == null) return const [];
    final source = EpisodePlaybackOptions.rendition(current);
    if (source == null) return const [];
    final rows = <({String server, int height})>[];
    for (final entry in _publicServers.entries) {
      final item = EpisodePlaybackOptions.rendition(entry.value);
      if (item != null && identical(item.group, source.group)) {
        rows.add((server: entry.key, height: item.height));
      }
    }
    rows.sort((a, b) => b.height.compareTo(a.height));
    return rows;
  }

  bool get _hasLocalVideo => !_closing && !_qualityChanging &&
      !isGettingWatchData.value && _progressEpisode == index.value &&
      dlnaDevice.value == null && browserPlaybackUrl.value == null;

  void _refreshResolution() {
    if (_closing) return;
    currentQuality.value = _hasLocalVideo
        ? EpisodeMediaInfo.resolutionOf(player.state.videoParams)
        : '';
  }

  Future<EpisodeMediaInfo?> readMediaInfo() async {
    if (!_hasLocalVideo) return null;
    final generation = _progressLoadGeneration;
    final attempt = _qualityClock;
    final result = await EpisodeMediaInfo.read(player, startupMs: _startupMs);
    if (!_hasLocalVideo || generation != _progressLoadGeneration ||
        !identical(attempt, _qualityClock) || result?.resolution != currentQuality.value) {
      return null;
    }
    return result;
  }

  // 是否已经自动跳转到上次播放进度
  bool _isAutoSeekPosition = false;

  // 信息列队
  final Rx<Widget?> cuurentMessageWidget = Rx(null);
  late final _messages = PlaybackMessages<Message>(
    duration: (message) => message.time,
    onChanged: (message) {
      if (!_closing) cuurentMessageWidget.value = message?.child;
    },
  );

  // 播放速度
  final currentSpeed = 1.0.obs;
  final speedList = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  // torrent 媒体文件
  final torrentMediaFileList = <String>[].obs;
  final currentTorrentFile = ''.obs;
  String _torrenHash = "";
  CancelToken? _torrentCancellation;
  TorrentLease? _torrentLease;

  void _cancelTorrentLoad(String reason) {
    _torrentCancellation?.cancel(reason);
    _torrentCancellation = null;
  }

  Future<void> _releaseTorrent() async {
    final lease = _torrentLease;
    _torrentLease = null;
    _torrenHash = '';
    if (torrentMediaFileList.isNotEmpty) torrentMediaFileList.clear();
    currentTorrentFile.value = '';
    if (lease != null) {
      try { await lease.release(); }
      catch (error) { logger.warning('Torrent cleanup failed: $error'); }
    }
  }

  // 调用 watch 方法获取到的数据
  ExtensionBangumiWatch? watchData;
  final error = "".obs;
  final isGettingWatchData = true.obs;

  // Selector de servidores (llenado desde X-Servers header de la extensión)
  final availableServers = <String, String>{}.obs; // nombre → embed URL
  final _mega = MegaPlayback();
  bool _canUseMega(String? url) => Platform.isWindows && !isStoreEdition &&
      !isTvEdition && !segmented && dlnaDevice.value == null &&
      url != null && MegaPlayback.canonical(url) != null;

  final serverReferers = <String, String>{}; // nombre → referer (no observable)
  final _publicServers = <String, ExtensionBangumiWatch>{};
  String? _episodeBrowserFallback;

  // Only resolved native streams are visible. Keep provider lookups separate
  // so that a missing or slow server cannot make the picker open a web page.
  final _tvCandidates = <String, String>{};
  final checkingTvServers = false.obs;
  DiscoverCancellation? _tvLookup;

  void cancelTvServers() {
    _tvLookup?.cancel();
    _tvLookup = null;
    checkingTvServers.value = false;
  }

  Future<void> loadTvServers({String? sameAudio, Duration? budget}) async {
    if (!isTvEdition || _closing || segmented || _tvCandidates.isEmpty ||
        _tvLookup != null) return;
    final generation = _progressLoadGeneration;
    final requested = index.value;
    bool current() => !_closing && generation == _progressLoadGeneration &&
        requested == index.value && playbackLease.isActive &&
        identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) &&
        SearchSourceAccess.canOpen(runtime.extension.package);
    if (!current()) return;
    final token = _tvLookup = DiscoverCancellation(isCurrent:current);
    checkingTvServers.value = true;
    const maxTime = Duration(seconds: 15);
    final timer = Timer(budget == null || budget > maxTime ? maxTime : budget, token.cancel);
    try {
      final choices = sameAudio == null ? _tvCandidates.keys :
          ServerChoices.alternatives(_tvCandidates.keys, sameAudio);
      for (final name in choices.toList()) {
        if (token.cancelled) break;
        final endpoint = _tvCandidates[name];
        if (endpoint == null || availableServers.containsKey(name)) continue;
        try {
          final data = await DiscoverRequestScheduler.shared.schedule(
              runtime, token, () => runtime.nativeMirror(endpoint));
          if (token.cancelled) break;
          _tvCandidates.remove(name);
          if (!TvPlayback.accepts(data) || availableServers.containsValue(data.url)) continue;
          _publicServers[name] = data;
          availableServers[name] = data.url;
          _addPublicServers(data.publicStreams);
          // During recovery, try the first compatible stream promptly.
          if (sameAudio != null) break;
        } on TvVideoUnavailable {
          if (!token.cancelled) _tvCandidates.remove(name);
        } catch (_) {
          // A transient timeout can be retried on the next explicit lookup.
        }
      }
    } finally {
      timer.cancel();
      if (identical(_tvLookup, token)) {
        _tvLookup = null;
        checkingTvServers.value = false;
      }
    }
  }
  final currentServerName = ''.obs;
  final serverFailedMessage = ''.obs;
  final browserPlaybackUrl = RxnString();


  // 字幕配置
  final viewer = Rx<ViewerOptions>(const ViewerOptions());
  final subtitleFontSize = 46.0.obs;
  final subtitleFontWeight = FontWeight.normal.obs;
  final subtitleTextAlign = TextAlign.center.obs;
  final subtitleFontColor = Colors.white.obs;
  final subtitleBackgroundColor = Colors.black.obs;
  final subtitleBackgroundOpacity = 0.5.obs;

  // 侧边栏初始化 tab
  final initSidebarTab = SidebarTab.episodes.obs;

  // 播放方式
  final playMode = PlaylistMode.none.obs;

  // 进度
  final position = Duration.zero.obs;

  // 总时长
  final duration = Duration.zero.obs;

  // 播放状态
  final isPlaying = false.obs;

  // dlna 设备
  final dlnaDevice = Rx<DLNADevice?>(null);

  // 定时器
  final _dlnaPoller = PlaybackPoller();
  int _dlnaGeneration = 0;
  Future<void> _dlnaCommands = Future<void>.value();
  DLNADevice? _activeDLNADevice;
  StreamSubscription<dynamic>? _tastePermission;
  int? _tasteEpisode, _tasteLastPosition;
  int _tasteDuration = 0, _tasteSeconds = 0;
  List<List<int>> _tasteRanges = [];
  final _tasteClock = Stopwatch();
  int _tasteLastTick = 0;
  int _tasteResetGeneration = PlaybackTasteStore.resetGeneration;
  Future<void> _tastePending = Future<void>.value();

  void _syncSamplingTimers(bool playing) {
    final active = !_closing && playing && dlnaDevice.value == null;
    if (!_samplingTimers.setPlaying(active)) return;
    _stall.reset();
    if (!active) {
      _buffer?.resetSamples();
      unawaited(_flushTaste());
    }
    // Reset both sampling baselines at pause/resume boundaries. In particular,
    // a seek while paused must not be mistaken for watched progress.
    _tasteLastPosition = null;
    _tasteLastTick = _tasteClock.elapsedMilliseconds;
    _sampleQuality(playing: false);
  }

  void _syncTastePermission() {
    _resetTaste();
    _tasteResetGeneration = PlaybackTasteStore.resetGeneration;
    _tasteLastTick = _tasteClock.elapsedMilliseconds;
    _samplingTimers.setTasteEnabled(
      PlaybackTasteStore.enabled && runtime.extension.type == ExtensionType.bangumi,
    );
  }

  void _resetTaste() {
    _tasteEpisode = null;
    _tasteLastPosition = null;
    _tasteDuration = 0;
    _tasteSeconds = 0;
    _tasteRanges = [];
  }

  Future<void> _flushTaste() {
    if (_tasteResetGeneration != PlaybackTasteStore.resetGeneration) {
      _resetTaste();
      _tasteResetGeneration = PlaybackTasteStore.resetGeneration;
      return _tastePending;
    }
    final episode = _tasteEpisode;
    final ranges = _tasteRanges;
    final seconds = _tasteSeconds;
    _tasteRanges = [];
    _tasteSeconds = 0;
    if (episode == null || !PlaybackTasteStore.enabled || ranges.isEmpty) return _tastePending;
    _tastePending = PlaybackTasteStore.record(
      package: runtime.extension.package, url: detailUrl, title: title,
      group: episodeGroupId, count: playList.length, episode: episode,
      duration: _tasteDuration, ranges: ranges, watchedSeconds: seconds,
      now: DateTime.now(),
    ).catchError((Object error) { logger.warning('Taste checkpoint failed: $error'); });
    return _tastePending;
  }

  void _sampleTaste() {
    if (_tasteResetGeneration != PlaybackTasteStore.resetGeneration) {
      _resetTaste();
      _tasteResetGeneration = PlaybackTasteStore.resetGeneration;
    }
    final tick = _tasteClock.elapsedMilliseconds;
    final elapsed = (tick - _tasteLastTick) / 1000;
    _tasteLastTick = tick;
    if (!PlaybackTasteStore.enabled || runtime.extension.type != ExtensionType.bangumi) {
      _resetTaste();
      return;
    }
    if (_closing || _progressEpisode != index.value ||
        isGettingWatchData.value || dlnaDevice.value != null ||
        !player.state.playing || player.state.buffering ||
        elapsed <= 0 || elapsed > 5 || player.state.duration.inSeconds <= 0) {
      _tasteLastPosition = null;
      return;
    }
    final episode = index.value;
    final duration = player.state.duration.inSeconds;
    final pos = player.state.position.inSeconds.clamp(0, duration).toInt();
    if (_tasteEpisode != episode || (_tasteDuration - duration).abs() > 5) {
      unawaited(_flushTaste());
      _tasteEpisode = episode;
      _tasteDuration = duration;
      _tasteLastPosition = null;
    }
    final last = _tasteLastPosition;
    _tasteLastPosition = pos;
    if (last == null) return;
    final delta = pos - last;
    if (delta <= 0 || delta > elapsed * currentSpeed.value + 2) return;
    TasteSignalService.recordRange(_tasteRanges, last, pos);
    _tasteSeconds += delta;
    // Persist at pause, episode change or close, not every 30 seconds.
  }


  @override
  void onInit() async {
    skipEnabled.value = JiruHubStorage.getSetting(SettingKey.aniSkip) != false;
    _introAutoSkip = JiruHubStorage.getSetting(SettingKey.introAutoSkip) != false;
    creditsAutoNext.value = JiruHubStorage.getSetting(SettingKey.creditsAutoNext) != false;
    if (_closing || !playbackLease.isActive) return;
    if (isTvEdition) {
      // The chosen provider may still need its in-memory episode/track map.
      for (final source in ExtensionUtils.runtimes.values) {
        if (!identical(source, runtime)) source.releaseIdleTvWorker();
      }
    }
    _initSettings();
    if (skipEnabled.value && !segmented && episodeContext != null && !runtime.extension.nsfw) {
      for (final changes in [watchInfo.structureUpdates, watchInfo.catalogUpdates]) {
        if (changes != null) {
          _playerSubscriptions.add(changes.listen((_) {
            if (_hasLocalVideo) _updateSkips();
          }));
        }
      }
    }
    if(DesktopRoom.shared.enabled&&!segmented)_party??=_makeParty();
    if (!isTvEdition) {
      _tasteClock.start();
      _syncTastePermission();
    }
    _initPlayer();
    if (!isTvEdition) {
      _tastePermission = JiruHubStorage.settings
          .watch(key: SettingKey.homeOnlineDiscovery)
          .listen((_) => _syncTastePermission());
    }
    if (_nativePlayer != null) await _ensureNative();
    if (!_closing) play();
    super.onInit();
  }

  Future<void> _configureNative() async {
    if (_closing || !playbackLease.isActive) return;
    final injected = _nativePlayer != null;
    _nativePlayer ??= _createPlayer(playbackLease, null);
    _listenToPlayer();
    _syncSamplingTimers(player.state.playing);
    if (!injected) {
      // Attach the decoder before asking mpv to configure a network stream.
      // No texture or decoder is created for web-only playback.
      videoController;
    }
    // Disable HLS reconnects to avoid native cleanup crashes after a network error.
    if (player.platform is NativePlayer) {
      final np = player.platform as NativePlayer;
      if (_closing) return;
      // VideoController owns hwdec. Native setters wait for its initialization,
      // so writing hwdec here would override the selected platform decoder.
      await np.setProperty('network-timeout', '5');
      if (_closing) return;
      await np.setProperty(
          'demuxer-lavf-o', 'reconnect=0,reconnect_delay_max=0');
      if (_closing || !playbackLease.isActive) return;
      _buffer = EpisodeBufferSession(np, sourceMode,
          manageCache: !isTvEdition && EpisodeEngines.supported);
      if (isTvEdition) {
        await TvVideoPolicy.configure(np, () => !_closing && playbackLease.isActive);
      } else if (EpisodeEngines.supported) {
        _subtitleRenderer = EpisodeSubtitleRenderer(np, (visible) {
          if (!_closing) nativeStyledSubtitles.value = visible;
        });
        await _subtitleRenderer!.prepare();
        if (_closing || !playbackLease.isActive) return;
        _subtitleChanges = player.stream.track
            .map((track) => track.subtitle).distinct()
            .listen((track) {
          if (!_closing) unawaited(_subtitleRenderer?.sync(track));
        });
        for (final entry in episodeBufferPolicy(sourceMode).entries) {
          if (_closing) return;
          try { await np.setProperty(entry.key, entry.value); }
          catch (_) { /* Optional on older mpv builds. */ }
        }
      }
    }
    if (!_closing && playbackLease.isActive) nativeReady.value = true;
  }

  final _pendingSettings=<String,Object?>{};
  Timer? _saveSettingsTimer;
  Future<void> _savingSettings=Future.value();

  void _queueSetting(String key,Object? value){
    if(_closing)return;
    _pendingSettings[key]=value;
    _saveSettingsTimer?.cancel();
    _saveSettingsTimer=Timer(const Duration(milliseconds:250),_flushSettings);
  }

  Future<void> _flushSettings(){
    _saveSettingsTimer?.cancel();
    if(_pendingSettings.isEmpty)return _savingSettings;
    final batch=Map.of(_pendingSettings);
    _pendingSettings.clear();
    return _savingSettings=_savingSettings.then((_)async{
      try{
        await JiruHubStorage.settings.putAll(batch);
      }catch(_){
        if(!_closing)sendMessage(Message(Text(JiruHubStorage.getSetting(SettingKey.language)=='es'
          ?'No se pudieron guardar los ajustes.':'Could not save player settings.')));
      }
    });
  }

  void _initSettings() {
    viewer.value=ViewerOptions.read(JiruHubStorage.getSetting(SettingKey.viewerOptions));
    _settingWorkers.add(ever(viewer,(options) {
      _queueSetting(SettingKey.viewerOptions,options.toMap());
    }));
    subtitleFontSize.value =
        (JiruHubStorage.getSetting(SettingKey.subtitleFontSize) as num?)?.toDouble() ?? 46.0;
    subtitleFontColor.value = Color(
      (JiruHubStorage.getSetting(SettingKey.subtitleFontColor) as int?) ?? 0xffffffff,
    );
    final fontWeightText =
        JiruHubStorage.getSetting(SettingKey.subtitleFontWeight);
    subtitleFontWeight.value =
        fontWeightText == 'bold' ? FontWeight.bold : FontWeight.normal;
    subtitleBackgroundColor.value = Color((JiruHubStorage.getSetting(SettingKey.subtitleBackgroundColor) as int?) ?? 0xff000000);
    subtitleBackgroundOpacity.value = (JiruHubStorage.getSetting(SettingKey.subtitleBackgroundOpacity) as num?)?.toDouble() ?? .5;
    subtitleTextAlign.value = TextAlign.values[((JiruHubStorage.getSetting(SettingKey.subtitleTextAlign) as int?) ?? TextAlign.center.index).clamp(0,TextAlign.values.length-1).toInt()];

    _settingWorkers.add(ever(subtitleFontSize, (callback) {
      _queueSetting(SettingKey.subtitleFontSize, callback);
    }));
    _settingWorkers.add(ever(subtitleFontColor, (callback) {
      _queueSetting(
        SettingKey.subtitleFontColor,
        callback.value,
      );
    }));
    _settingWorkers.add(ever(subtitleFontWeight, (callback) {
      _queueSetting(
        SettingKey.subtitleFontWeight,
        callback == FontWeight.bold ? 'bold' : 'normal',
      );
    }));
    _settingWorkers.add(ever(subtitleBackgroundColor, (callback) {
      _queueSetting(
        SettingKey.subtitleBackgroundColor,
        callback.value,
      );
    }));
    _settingWorkers.add(ever(subtitleBackgroundOpacity, (callback) {
      _queueSetting(
        SettingKey.subtitleBackgroundOpacity,
        callback,
      );
    }));
    _settingWorkers.add(ever(subtitleTextAlign, (callback) {
      _queueSetting(
        SettingKey.subtitleTextAlign,
        callback.index,
      );
    }));
  }

  void _initPlayer() {
    // 切换剧集
    _settingWorkers.add(ever(index, (callback) {
      if(segmented){if(index.value!=playIndex)index.value=playIndex;return;}
      episodeContext?.sources?.previous = null;
      play();
    }));

    // 切换倍速
    _settingWorkers.add(ever(currentSpeed, (callback) {
      _nativePlayer?.setRate(callback);
    }));

    // 显示剧集列表
    _settingWorkers.add(ever(showSidebar, (callback) {
      if (!showSidebar.value) {
        isOpenSidebar.value = false;
      }
    }));

  }

  void _listenToPlayer() {
    _playerSubscriptions.addAll([
      player.stream.buffering.listen((_){
        _sampleCues();
        if(_following){_party?.confirmPlayback();}else{_party?.changed();}
      }),
      player.stream.rate.listen((_){if(!_following)_party?.changed();}),
    ]);
    // 自动切换下一集
    _playerSubscriptions.add(player.stream.completed.listen((event) {
      if (!event && _interruptionNotice != null) {
        if (serverFailedMessage.value == _interruptionNotice) serverFailedMessage.value = '';
        _interruptionNotice = null;
      }
      if (_closing || _qualityChanging || isGettingWatchData.value || _advancing) return;
      if(segmented){
        if(event&&_windowReady){
          if (_lastPhysical >= playbackWindow!.segment.end - 1) {
            unawaited(_finishWindow());
          } else {
            unawaited(_requestCatalogRecovery());
          }
        }
        return;
      }
      // A queued EOF from a stopped stream must never advance its replacement.
      if (!event || !player.state.completed || !_hasLocalVideo ||
          !playbackLease.isActive || _recovering) {
        return;
      }
      final state = player.state;
      if (!_episodeEnd.reached(state)) {
        logger.warning('[EpisodeEnd] interrupted positionMs=${state.position.inMilliseconds} '
            'durationMs=${state.duration.inMilliseconds} '
            'expectedMs=${_episodeEnd.expected(state.duration).inMilliseconds} '
            'room=${_party?.active == true}');
        _qualitySession?.fail();
        unawaited(_recordEpisodeProgress());
        final message = JiruHubStorage.getSetting(SettingKey.language) == 'es'
            ? 'El video se interrumpió. Reintenta este episodio o cambia de servidor.'
            : 'Playback was interrupted. Retry this episode or switch servers.';
        _interruptionNotice = message;
        serverFailedMessage.value = message;
        if (Platform.isAndroid || Platform.isIOS) sendMessage(Message(Text(message)));
        if (_following) _party?.confirmPlayback();
        return;
      }
      unawaited(_flushTaste());
      unawaited(_recordEpisodeProgress(completed: true));
      if (playMode.value != PlaylistMode.loop) unawaited(_finishQuality());
      if (_following) {
        _party?.confirmPlayback();
        return;
      }
      if (playMode.value == PlaylistMode.single ||
          (cues.cancelled && playMode.value == PlaylistMode.none)) {
        return;
      }
      if (playMode.value == PlaylistMode.loop) {
        player.seek(Duration.zero);
        player.play();
        return;
      }

      final next = nextIndex;
      if (next == null) {
        sendMessage(Message(Text('video.play-complete'.i18n)));
        return;
      }
      // EOF can race a final buffering notification or a guest withdrawing
      // readiness. A host may replace that finished trip. opening() creates
      // a new barrier, so nobody starts the next episode before the guests.
      if (_party?.holding == true &&
          _party?.destination?.sameEpisode(_roomEpisode()) != true) {
        return;
      }
      index.value = next;
    }));

    // A stream can change width, pixel aspect or rotation at constant height.
    _playerSubscriptions.add(
      player.stream.videoParams.listen((_) => _refreshResolution()),
    );

    // 自动恢复上次播放进度
    _playerSubscriptions.add(player.stream.duration.listen((event) async {
      if (_closing) return;
      if (dlnaDevice.value == null) duration.value = displayDuration(event);
      if (_hasLocalVideo) {
        _episodeEnd.observe(player.state.duration);
        _updateSkips();
      }
      if (_following || segmented || _isAutoSeekPosition || event.inSeconds == 0) {
        return;
      }

      final requested=index.value, generation=_progressLoadGeneration;
      if(requested<0||requested>=playList.length)return;
      final episode=playList[requested];
      final history=await DatabaseService.getHistoryByPackageAndUrl(runtime.extension.package,detailUrl);
      if(_closing||_following||_isAutoSeekPosition||generation!=_progressLoadGeneration||requested!=index.value)return;
      final saved=EpisodeProgressStore.read(runtime.extension.package,detailUrl)[
        EpisodeProgressStore.episodeKey(episodeGroupId,episode.name,episode.url)];
      final legacy=history!=null&&history.episodeId==requested&&
        history.episodeGroupId==episodeGroupId&&history.episodeTitle==episode.name
          ?parseHistorySeconds(history.progress):null;
      final key=progressKeyAt(requested);
      final shared=key==null?null:EpisodeProgressStore.canonical(key);
      final resume=EpisodeProgressStore.compatibleResume(shared,event.inSeconds,
        edition:canonicalEditions[requested]??EpisodeEdition.unknown,scope:_scope(requested));
      // "Completed" also records an earlier viewing. A partial rewatch still
      // resumes at its latest position. A stored EOF starts from the beginning.
      final localResume=saved==null?legacy:saved.position>=saved.duration?0:saved.position;
      final prior = _resumedHandoff ? null : episodeContext?.sources?.previous;
      final continuing = prior != null && requested == playIndex && prior.duration > Duration.zero;
      final sameCut = continuing && (prior.duration - event).abs() <= const Duration(seconds:4);
      _resumedHandoff = true;
      final seconds = continuing ? (sameCut ? prior.position.inSeconds : 0) :
          shared!=null&&(saved==null||shared.savedAt>saved.savedAt)&&resume!=null?resume:localResume;
      _isAutoSeekPosition=true;
      if(seconds!=null&&seconds>0&&seconds<event.inSeconds){
        _noteQualitySeek();
        await player.seek(Duration(seconds:seconds));
        if(!_closing&&generation==_progressLoadGeneration)_party?.hostSeeked(seconds*1000);
        sendMessage(Message(Text('video.resume-last-playback'.i18n)));
      }
    }));

    // Some servers announce embedded subtitles after the first video frame.
    _playerSubscriptions.add(player.stream.tracks.listen((event) {
      if (_awaitingSubtitle && !_closing) _restoreSubtitle(event.subtitle);
    }));

    // 监听播放状态
    _playerSubscriptions.add(player.stream.playing.listen((event) {
      if (_closing) return;
      // A paused decoder need not emit another position. End the current
      // verification interval now, even if playback resumes a moment later.
      if (!event) _medals.reset();
      _syncSamplingTimers(event);
      if(!event)_checkpointParty(pause:true);
      if(!_following)_party?.changed();
      if (dlnaDevice.value != null) {
        return;
      }
      isPlaying.value = event;
      _sampleCues();
    }));

    // 监听进度
    _playerSubscriptions.add(player.stream.position.listen((event) {
      if (_closing || dlnaDevice.value != null) {
        _medals.reset();
        return;
      }
      _sampleMedals(event);
      // Keep the player's native clock and segment boundaries at full
      // precision. Only the TV progress UI and skip prompts need sampling.
      final displayed = displayPosition(event);
      if (!isTvEdition || !player.state.playing || displayed < position.value ||
          displayed.inMilliseconds ~/ 250 != position.value.inMilliseconds ~/ 250) {
        position.value = displayed;
        _sampleCues();
      }
      if(_party?.active==true && (!_partySaveClock.isRunning || _partySaveClock.elapsedMilliseconds>=30000)){
        _checkpointParty();
      }
      if(segmented&&_windowReady&&!_segmentFinishing){
        _lastPhysical=event.inSeconds;
        if(event.inMilliseconds>=playbackWindow!.segment.end*1000)unawaited(_finishWindow());
      }
    }));

    // 错误监听 — detectar fallo de reproducción
    _playerSubscriptions.add(player.stream.error.listen((event) {
      if(_closing||_recovering)return;
      logger.severe('media_kit error: $event');
      // A rendition may fail during a manual switch. The switch owns the
      // rollback, so do not also recover the catalog or show a stale error.
      if (_qualityChanging || isGettingWatchData.value) return;
      if (RegExp(r'not found|\b(403|404|410|429|5\d\d)\b|no such|failed|timed out|connection refused|unrecognized file format',
          caseSensitive: false).hasMatch(event)) {
        _scheduleCatalogRecovery();
      } else {
        sendMessage(Message(Text(event)));
      }
    }));
  }

  // 播放
  Future<void> play() => retryEpisode(null);

  Future<void> retryEpisode(EpisodeEngine? requested, {String? server}) async {
    if (_closing || _recovering || !playbackLease.isActive) return;
    _sourceRequest?.cancel('Playback changed');
    _sourceRequest = null;
    switchingSource.value = '';
    switchFailed.value = false;
    final automatic = requested == null && server == null;
    unawaited(_activity.close());
    final progressGeneration = ++_progressLoadGeneration;
    cues.reset(skipEnabled.value ? CueStatus.waiting : CueStatus.off);
    _failedMirrors.clear();
    _stall.reset();
    if(_boundPlayer!=null){
      DesktopRoom.shared.opening(_roomEpisode());
      if((_following||_party?.holding==true)&&_nativePlayer?.state.playing==true){
        _nativePlayer!.pause().ignore();
      }
    }
    _party?.changed();
    _buffer?.cancel();
    _awaitingSubtitle = false;
    _startupMs = null;
    final requestedIndex = index.value;
    bool current() => !_closing && progressGeneration == _progressLoadGeneration &&
        requestedIndex == index.value && playbackLease.isActive;
    final existing = (requested != null || server != null) && !interrupted ? watchData : null;
    cancelTvServers();
    final stopWeb = isTvEdition ? Future<void>.value() : web.stop();
    _canRetryNative = false;
    error.value = '';
    browserPlaybackUrl.value = null;
    serverFailedMessage.value = '';
    unawaited(_flushTaste());
    _resetTaste();
    _cancelTorrentLoad('Episode changed');
    _recoveryTimer?.cancel();
    await _recordEpisodeProgress();
    await _finishQuality();
    if(_closing||_recovering||!playbackLease.isActive||
      progressGeneration!=_progressLoadGeneration||requestedIndex!=index.value)return;
    _progressEpisode=null;
    _beginQuality(extracted:prepared!=null&&requestedIndex==playIndex?extractionMs:0);
    _isAutoSeekPosition=false;
    unawaited(_flushTaste());
    _resetTaste();
    // 如果已经 delete 当前 controller
    if (!Get.isRegistered<VideoPlayerController>(tag: title)) {
      return;
    }
    await stopWeb;
    if (!current()) return;
    await _nativePlayer?.stop();
    if (!current()) return;
    unawaited(_releaseTorrent());
    isGettingWatchData.value = true;
    _windowReady=false;_segmentCompleted=false;_segmentFinishing=false;
    try {
      if (server != null && availableServers.containsKey(server)) {
        final resolved = await _resolveServer(server).timeout(const Duration(seconds: 10));
        if (!current()) return;
        if (serverReferers[server] case final referer? when !_canUseMega(availableServers[server])) {
          final headers = resolved.headers = <String,String>{...?resolved.headers};
          if (!headers.keys.any((key) => key.toLowerCase() == 'referer')) headers['Referer'] = referer;
        }
        watchData = resolved;
        currentServerName.value = server;
        _episodeBrowserFallback = resolved.browserFallbackUrl;
      } else if (existing == null) {
        await getWatchData();
      }
      if (!current()) return;
    } catch (e) {
      if (!current()) return;
      await _finishQuality(failed:true);
      if (!current()) return;
      if (automatic && await switchExtension() || !current()) return;
      logger.severe(e);
      error.value = e.toString();
      isGettingWatchData.value=false;
      if(recoverableKeys.contains(canonicalKeys[index.value])){
        await _safePlayerInit(current);
        if (current()) await _requestCatalogRecovery();
      }
      return;
    }

    try {
      if (segmented &&
          (watchData!.type == ExtensionWatchBangumiType.torrent ||
              watchData!.type == ExtensionWatchBangumiType.browser)) {
        throw StateError('Reviewed intervals require a directly seekable stream');
      }
      final webOnly = watchData!.type == ExtensionWatchBangumiType.browser;
      final inRoom = _party?.active == true;
      final tryMirrors = webOnly && automatic &&
          (inRoom || engines.preferred == EpisodeEngine.auto || engines.preferred == EpisodeEngine.native) &&
          ServerChoices.alternatives(availableServers.keys, currentServerName.value)
              .any((name) => availableServers[name] != watchData!.url || _canUseMega(availableServers[name]));
      if (inRoom && ((webOnly && !tryMirrors) || watchData!.type == ExtensionWatchBangumiType.torrent || dlnaDevice.value != null)) {
        DesktopRoom.shared.issue.value='unsupported';
        final es=JiruHubStorage.getSetting(SettingKey.language)=='es';
        error.value=es?'Este episodio necesita un servidor compatible con el reproductor de Eri.':'Choose a server supported by the Eri player for this episode.';
        isGettingWatchData.value=false;
        return;
      }
      final page = pageFallback;
      final validPage = episodePage(page);
      final delivery = EpisodePlaybackOptions.delivery(watchData!);
      final direct = delivery == EpisodeDelivery.direct || delivery == EpisodeDelivery.alternatives;
      final selectedEngine = engines.choose(direct: direct, webPage: validPage != null,
          segmented: segmented, last: engines.recent(validPage, currentServerName.value),
          override: direct && (_party?.active == true || (Platform.isAndroid && automatic && engines.preferred == EpisodeEngine.auto)) ? EpisodeEngine.native : requested);
      // Prefer the CPU-capable native path over an embedded web player when
      // both are available. Keep an explicit external-browser choice intact.
      final engine = direct && selectedEngine == EpisodeEngine.web &&
          VanguardGuard.shared.blockNow ? EpisodeEngine.native : selectedEngine;
      if (tryMirrors) _episodeBrowserFallback ??= page;
      if (!isTvEdition && !segmented && page != null && EpisodePlaybackOptions.web(page) &&
          (webOnly && !tryMirrors || direct && engine != EpisodeEngine.native)) {
        if (automatic && webOnly && (engines.preferred == EpisodeEngine.auto ||
            engines.preferred == EpisodeEngine.native) && await switchExtension()) return;
        if (!current()) return;
        await _showPage(page, engine, progressGeneration, canRetry: direct);
        return;
      }
      if (isTvEdition && !TvPlayback.accepts(watchData!)) throw const TvVideoUnavailable();
      await _ensureNative();
      if (!current()) return;
      if (watchData!.type == ExtensionWatchBangumiType.torrent) {
        try {
          if (!await getTorrentMediaFile()) return;
        } catch (e) {
          if (_closing || progressGeneration != _progressLoadGeneration) return;
          logger.severe(e);
          error.value = e.toString();
          isGettingWatchData.value = false;
          return;
        }

        if (_closing || progressGeneration != _progressLoadGeneration) return;
        playTorrentFile(torrentMediaFileList.first);
      } else {
        if (dlnaDevice.value != null && EpisodePlaybackOptions.alternateMp4(watchData!.url)) {
          await disconnectDLNADevice();
          if (!current()) return;
          sendMessage(Message(Text('video.internal-only'.i18n)));
        }
        if (dlnaDevice.value != null) {
          if (_closing) return;
          await connectDLNADevice(dlnaDevice.value!);
          if (_closing || progressGeneration != _progressLoadGeneration) return;
        } else {
          final opened = await _openEpisodeServers(
            playList[requestedIndex].url,
            progressGeneration,
          );
          if (_closing || progressGeneration != _progressLoadGeneration) return;
          if (!opened) {
            await _finishQuality(failed: true);
            if (!current()) return;
            if (automatic && await switchExtension() || !current()) return;
            if (!isTvEdition && _party?.active!=true && requested!=EpisodeEngine.native && !segmented && _episodeBrowserFallback != null &&
                EpisodePlaybackOptions.web(_episodeBrowserFallback!)) {
              final fallback = engines.choose(direct: false, webPage: episodePage(_episodeBrowserFallback) != null,
                      segmented: false);
              await _showPage(_episodeBrowserFallback!, fallback, progressGeneration);
              return;
            }
            await _safePlayerInit(current);
            if (!current()) return;
            isGettingWatchData.value = false;
            if (isTvEdition) {
              error.value = 'No se pudo iniciar el video. Prueba otro servidor o fuente.';
            } else {
              serverFailedMessage.value = 'Ningún servidor pudo iniciar el video.';
            }
            await _requestCatalogRecovery();
            return;
          }
          if (watchData!.audioTrack != null) {
            await player.setAudioTrack(
              AudioTrack.uri(watchData!.audioTrack!),
            );
          }
        }

      }
      if (!current()) return;
      if (dlnaDevice.value == null) {
        _progressEpisode=requestedIndex;
        _episodeEnd.reset(player.state.duration);

        if(segmented&&_windowReady&&player.state.position.inSeconds>=playbackWindow!.segment.end)unawaited(_finishWindow());
      }
      isGettingWatchData.value = false;
      _refreshResolution();
      _clearRoomPlaybackIssue();
      _party?.changed();
      if (current() && dlnaDevice.value == null) {
        _updateSkips();
        _attachActivity();
        _loadEpisodeSubtitles();
      }
    } on StartServerException catch (_) {
      if (!current()) return;
      // 如果是 启动 bt server 失败
      if (Platform.isAndroid) {
        await showDialog<void>(
          context: currentContext,
          builder: (context) => const BTDialog(),
        );
      } else {
        await fluent.showDialog(
          context: currentContext,
          builder: (context) => const BTDialog(),
        );
      }

      // 延时 3 秒再重试
      await Future<void>.delayed(const Duration(seconds: 3));
      if (current()) play();
      return;
    } catch (e) {
      if (!current()) return;
      await _finishQuality(failed:true);
      if (!current()) return;
      if (automatic && await switchExtension() || !current()) return;
      isGettingWatchData.value=false;
      if (isTvEdition) {
        error.value = TvPlayback.unavailable;
      } else {
        sendMessage(Message(Text(e.toString()),time:const Duration(seconds:5)));
      }
      if(recoverableKeys.contains(canonicalKeys[index.value])){
        await _safePlayerInit(current);
        if (current()) await _requestCatalogRecovery();
      }
    }
  }

  Future<void> openBrowserPlayback() async {
    if (isTvEdition) return;
    final url = browserPlaybackUrl.value;
    if (_closing || url == null || !playbackLease.isActive ||
        !EpisodePlaybackOptions.web(url) ||
        !identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) ||
        !SearchSourceAccess.canOpen(runtime.extension.package)) return;
    final generation = _progressLoadGeneration;
    error.value = '';
    await web.stop();
    if (_closing || generation != _progressLoadGeneration || browserPlaybackUrl.value != url) return;
    final opened = await ExternalBrowserService.openWeb(url);
    if (!_closing && generation == _progressLoadGeneration && browserPlaybackUrl.value == url && !opened) {
      error.value = 'No se pudo abrir el episodio en el navegador.';
    }
  }

  static Map<String, String> _mediaHeaders(ExtensionBangumiWatch watch) =>
      <String, String>{...?watch.headers}..removeWhere(
        (key, _) => EpisodePlaybackOptions.internalHeader(key),
      );

  static bool _nativeStream(ExtensionBangumiWatch watch) =>
      watch.type == ExtensionWatchBangumiType.hls ||
      watch.type == ExtensionWatchBangumiType.mp4;

  void _addPublicServers(Iterable<ExtensionBangumiWatch> streams) {
    for (final stream in streams) {
      if ((isTvEdition && !TvPlayback.accepts(stream)) || availableServers.containsValue(stream.url)) continue;
      final host = Uri.tryParse(stream.url)?.host ?? 'Web';
      var name = host;
      var number = 2;
      while (availableServers.containsKey(name)) {
        name = '$host (${number++})';
      }
      _publicServers[name] = stream;
      availableServers[name] = stream.url;
    }
  }

  Future<ExtensionBangumiWatch> _resolveServer(String name,{bool Function()? active}) async {
    final public = _publicServers[name];
    if (public != null) return isTvEdition ? TvPlayback.onlyNative(public) : public;
    if (isTvEdition) throw const TvVideoUnavailable();
    final address = availableServers[name]!;
    if (MegaPlayback.canonical(address) != null) {
      final stream = _canUseMega(address) ? await _mega.open(address) : null;
      if (_closing || active?.call() == false) {
        throw StateError('Session ended');
      }
      return ExtensionBangumiWatch(
        type: stream == null ? ExtensionWatchBangumiType.browser : ExtensionWatchBangumiType.mp4,
        url: stream ?? address, headers: {}, downloadAllowed: false,
      )..browserFallbackUrl = address;
    }
    ExtensionBangumiWatch? result;
    try {
      result = await runtime.watch(address) as ExtensionBangumiWatch;
      if (result.type == ExtensionWatchBangumiType.browser ||
          (_nativeStream(result) && !result.url.startsWith('error://'))) {
        return result;
      }
    } catch (_) { /* Try the player page published by this server. */ }
    if(active?.call()==false)throw TimeoutException('Server resolution expired');
    return await PublicVideoResolver.resolve(address,isActive:active??()=>true) ?? result ??
        (throw StateError('Server unavailable'));
  }

  Future<bool> _openDirect(
    String url, Map<String, String> headers, bool Function() active,
    Future<bool> Function(String, Map<String, String>) open,
  ) async {
    if (!EpisodePlaybackOptions.alternateMp4(url)) return open(url, headers);
    final buffer = _buffer;
    if (buffer == null || !active()) return false;
    return buffer.openGuardedMp4(url, headers, active: active, open: open);
  }

  Future<bool> _openEpisodeServers(String episodeUrl, int generation, {
    ({Duration position, Duration duration, bool playing})? recovery,
  }) async {
    final budget = Stopwatch()..start();
    Duration remaining()=>const Duration(seconds:35)-budget.elapsed;
    final attempted = <String>{if (recovery != null) watchData!.url};
    bool active() => !_closing && generation == _progressLoadGeneration &&
        (recovery == null || (_party?.active != true && dlnaDevice.value == null &&
            _progressEpisode == index.value)) &&
        playbackLease.isActive && identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) &&
        SearchSourceAccess.canOpen(runtime.extension.package);

    bool inTime()=>active() && remaining()>Duration.zero;

    final primary = watchData!;
    Future<bool>? firstConnection;
    var inspectedPrimary = false;

    Future<bool> tryServer(ExtensionBangumiWatch candidate, String name, {Uri? variant}) async {
      if (!_nativeStream(candidate) || (isTvEdition && !TvPlayback.accepts(candidate))) return false;
      final headers = _mediaHeaders(candidate);
      if (serverReferers[name] case final referer? when !_canUseMega(availableServers[name])) {
        if (!headers.keys.any((key) => key.toLowerCase() == 'referer')) {
          headers['Referer'] = referer;
        }
      }
      for (final url in [if (variant != null) variant.toString(), candidate.url, ...EpisodePlaybackOptions.streams(candidate)]) {
        if (!active() || budget.elapsed >= const Duration(seconds: 35)) return false;
        if ((!EpisodePlaybackOptions.web(url) &&
            !(isTvEdition && candidate.type == ExtensionWatchBangumiType.mp4 &&
              EpisodePlaybackOptions.alternateMp4(url))) || !attempted.add(url)) continue;
        // The native reachability guard is mandatory. Reuse the concurrent
        // check only for the very first URL and an exact origin match.
        final pending = firstConnection;
        firstConnection = null;
        final connected = pending != null &&
            HlsSourceManifest.sameOrigin(Uri.parse(primary.url), Uri.parse(url))
            ? pending : _isHostReachable(url);
        if (!await connected || !inTime()) continue;
        await _buffer?.prepare(url);
        if (!inTime()) return false;
        final selectedVariant = variant != null && url == variant.toString();
        final openedWatch = ExtensionBangumiWatch(
          type: candidate.type,
          url: selectedVariant ? candidate.url : url,
          headers: headers,
          subtitles: candidate.subtitles,
          audioTrack: candidate.audioTrack,
          downloadAllowed: candidate.downloadAllowed,
        );
        final alreadyInspected = inspectedPrimary && identical(candidate, primary) &&
            (selectedVariant || url == primary.url);
        final early = !alreadyInspected && !selectedVariant && _canPrepareSegments(openedWatch)
            ? _startHlsProbe(openedWatch) : null;
        Future<bool> open(String address, Map<String, String> requestHeaders) {
          if (recovery == null) return _tryOpenPlayer(address, requestHeaders, active);
          return reopenEpisodeStream(player, address, requestHeaders,
              position: recovery.position, originalDuration: recovery.duration,
              resume: recovery.playing, verifyProgress: true, canResume: () => canControlPlayback,
              onSeek: _noteQualitySeek, active: active);
        }

        Uri? tvVariant;
        final opened = early == null ? await _openDirect(url, headers, active, open)
            : await _buffer!.openAutoHls(url, headers, early.result,
                active: active, open: open, onTvVariant: (uri) => tvVariant = uri);
        if (!opened || !active()) {
          early?.token.cancel('Stream did not open or selection changed');
          if (!active()) return false;
          continue;
        }
        if (!selectedVariant && (url != watchData?.url || candidate != watchData)) {
          _qualityManifest = null;
          qualityMap.clear();
        }
        _qualityVariant = selectedVariant ? variant : tvVariant;
        _qualityServer = _serverIdentity(url, name);
        currentServerName.value = name;
        _failedMirrors.remove(name);
        watchData = openedWatch;
        _episodeEnd.reset(player.state.duration);
        serverFailedMessage.value = '';
        if (early != null) {
          unawaited(_publishHlsProbe(openedWatch, early));
        } else if (_qualityManifest == null && !alreadyInspected) {
          unawaited(getQuality());
        }
        unawaited(engines.learned(episodePage(_episodeBrowserFallback), name, EpisodeEngine.native));
        return true;
      }
      return false;
    }

    String? serverPage;
    final firstName = currentServerName.value;
    if (recovery == null) {
      _qualityServer = _serverIdentity(primary.url, firstName);
      HlsSourceManifest? manifest;
      final qualityMode = Platform.isAndroid && sourceMode == SourceMode.auto
          ? SourceMode.quality : sourceMode;
      if (!isTvEdition && primary.type == ExtensionWatchBangumiType.hls && !segmented &&
          primary.audioTrack == null && EpisodePlaybackOptions.web(primary.url) &&
          (qualityMode == SourceMode.quality || qualityMode == SourceMode.data) &&
          UnifiedCatalogStore.qualityProbeEnabled && inTime()) {
        // Selecting a rendition and establishing host reachability are
        // independent. Neither check opens another video stream.
        firstConnection = _isHostReachable(primary.url);
        inspectedPrimary = true;
        manifest = await getQuality();
      }
      final variant = manifest?.preferredVariant(qualityMode)?.uri;
      if (await tryServer(primary, firstName, variant: variant)) return true;
      if (!active()) return false;
      if (attempted.isNotEmpty) {
        _failedMirrors.add(firstName);
        final failed=_qualityServer;
        _qualityServer=null; // Provider remains pending, this server has already been counted.
        await _failedServer(failed);
      }
    }

    double score(String server) => SourceScore.evaluate(UnifiedCatalogStore.observation(
      runtime.extension.package, runtime.extension.version, server: server,
    )).value(sourceMode);
    if (isTvEdition && inTime() && _tvCandidates.isNotEmpty) {
      await loadTvServers(sameAudio: firstName, budget: remaining());
    }
    final candidates = availableServers.keys.where((name) =>
        primary.type != ExtensionWatchBangumiType.browser || availableServers[name] != primary.url || _canUseMega(availableServers[name]));
    final names = ServerChoices.ranked(candidates, firstName, _failedMirrors, score);
    for (final name in names) {
      if (!inTime()) break;
      _failedMirrors.add(name);
      serverFailedMessage.value = 'Probando servidor "$name"…';
      try {
        final left=remaining();
        if(left<=Duration.zero) break;
        final candidate = await _resolveServer(name,active:inTime)
            .timeout(left<const Duration(seconds:10)?left:const Duration(seconds:10));
        if (!active()) return false;
        if (EpisodePlaybackOptions.delivery(candidate) == EpisodeDelivery.browser) {
          serverPage ??= candidate.url;
          continue;
        }
        for (final stream in [candidate, ...candidate.publicStreams]) {
          if (await tryServer(stream, name)) return true;
        }
      } catch (_) { /* The next server may still be usable. */ }
      if (active()) await _failedServer(name);
    }

    // A web page cannot preserve the playback position and audio group.
    if (recovery != null) return false;
    if (!isTvEdition && active() && _episodeBrowserFallback == null && !segmented) {
      _episodeBrowserFallback = serverPage;
      if (serverPage != null) return false;
      // The generic episode page cannot guarantee the selected audio track.
      if(!inTime() || ServerChoices.group(firstName).isNotEmpty) return false;
      final opened = await PublicVideoResolver.resolve(episodeUrl, isActive: inTime)
          .timeout(remaining(),onTimeout:()=>null);
      if (!active()) return false;
      _episodeBrowserFallback = opened?.browserFallbackUrl ??
          (opened != null && opened.type == ExtensionWatchBangumiType.browser ? opened.url : serverPage);
      if (opened == null) return false;
      if (_nativeStream(opened)) {
        _addPublicServers([opened, ...opened.publicStreams]);
        for (final entry in _publicServers.entries) {
          if (await tryServer(entry.value, entry.key)) return true;
        }
      }
    }
    return false;
  }

  Future<void> getWatchData() async {
    final generation = _progressLoadGeneration;
    final requestedIndex = index.value;
    watchData = null;
    subtitles.clear();
    _mega.reset();
    availableServers.clear();
    serverReferers.clear();
    _publicServers.clear();
    _tvCandidates.clear();
    cancelTvServers();
    _episodeBrowserFallback = null;
    serverFailedMessage.value = '';
    currentServerName.value = '';
    if (!identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) ||
        !SearchSourceAccess.canOpen(runtime.extension.package)) {
      throw StateError('Source unavailable');
    }
    final playUrl = playList[requestedIndex].url;
    final cached = prepared;
    prepared = null;
    late final ExtensionBangumiWatch data;
    try {
      data = cached != null && requestedIndex == playIndex
          ? cached
          : await (Platform.isAndroid && !isTvEdition
              ? runtime.watch(playUrl).timeout(const Duration(seconds: 12))
              : runtime.watch(playUrl)) as ExtensionBangumiWatch;
    } catch (_) {
      if (_closing || generation != _progressLoadGeneration ||
          !identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) ||
          !SearchSourceAccess.canOpen(runtime.extension.package)) rethrow;
      if (isTvEdition) rethrow;
      final lookup = PublicVideoResolver.resolve(
        playUrl,
        isActive: () => !_closing && generation == _progressLoadGeneration &&
            identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) &&
            SearchSourceAccess.canOpen(runtime.extension.package),
      );
      final fallback = await (Platform.isAndroid
          ? lookup.timeout(const Duration(seconds: 8)) : lookup);
      if (fallback == null) rethrow;
      data = fallback;
    }
    if (_closing || generation != _progressLoadGeneration) return;
    if (!identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) ||
        !SearchSourceAccess.canOpen(runtime.extension.package)) {
      throw StateError('Source unavailable');
    }
    if (data.type == ExtensionWatchBangumiType.browser && !EpisodePlaybackOptions.web(data.url)) {
      throw StateError('La fuente devolvió una dirección web no válida.');
    }
    if (isTvEdition) {
      watchData = TvPlayback.onlyNative(data);
      final name = data.headers?['X-Primary-Server']?.trim();
      final label = name == null || name.isEmpty ? runtime.extension.name : name;
      _publicServers[label] = data;
      availableServers[label] = data.url;
      currentServerName.value = label;
      serverReferers.addAll(TvPlayback.referers(data));
      _tvCandidates.addAll(TvPlayback.pending(data));
      _addPublicServers(data.publicStreams);
      if (sourceMode == SourceMode.auto || sourceMode == SourceMode.quality) {
        final best = tvFileQualities.firstOrNull;
        final current = EpisodePlaybackOptions.rendition(data);
        if (best != null && current != null && best.height > current.height) {
          watchData = _publicServers[best.server]!;
          currentServerName.value = best.server;
        }
      }
      return;
    }
    watchData = data;
    _episodeBrowserFallback = data.browserFallbackUrl;
    final headers = data.headers;
    availableServers.assignAll(EpisodePlaybackOptions.serverMap(headers?['X-Servers']));
    serverReferers.addAll(EpisodePlaybackOptions.serverMap(headers?['X-Server-Referers']));
    currentServerName.value = headers?['X-Primary-Server'] ??
        (availableServers.isNotEmpty ? availableServers.keys.first : '');
    for (final item in data.serverChoices.entries) {
      availableServers.putIfAbsent(item.key, () => item.value);
    }
    if (data.type == ExtensionWatchBangumiType.browser && _canUseMega(data.url) &&
        !availableServers.containsValue(data.url)) {
      final name = availableServers.containsKey('Mega') ? 'Mega (SDK)' : 'Mega';
      availableServers.putIfAbsent(name, () => data.url);
      if (currentServerName.value.isEmpty) currentServerName.value = name;
    }
    if (_nativeStream(data) && ((data.browserFallbackUrl != null && availableServers.isEmpty) ||
        data.publicStreams.isNotEmpty)) {
      _addPublicServers([data, ...data.publicStreams]);
      if (currentServerName.value.isEmpty) {
        currentServerName.value = availableServers.entries
            .firstWhere((entry) => entry.value == data.url).key;
      }
    }
    if (segmented || data.type == ExtensionWatchBangumiType.torrent ||
        data.type == ExtensionWatchBangumiType.browser) return;
    final pin = engines.matchFavorite(availableServers.keys);
    if (Platform.isAndroid && pin == null && data.publicStreams.isNotEmpty &&
        availableServers[currentServerName.value] == data.url) {
      _publicServers[currentServerName.value] = data;
    }
    if (Platform.isAndroid && pin == null &&
        (sourceMode == SourceMode.auto || sourceMode == SourceMode.quality)) {
      final best = tvFileQualities.firstOrNull;
      if (best != null && best.server != currentServerName.value) {
        watchData = _publicServers[best.server]!;
        currentServerName.value = best.server;
      }
    }
    if (pin == null || pin == currentServerName.value) return;
    bool active() => !_closing && generation == _progressLoadGeneration &&
        requestedIndex == index.value && playbackLease.isActive &&
        identical(ExtensionUtils.runtimes[runtime.extension.package], runtime) &&
        SearchSourceAccess.canOpen(runtime.extension.package);
    try {
      final preferred = await _resolveServer(pin, active: active)
          .timeout(const Duration(seconds: 8));
      if (!active()) return;
      if (EpisodePlaybackOptions.delivery(preferred) == EpisodeDelivery.direct) {
        watchData = preferred;
        currentServerName.value = pin;
        _episodeBrowserFallback = preferred.browserFallbackUrl ?? _episodeBrowserFallback;
        return;
      }
    } catch (_) { /* Keep the primary if its language is compatible. */ }
    if (active() && ServerChoices.group(pin) != ServerChoices.group(currentServerName.value)) {
      // Let the existing bounded recovery loop try the remaining same-audio mirrors.
      watchData = ExtensionBangumiWatch(type: ExtensionWatchBangumiType.hls,
          url: 'error://preferred-server', headers: {'X-Servers': jsonEncode({
            for (final n in ServerChoices.alternatives(availableServers.keys, pin))
              n: availableServers[n],
          })});
      currentServerName.value = pin;
    }
  }

  // Cambia al servidor — extrae su stream URL on-demand llamando watch(embedUrl)
  Future<void> switchServer(String name)async{
    if(_closing||segmented||_qualityChanging||isGettingWatchData.value||
      !availableServers.containsKey(name)||!SearchSourceAccess.canOpen(runtime.extension.package))return;
    _recoveryTimer?.cancel();
    _qualityChanging=true;
    unawaited(_activity.close());
    final generation=_progressLoadGeneration;
    serverFailedMessage.value='';
    isGettingWatchData.value=true;
    final old=watchData,oldName=currentServerName.value,oldPosition=player.state.position,oldDuration=player.state.duration;
    final oldManifest = _qualityManifest, oldVariant = _qualityVariant;
    final resume = canControlPlayback && (player.state.playing || _progressEpisode == null);
    var replaced = false;
    try{
      final raw = await _resolveServer(name).timeout(const Duration(seconds: 10));
      if(_closing||generation!=_progressLoadGeneration)return;
      if (raw.type == ExtensionWatchBangumiType.browser && _canUseMega(raw.url)) {
        if (_party?.active == true) throw StateError('Native playback required');
        await player.pause();
        currentServerName.value = name;
        await _showPage(raw.url, EpisodeEngine.web, generation, canRetry: true);
        return;
      }
      if (!_nativeStream(raw) || raw.url.startsWith('error://')) throw StateError('Server unavailable');
      final headers = _mediaHeaders(raw);
      if(!_canUseMega(availableServers[name])&&!headers.keys.any((k)=>k.toLowerCase()=='referer')&&serverReferers[name]!=null)headers['Referer']=serverReferers[name]!;
      if(!await _isHostReachable(raw.url)||_closing||generation!=_progressLoadGeneration)throw StateError('Server unavailable');
      await _finishQuality();
      if (_closing || generation != _progressLoadGeneration) return;
      replaced = true;
      _beginQuality();_qualityServer=name;
      currentServerName.value=name;
      watchData=ExtensionBangumiWatch(type:raw.type,url:raw.url,headers:headers,
        subtitles:raw.subtitles,audioTrack:raw.audioTrack,downloadAllowed:raw.downloadAllowed);
      _isAutoSeekPosition=true;
      final switched=await _openAtPosition(raw.url,headers,oldPosition,oldDuration,generation,resume:resume);
      if(!switched)throw StateError('Server unavailable');
      if (_closing || generation != _progressLoadGeneration) return;
      browserPlaybackUrl.value = null;
      error.value = '';
      _progressEpisode = index.value;
      _clearRoomPlaybackIssue();
      if(raw.audioTrack!=null)await player.setAudioTrack(AudioTrack.uri(raw.audioTrack!));
    }catch(_){
      if(!_closing&&generation==_progressLoadGeneration){
        if(replaced){
          await _finishQuality(failed:true);
          if (_closing || generation != _progressLoadGeneration) return;
          watchData=old;currentServerName.value=oldName;
          if(old!=null && EpisodePlaybackOptions.delivery(old) == EpisodeDelivery.direct){
            _beginQuality();_qualityServer=_serverIdentity(old.url,oldName);
            _qualityManifest = oldManifest;
            _qualityVariant = oldVariant;
            final restored = await _openAtPosition(oldVariant?.toString() ?? old.url,
                old.headers,oldPosition,oldDuration,generation,resume:resume);
            if (_closing || generation != _progressLoadGeneration) return;
            if (restored) {
              if (oldManifest != null) {
                preparedManifest = oldManifest;
                unawaited(getQuality());
              }
              if (old.audioTrack != null) await player.setAudioTrack(AudioTrack.uri(old.audioTrack!));
            } else {
              _progressEpisode = null;
              await _finishQuality(failed: true);
            }
          }
        }else{await _failedServer(name);}
        serverFailedMessage.value='Servidor "$name" no disponible. Intenta otro.';
      }
    }finally{
      _qualityChanging=false;
      if (!_closing && generation == _progressLoadGeneration) {
        isGettingWatchData.value = false;
        _updateSkips();
        _attachActivity();
      }
      _refreshResolution();
      _party?.changed();
    }
  }

  // 获取 torrent 媒体文件
  Future<bool> getTorrentMediaFile() async {
    _cancelTorrentLoad('New torrent request');
    final token = CancelToken();
    final generation = _progressLoadGeneration;
    final source = watchData!.url;
    _torrentCancellation = token;
    bool current() => !_closing && generation == _progressLoadGeneration &&
      identical(_torrentCancellation, token) && !token.isCancelled;
    Directory? temporary;
    TorrentLease? acquired;
    try {
      if (Get.find<MainController>().btServerisRunning.value == false) {
        await BTServerUtils.startServer();
      }
      if (!current()) return false;
      sendMessage(Message(Text('video.torrent-downloading'.i18n)));
      // Each request owns its temporary file; overlapping canceled requests
      // cannot overwrite another episode's torrent metadata.
      temporary = await Directory(JiruHubDirectory.getCacheDirectory)
          .createTemp('episode-torrent-');
      if (!current()) return false;
      final file = File(path.join(temporary.path, 'media.torrent'));
      await dio.download(source, file.path, cancelToken: token);
      if (!current()) return false;
      final bytes = await file.readAsBytes();
      if (!current()) return false;
      acquired = await BTServerApi.acquireTorrent(bytes, isActive: current);
      if (!current()) return false;
      final files = await BTServerApi.getFileList(acquired.infoHash, cancelToken: token);
      if (!current()) return false;
      _torrentLease = acquired;
      _torrenHash = acquired.infoHash;
      acquired = null;
      torrentMediaFileList.clear();
      for (final file in files) {
        if (isEpisodeSubtitle(file)) {
          subtitles.add(SubtitleTrack.uri(
            '${BTServerApi.baseApi}/torrent/$_torrenHash/$file',
            title: path.basename(file),
          ));
        } else {
          torrentMediaFileList.add(file);
        }
      }
      return true;
    } catch (_) {
      if (!current()) return false;
      rethrow;
    } finally {
      if (identical(_torrentCancellation, token)) _torrentCancellation = null;
      if (acquired != null) {
        try { await acquired.release(); }
        catch (error) { logger.warning('Torrent cleanup failed: $error'); }
      }
      if (temporary != null) {
        try { await temporary.delete(recursive: true); } catch (_) {}
      }
    }
  }

  // 获取画质
  bool _canPrepareSegments(ExtensionBangumiWatch watch) =>
      _buffer != null && !segmented && _party?.active != true && dlnaDevice.value == null &&
      watch.type == ExtensionWatchBangumiType.hls && watch.audioTrack == null &&
      UnifiedCatalogStore.qualityProbeEnabled;

  _HlsProbe _startHlsProbe(ExtensionBangumiWatch watch) {
    _manifestCancellation?.cancel('New manifest');
    final cached = preparedManifest;
    preparedManifest = null;
    final token = DiscoverCancellation();
    _manifestCancellation = token;
    return (
      generation: _progressLoadGeneration,
      token: token,
      result: cached != null && cached.master == Uri.tryParse(watch.url)
          ? Future<HlsSourceManifest?>.value(cached)
          : UnifiedPlaybackSelection.inspect(watch, token),
    );
  }

  Future<HlsSourceManifest?> getQuality() async {
    final watch = watchData;
    if (_closing) return null;
    if (watch == null || watch.type != ExtensionWatchBangumiType.hls) {
      _manifestCancellation?.cancel('Non-HLS media');
      _qualityManifest = null;
      _qualityVariant = null;
      qualityMap.clear();
      return null;
    }
    return _publishHlsProbe(watch, _startHlsProbe(watch));
  }

  Future<HlsSourceManifest?> _publishHlsProbe(ExtensionBangumiWatch watch, _HlsProbe probe) async {
    final manifest = await probe.result;
    if (_closing || probe.token.cancelled || probe.generation != _progressLoadGeneration ||
        !identical(watch, watchData)) {
      return null;
    }
    _qualityManifest=manifest;qualityMap.clear();
    if(manifest==null)return null;
    final independent=manifest.variants.where((v)=>v.independent).toList();
    if (isTvEdition) independent.sort(TvVideoPolicy.highestFirst);
    if(!segmented && independent.isNotEmpty){
      if (!isTvEdition) qualityMap['Auto (HLS)']=manifest.master.toString();
      for(final v in independent){
        final label=v.quality.label.isEmpty?'HLS':v.quality.label;
        var unique=label,n=2;
        while(qualityMap.containsKey(unique)){unique='$label · $n';n++;}
        qualityMap[unique]=v.uri.toString();
      }
      if (isTvEdition) qualityMap['Auto (HLS)']=manifest.master.toString();
    }
    return manifest;
  }

  // 播放 torrent 媒体文件
  void playTorrentFile(String file) {
    if (_closing) return;
    currentTorrentFile.value = file;
    (player.platform as NativePlayer).setProperty("network-timeout", "60");
    player.open(Media('${BTServerApi.baseApi}/torrent/$_torrenHash/$file'));
  }

  // 切换全屏
  Future<void> toggleFullscreen() async {
    if (_closing) return;
    final target = !isFullScreen.value;
    if (isTvEdition) {
      isFullScreen.value = target;
      return;
    }
    if (Platform.isAndroid) {
      await SystemChrome.setEnabledSystemUIMode(
        target ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
      if (!_closing) {
        await SystemChrome.setPreferredOrientations(target
            ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
            : LayoutUtils.isTablet ? [] : [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
      }
    } else {
      await WindowManager.instance.setFullScreen(target);
    }
    if (!_closing) {
      isFullScreen.value = target;
    } else if (target && !Platform.isAndroid) {
      await WindowManager.instance.setFullScreen(false);
    }
  }

  // 切换画质
  Future<bool> _openAtPosition(String url, Map<String, String>? headers,
      Duration position, Duration originalDuration, int generation, {required bool resume}) async {
    if (_closing || generation != _progressLoadGeneration || !playbackLease.isActive) return false;
    _startupMs = null;
    _awaitingSubtitle = false;
    await _buffer?.prepare(url);
    bool active() => !_closing && generation == _progressLoadGeneration && playbackLease.isActive;
    Future<bool> open(String address, Map<String, String> requestHeaders) =>
        reopenEpisodeStream(player, address, requestHeaders, position: position,
            originalDuration: originalDuration, resume: resume, canResume:()=>canControlPlayback,
            onSeek: _noteQualitySeek, active: active);
    final watch = watchData;
    final useMaster = watch != null && url == watch.url && _qualityVariant == null &&
        _canPrepareSegments(watch);
    final early = useMaster && _qualityManifest == null ? _startHlsProbe(watch) : null;
    Uri? tvVariant;
    final opened = useMaster
        ? await _buffer!.openAutoHls(url, headers ?? const {},
            early?.result ?? Future.value(_qualityManifest), active: active, open: open,
            // A manual return to Auto must respect the user's choice.
            onTvVariant: early == null ? null : (uri) => tvVariant = uri)
        : await _openDirect(url, headers ?? const {}, active, open);
    if (!opened || !active()) {
      early?.token.cancel('Cancelled quality or server change');
      return false;
    }
    _episodeEnd.reset(player.state.duration);
    if (early != null) {
      if (tvVariant != null) _qualityVariant = tvVariant;
      unawaited(_publishHlsProbe(watch!, early));
    } else if (_qualityManifest == null) {
      unawaited(getQuality());
    }
    _loadEpisodeSubtitles();
    return true;
  }

  Future<void> switchQuality(String qualityUrl)async{
    final watch=watchData,manifest=_qualityManifest;
    if(_closing||segmented||_qualityChanging||isGettingWatchData.value||watch==null||manifest==null||
        !qualityMap.containsValue(qualityUrl)||!SearchSourceAccess.canOpen(runtime.extension.package))return;
    final uri=Uri.tryParse(qualityUrl);
    if(uri==null||uri!=manifest.master&&!manifest.variants.any((v)=>v.uri==uri&&v.independent))return;
    final previous = _qualityVariant;
    if (uri == (previous ?? manifest.master)) return;
    _recoveryTimer?.cancel();
    _qualityChanging = true;
    unawaited(_activity.close());
    final generation = _progressLoadGeneration, position = player.state.position;
    final total = player.state.duration, resume = player.state.playing;
    final server = _qualityServer;
    bool current() => !_closing && generation == _progressLoadGeneration &&
        identical(watchData, watch) && playbackLease.isActive;
    Future<bool> open(Uri? variant) async {
      _beginQuality();
      _qualityServer = server;
      _qualityManifest = manifest;
      _qualityVariant = variant;
      _isAutoSeekPosition = true;
      return _openAtPosition(variant?.toString() ?? watch.url, watch.headers,
          position, total, generation, resume: resume);
    }

    try {
      await _finishQuality();
      if (!current()) return;
      if (!await open(uri == manifest.master ? null : uri)) {
        if (!current()) return;
        await _finishQuality(failed: true);
        if (!current()) return;
        final restored = await open(previous);
        if (!current()) return;
        if (!restored) {
          _progressEpisode = null;
          serverFailedMessage.value = 'video.quality-failed'.i18n;
          await _finishQuality(failed: true);
          return;
        }
        sendMessage(Message(Text('video.quality-restored'.i18n)));
      }
      if (!current()) return;
      preparedManifest = manifest;
      await getQuality();
      if (current() && watch.audioTrack != null) {
        await player.setAudioTrack(AudioTrack.uri(watch.audioTrack!));
      }
    } finally {
      _qualityChanging = false;
      if (current()) {
        _updateSkips();
        _attachActivity();
      }
      _refreshResolution();
      _party?.changed();
    }
  }

  void _loadEpisodeSubtitles() {
    if (watchData?.type != ExtensionWatchBangumiType.torrent) {
      subtitles.removeWhere((t) => t.uri && Uri.tryParse(t.id)?.scheme != 'file');
    }
    subtitles.addAll((watchData?.subtitles ?? []).map((e) =>
        SubtitleTrack.uri(e.url, language: e.language, title: e.title)));
    _restoreSubtitle(player.state.tracks.subtitle, initial: true);
  }

  void _restoreSubtitle(List<SubtitleTrack> embedded, {bool initial = false}) {
    final title = JiruHubStorage.getSetting(SettingKey.subtitleLastTitleSelected);
    final language = JiruHubStorage.getSetting(SettingKey.subtitleLastLanguageSelected);
    final selected = preferredEpisodeSubtitle([...embedded, ...subtitles],
        title: title, language: language);
    _awaitingSubtitle = selected == null && (title != null || language != null);
    if (!initial && selected == null) return;
    final track = selected ?? SubtitleTrack.no();
    if (player.state.track.subtitle != track) unawaited(_selectSubtitle(track));
  }

  Future<void> _selectSubtitle(SubtitleTrack subtitle) async {
    try {
      await player.setSubtitleTrack(subtitle);
    } catch (_) {
      if (!_closing) sendMessage(Message(Text('video.subtitle-load-failed'.i18n)));
    }
  }

  void setSubtitleTrack(SubtitleTrack subtitle) {
    _awaitingSubtitle = false;
    unawaited(_selectSubtitle(subtitle));
    JiruHubStorage.setSetting(
      SettingKey.subtitleLastLanguageSelected,
      subtitle.language,
    );
    JiruHubStorage.setSetting(
      SettingKey.subtitleLastTitleSelected,
      subtitle.title,
    );
  }

  // Capture before stopping or changing episodes: libmpv may reset duration.
  Future<void> _recordEpisodeProgress({bool completed=false}) async {
    final window=playbackWindow;
    if(window!=null){
      if(_windowReady&&!_segmentCompleted&&!_segmentFinishing&&window.segment.matchesDuration(player.state.duration.inSeconds)){
        await EpisodeProgressStore.recordWindow(window,player.state.position.inSeconds).catchError((Object _){});
      }
      return;
    }
    final i=_progressEpisode;
    if(i==null||i<0||i>=playList.length||dlnaDevice.value!=null||
        isGettingWatchData.value)return;
    final ep=playList[i];
    final state = player.state;
    final total = _episodeEnd.expected(state.duration).inSeconds;
    final position = state.position.inSeconds;
    // Switching episodes and closing also save progress. Don't replace a
    // completed entry with mpv's last sampled position just short of EOF.
    completed = completed || _episodeEnd.reached(state);
    if(total<=0||(!completed&&position<=0))return;
    // Snapshot the active episode before stopping or changing the playlist.
    // A missing screenshot must never discard watch history.
    final history = History()
      ..url = detailUrl
      ..cover = cover
      ..episodeGroupId = episodeGroupId
      ..package = runtime.extension.package
      ..type = runtime.extension.type
      ..episodeId = i
      ..episodeTitle = ep.name
      ..title = title
      ..progress = (completed ? total : position.clamp(0, total)).toString()
      ..totalProgress = total.toString();
    await EpisodeProgressStore.record(package:runtime.extension.package,url:detailUrl,
      group:episodeGroupId,episodeName:ep.name,episodeUrl:ep.url,
      position:completed?total:position,duration:total,completed:completed,canonicalKey:progressKeyAt(i),
      edition:canonicalEditions[i]??EpisodeEdition.unknown,scope:_scope(i))
      .catchError((Object _){});
    await _persistHistory(history);
  }

  // Serialize rapid episode changes and close/reopen so an older save cannot
  // replace a newer session. Canonical windows use EpisodeProgressStore and
  // are projected into Home with their verified timeline, not physical time.
  static Future<void> _historyWrites = Future<void>.value();
  static Future<void> _persistHistory(History history) {
    final next = _historyWrites.then((_) async {
      final previous = await DatabaseService.getLatestAnimeHistory(history.package, history.url);
      if (previous != null && previous.date.isAfter(history.date)) return;
      if (history.cover?.isNotEmpty != true) history.cover = previous?.cover;
      await DatabaseService.putHistory(history);
      if (Get.isRegistered<HomePageController>()) {
        await Get.find<HomePageController>().refreshHistory();
      }
    });
    _historyWrites = next.catchError((Object error) {
      logger.warning('Could not save watch history: $error');
    });
    return _historyWrites;
  }

  // 判断文件是否是字幕
  // 发送消息
  void sendMessage(Message message) {
    if (!_closing) _messages.add(message);
  }

  // 切换侧边栏
  void toggleSideBar(SidebarTab tab) {
    if (showSidebar.value) {
      showSidebar.value = false;
      return;
    }
    initSidebarTab.value = tab;
    showSidebar.value = true;
  }

  // 添加本地字幕文件
  Future<void> addSubtitleFile() async {
    final generation = _progressLoadGeneration;
    bool current() => !_closing && generation == _progressLoadGeneration;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: episodeSubtitleExtensions,
        allowMultiple: false,
      );
      final file = result?.files.singleOrNull;
      if (file == null || file.path == null || !current()) return;
      final track = await importEpisodeSubtitle(file.path!, file.name);
      if (current() && !subtitles.contains(track)) subtitles.add(track);
    } catch (_) {
      if (current()) sendMessage(Message(Text('video.subtitle-load-failed'.i18n)));
    }
  }

  Future<void> _queueDLNA(Future<void> Function() action) {
    final work = _dlnaCommands.then((_) => action()).catchError((Object error) {
      logger.warning('DLNA operation failed: $error');
    });
    _dlnaCommands = work;
    return work;
  }

  // Serialize connection changes so a late connect cannot restart polling or
  // leave the previous remote device playing after disconnect/close.
  Future<void> connectDLNADevice(DLNADevice device) async {
    if (_closing) return;
    if(segmented){sendMessage(Message(const Text('Los intervalos verificados no admiten DLNA.')));return;}
    if (_party?.active==true) {
      sendMessage(Message(Text(JiruHubStorage.getSetting(SettingKey.language)=='es'
        ?'Sal de la sala antes de transmitir a otro dispositivo.':'Leave the room before casting.')));
      return;
    }
    if (watchData == null) {
      sendMessage(Message(Text('等待视频加载'.i18n)));
      return;
    }
    final url = watchData!.url;
    if (EpisodePlaybackOptions.alternateMp4(url) || Uri.tryParse(url)?.host == '127.0.0.1') {
      sendMessage(Message(Text('video.internal-only'.i18n)));
      return;
    }
    final generation = ++_dlnaGeneration;
    _dlnaPoller.stop();
    unawaited(_activity.close());
    dlnaDevice.value = device;
    _syncSamplingTimers(false);
    bool current() => !_closing && generation == _dlnaGeneration &&
      identical(dlnaDevice.value, device);
    await _queueDLNA(() async {
      if (!current()) return;
      final previous = _activeDLNADevice;
      _activeDLNADevice = null;
      if (previous != null && !identical(previous, device)) {
        try { await previous.stop(); } catch (_) {}
      }
      if (!current()) return;
      var connected = false;
      try {
        await device.setUrl(url);
        if (!current()) return;
        await device.play();
        if (!current()) return;
        await player.stop();
        if (!current()) return;
        _activeDLNADevice = device;
        connected = true;
        _dlnaPoller.start((pollCurrent) => _getDLNAStatus(
          device, () => current() && pollCurrent()));
      } finally {
        if (!connected) {
          try { await device.stop(); } catch (_) {}
          if (current()) {
            dlnaDevice.value = null;
            _syncSamplingTimers(player.state.playing);
          }
        }
      }
    });
  }

  Future<void> disconnectDLNADevice() {
    ++_dlnaGeneration;
    _dlnaPoller.stop();
    dlnaDevice.value = null;
    if (!_closing) _syncSamplingTimers(player.state.playing);
    return _queueDLNA(() async {
      final device = _activeDLNADevice;
      _activeDLNADevice = null;
      if (device != null) await device.stop();
    });
  }

  Future<void> _getDLNAStatus(DLNADevice device, bool Function() current) async {
    if (!current()) return;
    final transportInfo = await device.getTransportInfo();
    if (!current()) return;
    isPlaying.value = transportInfo.contains('PLAYING');
    final dlnaPosition = await device.position();
    if (!current()) return;
    final positionParser = PositionParser(dlnaPosition);
    final absTimeArr = positionParser.AbsTime.split(':');
    position.value = Duration(
      hours: int.parse(absTimeArr[0]),
      minutes: int.parse(absTimeArr[1]),
      seconds: int.parse(absTimeArr[2]),
    );
    duration.value = Duration(seconds: positionParser.TrackDurationInt);
  }

  // Verifica si el host de una URL es alcanzable vía TCP.
  // Dart maneja EHOSTUNREACH (errno 113) limpiamente;
  // libmpv/libavformat tienen un bug que causa SIGSEGV con ese errno.
  Future<bool> _isHostReachable(String url) async {
    // The guarded media session performs the actual pinned TLS connection.
    if (EpisodePlaybackOptions.alternateMp4(url)) return true;
    try {
      final uri = Uri.parse(url);
      if (!uri.hasAuthority || uri.host.isEmpty) return true;
      final port = (uri.hasPort && uri.port > 0)
          ? uri.port
          : (uri.scheme == 'https' ? 443 : 80);
      final socket = await Socket.connect(
        uri.host,
        port,
        timeout: const Duration(seconds: 4),
      );
      socket.destroy();
      logger.info('Host alcanzable: ${uri.host}:$port');
      return true;
    } on SocketException catch (e) {
      logger.severe('Host inalcanzable: ${Uri.tryParse(url)?.host} — ${e.message}');
      return false;
    } catch (_) {
      return true; // Error desconocido: dejar que libmpv lo intente
    }
  }

  Future<bool> _tryOpenPlayer(
    String url, Map<String, String> headers, bool Function() active,
  ) async {
    if (!active()) return false;
    final window = playbackWindow;
    if (window == null) {
      final clock = Stopwatch()..start();
      // Hold a guest's new episode until its identity and duration match.
      final opened = _following||_party?.holding==true
          ? await reopenEpisodeStream(player, url, headers,
              position: Duration.zero, originalDuration: Duration.zero,
              resume: false, onSeek: _noteQualitySeek, active: active)
          : await startEpisodeStream(player, url, headers, active: active);
      if (opened && active()) _startupMs = clock.elapsedMilliseconds;
      return opened;
    }
    // Validate the real duration while paused before revealing a segment.
    // No guessed timestamps, and alternate servers must match the same cut.
    try{
      _windowReady=false;
      await player.open(Media(url,httpHeaders:headers),play:false);
      final clock=Stopwatch()..start();
      while(active()&&player.state.duration.inSeconds<=0&&clock.elapsed<const Duration(seconds:8)){
        await Future<void>.delayed(const Duration(milliseconds:100));
      }
      if(!active()||!window.segment.matchesDuration(player.state.duration.inSeconds)){
        await player.stop();return false;
      }
      await player.seek(Duration(seconds:window.initial));
      final seeking=Stopwatch()..start();
      while(active()&&(player.state.position.inSeconds-window.initial).abs()>1&&seeking.elapsed<const Duration(seconds:4)){
        await Future<void>.delayed(const Duration(milliseconds:100));
      }
      if(!active()||(player.state.position.inSeconds-window.initial).abs()>1||
          player.state.position.inSeconds<window.segment.start){await player.stop();return false;}
      _lastPhysical=player.state.position.inSeconds;
      _windowReady=true;
      await player.play();
      return true;
    }catch(_){_windowReady=false;try{await player.stop();}catch(_){}return false;}
  }

  // Inicializa mpv con una fuente local de video negro (sin red).
  // REQUERIDO antes de que el usuario navegue atrás cuando player.open()
  // nunca fue llamado: sin esto, mpv_render_context_free (video_output_dispose)
  // crashea con SIGSEGV porque el pipeline de render nunca procesó frames.
  Future<void> _safePlayerInit(bool Function() current) async {
    if (_nativePlayer == null || !current()) return;
    try {
      // av://lavfi:color genera frames localmente sin red — siempre disponible
      // play:false evita que mpv empiece a reproducir (wakelock=1)
      await player.open(
        Media('av://lavfi:color=black:size=2x2:rate=1'),
        play: false,
      );
      // Esperar a que mpv procese el open antes de stop()
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!current()) return;
      await player.stop();
      // Esperar a que el stop complete (estado 'idle') antes de retornar
      // Si retornamos muy rápido y el usuario navega atrás, video_output_dispose
      // puede correr mientras el stop aún está en progreso → crash
      await Future<void>.delayed(const Duration(milliseconds: 500));
      logger.info('_safePlayerInit completado');
    } catch (e) {
      logger.severe('_safePlayerInit error: $e');
      try {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!current()) return;
        await player.stop();
      } catch (_) {}
    }
  }

  // 播放器相关操作
  Future<void> playOrPause() async {
    if(!allowPartyControl())return;
    if (_closing||segmented&&(!_windowReady||_segmentFinishing)) return;
    if (dlnaDevice.value == null) {
      if (interrupted) {
        await retryInterrupted();
      } else {
        await player.playOrPause();
      }
      return;
    }
    if (isPlaying.value) {
      await dlnaDevice.value!.pause();
    } else {
      await dlnaDevice.value!.play();
    }
  }

  Future<void> seek(Duration duration) async {
    if (_closing||!allowPartyControl()) return;
    _noteQualitySeek();
    if (dlnaDevice.value == null) {
      if(segmented){if(_windowReady&&!_segmentFinishing)await player.seek(playbackWindow!.physical(duration));}
      else {
        final generation = _progressLoadGeneration;
        await player.seek(duration);
        if (!_closing && generation == _progressLoadGeneration) {
          _party?.hostSeeked(duration.inMilliseconds);
        }
      }
      return;
    }
    final device = dlnaDevice.value!;
    final generation = _dlnaGeneration;
    final curr = await device.position();
    if (_closing || generation != _dlnaGeneration ||
        !identical(device, dlnaDevice.value)) return;
    final diff = duration - position.value;
    await device.seekByCurrent(curr, diff.inSeconds);
  }

  Future<void> close() => _shutdownRegistration.close();

  Future<void> _close() async {
    final interruptedAtClose = interrupted;
    if(_boundPlayer!=null)DesktopRoom.shared.detach(_boundPlayer!);
    if(_boundPlayer!=null)_party=null;
    final saveProgress=_recordEpisodeProgress();
    final saveQuality=_finishQuality();
    _closing = true;
    _mega.reset();
    _medals.reset();
    anime4K.dispose();
    _sourceRequest?.cancel('Player closed');
    _sourceRequest = null;
    cues.dispose();
    if (isFullScreen.value) {
      isFullScreen.value=false;
      if (!Platform.isAndroid) WindowManager.instance.setFullScreen(false).ignore();
    }
    final stopActivity = _activity.close();
    cancelTvServers();
    final stopWeb = isTvEdition ? Future<void>.value() : web.stop();
    _buffer?.cancel();
    _samplingTimers.dispose();
    for (final worker in _settingWorkers) {
      worker.dispose();
    }
    _settingWorkers.clear();
    final cancellations = [
      for (final subscription in _playerSubscriptions) subscription.cancel(),
      if (_party != null && _boundPlayer==null) _party!.dispose(),
      if (_tastePermission != null) _tastePermission!.cancel(),
    ];
    _playerSubscriptions.clear();
    final cancelSubtitles = _subtitleChanges?.cancel();
    final stopRenderer = _subtitleRenderer?.close();
    _cancelTorrentLoad('Player closed');
    _messages.dispose();
    cuurentMessageWidget.value = null;
    _dlnaPoller.dispose();
    // Remote cleanup has its own serialized, error-handled queue. A slow LAN
    // device must not delay native teardown or the next home preview.
    unawaited(disconnectDLNADevice());
    _manifestCancellation?.cancel('Player closed');
    _recoveryTimer?.cancel();
    try {
    await Future.wait<void>([
      ...cancellations,
      _flushSettings(),
      stopActivity,
      if (cancelSubtitles != null) cancelSubtitles,
      if (stopRenderer != null) stopRenderer,
      saveProgress,
      saveQuality,
      stopWeb,
    ]);
    await _flushTaste();
    _resetTaste();
    final tracking=canonicalKeys[index.value];
    if (!interruptedAtClose && _progressEpisode == index.value && !_recovering&&(!segmented||_segmentCompleted&&playbackWindow!.last)&&JiruHubStorage.getSetting(SettingKey.autoTracking)==true && anilistID != "" &&
      (canonicalKeys.isEmpty||tracking?.releaseId.toString()==anilistID&&tracking!.number>0)) {
      AniListProvider.editList(
        status: AnilistMediaListStatus.current,
        progress: tracking?.number??index.value + 1,
        mediaId: anilistID,
      );
    }
    if (Platform.isAndroid && !isTvEdition) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.edgeToEdge,
      );
      // 如果是平板则不改变
      // 切换回竖屏
      if (!LayoutUtils.isTablet) {
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ]);
      }
    }
    try { await _nativePlayer?.pause(); } catch (_) {}
    try {
      await _nativePlayer?.stop();
      unawaited(_releaseTorrent());
    } catch (_) {}
    } finally {
      unawaited(_releaseTorrent());
      // A failed dispose keeps the lease and the failed shutdown registration.
      // Neither a timeout nor a completed stop proves native cleanup finished.
      if (!isTvEdition) web.dispose();
      await _nativePlayer?.dispose();
      playbackLease.release();
      logger.info('Playback cleanup completed: online episode');
    }
  }

  @override
  void onClose() {
    unawaited(close().catchError((Object error, StackTrace stack) {
      logger.severe('Online episode cleanup failed', error, stack);
    }));
    super.onClose();
  }
}

class Message {
  final Widget child;
  final Duration time;
  Message(this.child, {this.time = const Duration(seconds: 3)});
}
