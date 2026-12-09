// ignore_for_file: use_build_context_synchronously

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:auto_orientation/auto_orientation.dart';
import 'package:dio/dio.dart';
import 'package:dlna_dart/dlna.dart';
import 'package:dlna_dart/xmlParser.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart' hide Response;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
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
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/data/services/taste_signal_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/layout.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_sidebar.dart';
import 'package:window_manager/window_manager.dart';
import 'package:path/path.dart' as path;
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:crypto/crypto.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/unified_playback_selection.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';

class VideoPlayerController extends GetxController {
  final String title;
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
  Timer? _recoveryTimer;
  Future<void> _requestCatalogRecovery()async{
    final key=canonicalKeys[index.value];
    final callback=onCatalogRecovery;
    if(_closing||_recovering||key==null||callback==null||!recoverableKeys.contains(key)||dlnaDevice.value!=null)return;
    _recovering=true;
    _recoveryTimer?.cancel();
    try{
      await _recordEpisodeProgress();
      if(_closing)return;
      if(await callback(key))return;
    }catch(_){}
    _recovering=false;
  }
  void _scheduleCatalogRecovery(){
    if(_closing||_recovering||isGettingWatchData.value||_progressEpisode!=index.value||dlnaDevice.value!=null)return;
    final start=player.state.position,generation=_progressLoadGeneration,session=_qualitySession;
    if(player.state.duration>Duration.zero&&start>=player.state.duration-const Duration(seconds:5))return;
    _recoveryTimer?.cancel();
    _recoveryTimer=Timer(const Duration(seconds:3),(){
      if(!_closing&&generation==_progressLoadGeneration&&identical(session,_qualitySession)&&
        player.state.position<=start+const Duration(seconds:1)){
        session?.fail();
        if(recoverableKeys.contains(canonicalKeys[index.value]))unawaited(_requestCatalogRecovery());
      }
    });
  }
  final SourceMode sourceMode;
  HlsSourceManifest? preparedManifest;
  final int extractionMs;
  PlaybackQualitySession? _qualitySession;
  Stopwatch? _qualityClock;
  Timer? _qualityTimer;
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
  void _sampleQuality(){
    final session=_qualitySession,clock=_qualityClock;
    if(session==null||clock==null||_closing)return;
    session.tick(now:clock.elapsedMilliseconds,positionMs:player.state.position.inMilliseconds,
      playing:player.state.playing,buffering:player.state.buffering,
      eligible:!_qualityChanging&&!isGettingWatchData.value&&dlnaDevice.value==null&&
        _progressEpisode==index.value&&watchData?.type!=ExtensionWatchBangumiType.torrent&&
        (!segmented||_windowReady&&!_segmentFinishing),
      height:player.state.height,width:player.state.width,speed:currentSpeed.value);
  }
  void _noteQualitySeek()=>_qualitySession?.seek(_qualityClock?.elapsedMilliseconds??0);
  Future<void> _finishQuality({bool failed=false})async{
    final session=_qualitySession;
    if(session==null)return;
    if(failed)session.fail();
    _qualitySession=null;
    final stream=_qualityManifest?.qualityFor(_qualityVariant,player.state.height,player.state.width);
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
  });

  // 播放器
  final player = Player();
  // Read the persisted preference only when creating a new player.
  // Keep Linux decoding on CPU while independently testing texture rendering.
  late final videoController = _createVideoController();

  VideoController _createVideoController() {
    if (!Platform.isLinux) return VideoController(player);
    final mode = resolveEpisodeRenderMode(
      saved: JiruHubStorage.getSetting(SettingKey.episodeRenderMode),
      environment: Platform.environment,
    );
    final hardware = mode.requestHardware;
    logger.info('[EpisodeProbe] mode=${mode.name} '
        'render=${hardware ? 'hardware-requested' : 'software'} hwdec=no');
    return VideoController(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: hardware,
        hwdec: 'no',
      ),
    );
  }

  final showSidebar = false.obs;
  final isOpenSidebar = false.obs;
  final isFullScreen = false.obs;
  late final index = playIndex.obs;

  // 快捷键
  late final keyboardShortcuts = <KeyboardKey, VoidCallback>{
    LogicalKeyboardKey.escape: () {
      if (isFullScreen.value) {
        WindowManager.instance.setFullScreen(false);
      }
      RouterUtils.pop();
    },
    LogicalKeyboardKey.keyF: () => toggleFullscreen(),
    LogicalKeyboardKey.mediaPlay: () {if(!segmented||_windowReady&&!_segmentFinishing)player.play();},
    LogicalKeyboardKey.mediaPause: () => player.pause(),
    LogicalKeyboardKey.mediaPlayPause: () => playOrPause(),
    LogicalKeyboardKey.mediaTrackNext: () {if(!segmented)player.next();},
    LogicalKeyboardKey.mediaTrackPrevious: () {if(!segmented)player.previous();},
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

  // 画质
  final currentQuality = "".obs;
  final qualityMap = <String, String>{};

  // 是否已经自动跳转到上次播放进度
  bool _isAutoSeekPosition = false;

  // 信息列队
  final messageQueue = <Message>[];
  final Rx<Widget?> cuurentMessageWidget = Rx(null);

  // 播放速度
  final currentSpeed = 1.0.obs;
  final speedList = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  // torrent 媒体文件
  final torrentMediaFileList = <String>[].obs;
  final currentTorrentFile = ''.obs;
  String _torrenHash = "";

  // 调用 watch 方法获取到的数据
  ExtensionBangumiWatch? watchData;
  final error = "".obs;
  final isGettingWatchData = true.obs;

  // Selector de servidores (llenado desde X-Servers header de la extensión)
  final availableServers = <String, String>{}.obs; // nombre → embed URL
  final serverReferers = <String, String>{}; // nombre → referer (no observable)
  final currentServerName = ''.obs;
  final serverFailedMessage = ''.obs;
  final browserPlaybackUrl = RxnString();


  // 字幕配置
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
  Timer? _dlnaTimer;
  Timer? _tasteTimer;
  StreamSubscription<dynamic>? _tastePermission;
  int? _tasteEpisode, _tasteLastPosition;
  int _tasteDuration = 0, _tasteSeconds = 0;
  List<List<int>> _tasteRanges = [];
  final _tasteClock = Stopwatch();
  int _tasteLastTick = 0;

  void _resetTaste() {
    _tasteEpisode = null;
    _tasteLastPosition = null;
    _tasteDuration = 0;
    _tasteSeconds = 0;
    _tasteRanges = [];
  }

  void _flushTaste() {
    final episode = _tasteEpisode;
    final ranges = _tasteRanges;
    final seconds = _tasteSeconds;
    _tasteRanges = [];
    _tasteSeconds = 0;
    if (episode == null || !PlaybackTasteStore.enabled || ranges.isEmpty) return;
    unawaited(PlaybackTasteStore.record(
      package: runtime.extension.package, url: detailUrl, title: title,
      group: episodeGroupId, count: playList.length, episode: episode,
      duration: _tasteDuration, ranges: ranges, watchedSeconds: seconds,
      now: DateTime.now(),
    ).catchError((Object error) { logger.warning('Taste checkpoint failed: $error'); }));
  }

  void _sampleTaste() {
    final elapsed = (_tasteClock.elapsedMilliseconds - _tasteLastTick) / 1000;
    _tasteLastTick = _tasteClock.elapsedMilliseconds;
    if (!PlaybackTasteStore.enabled || runtime.extension.type != ExtensionType.bangumi) {
      _resetTaste();
      return;
    }
    if (isGettingWatchData.value || dlnaDevice.value != null ||
        !player.state.playing || player.state.buffering ||
        elapsed <= 0 || elapsed > 5 || player.state.duration.inSeconds <= 0) {
      _tasteLastPosition = null;
      return;
    }
    final episode = index.value;
    final duration = player.state.duration.inSeconds;
    final pos = player.state.position.inSeconds.clamp(0, duration).toInt();
    if (_tasteEpisode != episode || (_tasteDuration - duration).abs() > 5) {
      _flushTaste();
      _tasteEpisode = episode;
      _tasteDuration = duration;
      _tasteLastPosition = null;
    }
    final last = _tasteLastPosition;
    _tasteLastPosition = pos;
    if (last == null) return;
    final delta = pos - last;
    if (delta <= 0 || delta > elapsed * currentSpeed.value + 2) return;
    _tasteRanges = TasteSignalService.mergeRanges([..._tasteRanges, [last,pos]]);
    _tasteSeconds += delta;
    if (_tasteSeconds >= 30) _flushTaste();
  }


  @override
  void onInit() async {
    if (Platform.isAndroid) {
      // 切换到横屏
      SystemChrome.setPreferredOrientations(
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      );
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await AutoOrientation.landscapeAutoMode(forceSensor: true);
    }
    if (_closing || !playbackLease.isActive) return;
    _initSettings();
    _initPlayer();
    _tasteClock.start();
    _tastePermission = JiruHubStorage.settings.watch(key: SettingKey.homeOnlineDiscovery).listen((_) { _resetTaste(); });
    _tasteTimer = Timer.periodic(const Duration(seconds: 2), (_) => _sampleTaste());
    _qualityTimer=Timer.periodic(const Duration(seconds:1),(_)=>_sampleQuality());
    // Configurar libmpv para evitar crashes en Linux:
    // - hwdec=no: evita error vaapi not supported by libswscale
    // - reconnect=0: evita SIGSEGV ~16s post-EHOSTUNREACH cuando
    //   libmpv intenta reconectar HLS y falla en la limpieza interna
    // - network-timeout=5: fallo rápido
    if (player.platform is NativePlayer) {
      final np = player.platform as NativePlayer;
      if (_closing) return;
      await np.setProperty('hwdec', 'no');
      if (_closing) return;
      await np.setProperty('network-timeout', '5');
      if (_closing) return;
      await np.setProperty(
          'demuxer-lavf-o', 'reconnect=0,reconnect_delay_max=0');
    }
    if (!_closing) play();

    super.onInit();
  }

  _initSettings() {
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

    ever(subtitleFontSize, (callback) {
      JiruHubStorage.setSetting(SettingKey.subtitleFontSize, callback);
    });
    ever(subtitleFontColor, (callback) {
      JiruHubStorage.setSetting(
        SettingKey.subtitleFontColor,
        callback.value,
      );
    });
    ever(subtitleFontWeight, (callback) {
      JiruHubStorage.setSetting(
        SettingKey.subtitleFontWeight,
        callback == FontWeight.bold ? 'bold' : 'normal',
      );
    });
    ever(subtitleBackgroundColor, (callback) {
      JiruHubStorage.setSetting(
        SettingKey.subtitleBackgroundColor,
        callback.value,
      );
    });
    ever(subtitleBackgroundOpacity, (callback) {
      JiruHubStorage.setSetting(
        SettingKey.subtitleBackgroundOpacity,
        callback,
      );
    });
    ever(subtitleTextAlign, (callback) {
      JiruHubStorage.setSetting(
        SettingKey.subtitleTextAlign,
        callback.index,
      );
    });
  }

  _initPlayer() {
    // 切换剧集
    ever(index, (callback) {
      if(segmented){if(index.value!=playIndex)index.value=playIndex;return;}
      play();
    });

    // 切换倍速
    ever(currentSpeed, (callback) {
      player.setRate(callback);
    });

    // 显示剧集列表
    ever(showSidebar, (callback) {
      if (!showSidebar.value) {
        isOpenSidebar.value = false;
      }
    });

    // 自动切换下一集
    player.stream.completed.listen((event) {
      if (_closing) return;
      if(segmented){
        if(event&&_windowReady){
          if(_lastPhysical>=playbackWindow!.segment.end-1)unawaited(_finishWindow());
          else unawaited(_requestCatalogRecovery());
        }
        return;
      }
      if (event) {
        _flushTaste();
        _recordEpisodeProgress(completed:true);
        if(playMode.value!=PlaylistMode.loop)unawaited(_finishQuality());
      }
      if (!event || playMode.value == PlaylistMode.single) {
        return;
      }
      if (playMode.value == PlaylistMode.loop) {
        player.seek(Duration.zero);
        player.play();
        return;
      }

      if (index.value == playList.length - 1) {
        sendMessage(Message(Text('video.play-complete'.i18n)));
        return;
      }
      if (!player.state.buffering) {
        index.value++;
      }
    });

    // 讀取現在的畫質
    player.stream.height.listen((event) async {
      if (player.state.width != null) {
        final width = player.state.width;
        currentQuality.value = "${width}x$event";

      }
    });

    // 自动恢复上次播放进度
    player.stream.duration.listen((event) async {
      if (_closing || segmented || _isAutoSeekPosition || event.inSeconds == 0) {
        return;
      }

      final requested=index.value, generation=_progressLoadGeneration;
      if(requested<0||requested>=playList.length)return;
      final episode=playList[requested];
      final history=await DatabaseService.getHistoryByPackageAndUrl(runtime.extension.package,detailUrl);
      if(_closing||_isAutoSeekPosition||generation!=_progressLoadGeneration||requested!=index.value)return;
      final saved=EpisodeProgressStore.read(runtime.extension.package,detailUrl)[
        EpisodeProgressStore.episodeKey(episodeGroupId,episode.name,episode.url)];
      final legacy=history!=null&&history.episodeId==requested&&
        history.episodeGroupId==episodeGroupId&&history.episodeTitle==episode.name
          ?int.tryParse(history.progress):null;
      final key=canonicalKeys[requested];
      final shared=key==null?null:EpisodeProgressStore.canonical(key);
      final resume=EpisodeProgressStore.compatibleResume(shared,event.inSeconds,
        edition:canonicalEditions[requested]??EpisodeEdition.unknown,scope:_scope(requested));
      final localResume=saved!=null?(saved.completed?0:saved.position):legacy;
      final seconds=shared!=null&&(saved==null||shared.savedAt>saved.savedAt)&&resume!=null?resume:localResume;
      _isAutoSeekPosition=true;
      if(seconds!=null&&seconds>0&&seconds<event.inSeconds){
        _noteQualitySeek();
        player.seek(Duration(seconds:seconds));
        sendMessage(Message(Text('video.resume-last-playback'.i18n)));
      }
    });

    // 监听 track
    player.stream.tracks.listen((event) {
      if (event.subtitle.isEmpty) {
        return;
      }

      final latestLanguageSelected = JiruHubStorage.getSetting(
        SettingKey.subtitleLastLanguageSelected,
      );
      final latestTitleSelected = JiruHubStorage.getSetting(
        SettingKey.subtitleLastTitleSelected,
      );
      if (latestLanguageSelected == null && latestTitleSelected == null) {
        return;
      }

      final subtitle = [...event.subtitle, ...subtitles].firstWhereOrNull(
        (element) {
          if (element.id == "no" || element.id == "auto") {
            return false;
          }
          return element.language == latestLanguageSelected ||
              element.title == latestTitleSelected;
        },
      );

      if (subtitle != null) {
        player.setSubtitleTrack(subtitle);
      }
    });

    // 总时长监听
    player.stream.duration.listen((event) {
      if (dlnaDevice.value != null) {
        return;
      }
      duration.value = displayDuration(event);
    });

    // 监听播放状态
    player.stream.playing.listen((event) {
      if (dlnaDevice.value != null) {
        return;
      }
      isPlaying.value = event;
    });

    // 监听进度
    player.stream.position.listen((event) {
      if (dlnaDevice.value != null) {
        return;
      }
      position.value = displayPosition(event);
      if(segmented&&_windowReady&&!_segmentFinishing){
        _lastPhysical=event.inSeconds;
        if(event.inMilliseconds>=playbackWindow!.segment.end*1000)unawaited(_finishWindow());
      }
    });

    // 错误监听 — detectar fallo de reproducción
    player.stream.error.listen((event) {
      if(_closing||_recovering)return;
      logger.severe('media_kit error: $event');
      sendMessage(Message(Text(event)));
      // Si el error indica que el stream no es accesible, notificar
      if (event.toLowerCase().contains('not found') ||
          event.toLowerCase().contains('403') ||
          event.toLowerCase().contains('500') ||
          event.toLowerCase().contains('no such') ||
          event.toLowerCase().contains('failed')) {
        _scheduleCatalogRecovery();
        if (serverFailedMessage.value.isEmpty) {
          if (availableServers.length > 1) {
            serverFailedMessage.value =
                'Servidor "${currentServerName.value}" no disponible.\n'
                'Cambia de servidor con el botón Servidor.';
          } else {
            serverFailedMessage.value = 'Error de reproducción. Intenta más tarde.';
          }
        }
      }
    });
  }

  // 播放
  play() async {
    if (_closing || _recovering || !playbackLease.isActive) return;
    _recoveryTimer?.cancel();
    await _recordEpisodeProgress();
    await _finishQuality();
    if(_closing||_recovering||!playbackLease.isActive)return;
    _progressEpisode=null;
    final progressGeneration=++_progressLoadGeneration;
    final requestedIndex=index.value;
    _beginQuality(extracted:prepared!=null&&requestedIndex==playIndex?extractionMs:0);
    _isAutoSeekPosition=false;
    _flushTaste();
    _resetTaste();
    // 如果已经 delete 当前 controller
    if (!Get.isRegistered<VideoPlayerController>(tag: title)) {
      return;
    }
    await player.stop();
    browserPlaybackUrl.value = null;
    isGettingWatchData.value = true;
    _windowReady=false;_segmentCompleted=false;_segmentFinishing=false;
    try {
      await getWatchData();
      if (_closing) return;
    } catch (e) {
      await _finishQuality(failed:true);
      logger.severe(e);
      error.value = e.toString();
      isGettingWatchData.value=false;
      if(recoverableKeys.contains(canonicalKeys[index.value])){
        await _safePlayerInit();
        await _requestCatalogRecovery();
      }
      return;
    }

    try {
      if (segmented &&
          (watchData!.type == ExtensionWatchBangumiType.torrent ||
              watchData!.type == ExtensionWatchBangumiType.browser)) {
        throw StateError('Reviewed intervals require a directly seekable stream');
      }
      if (watchData!.type == ExtensionWatchBangumiType.browser) {
        await _finishQuality();
        if (_closing || progressGeneration != _progressLoadGeneration) return;
        browserPlaybackUrl.value = watchData!.url;
        isGettingWatchData.value = false;
        await openBrowserPlayback();
        return;
      } else if (watchData!.type == ExtensionWatchBangumiType.torrent) {
        try {
          await getTorrentMediaFile();
        } catch (e) {
          logger.severe(e);
          error.value = e.toString();
          return;
        }

        if (_closing) return;
        playTorrentFile(torrentMediaFileList.first);
      } else {
        if (dlnaDevice.value != null) {
          if (_closing) return;
          await dlnaDevice.value!.setUrl(watchData!.url);
          if (_closing) return;
          await dlnaDevice.value!.play();
        } else {
          final primaryUrl = watchData!.url;
          _qualityServer=_serverIdentity(primaryUrl,currentServerName.value);
          HlsSourceManifest? manifest;
          if((sourceMode==SourceMode.quality||sourceMode==SourceMode.data)&&UnifiedCatalogStore.qualityProbeEnabled){manifest=await getQuality();}
          else{unawaited(getQuality());}
          if(_closing||progressGeneration!=_progressLoadGeneration)return;
          final variant=segmented||watchData!.audioTrack!=null?null:manifest?.preferredVariant(sourceMode);

          logger.info('Intentando servidor primario: ${currentServerName.value} → $primaryUrl');
          bool worked=false;
          if(variant!=null){
            worked=await _tryOpenPlayer(variant.uri.toString(),watchData!.headers);
            if(worked)_qualityVariant=variant.uri;
          }
          if(!worked){_qualityVariant=null;worked=await _tryOpenPlayer(primaryUrl,watchData!.headers);}

          if (!worked && watchData!.headers != null && watchData!.headers!.containsKey('X-Netu-Alts')) {
            try {
              final List<dynamic> alts = jsonDecode(watchData!.headers!['X-Netu-Alts']!) as List<dynamic>;
              for (final altUrlDyn in alts) {
                final altUrl = altUrlDyn.toString();
                logger.info('Intentando URL alternativa: $altUrl');
                worked = await _tryOpenPlayer(altUrl, watchData!.headers);
                if (worked) {
                  _qualityManifest=null;_qualityVariant=null;_qualityServer=_serverIdentity(altUrl,currentServerName.value);
                  watchData = ExtensionBangumiWatch(
                    type: watchData!.type,
                    url: altUrl,
                    subtitles: watchData!.subtitles,
                    headers: watchData!.headers,
                    audioTrack: watchData!.audioTrack,
                  );
                  unawaited(getQuality());
                  break;
                }
              }
            } catch (e) {
              logger.warning('Error parseando X-Netu-Alts: $e');
            }
          }

          if (!worked) {
            await _failedServer(_qualityServer);
            _qualityServer=null;
            logger.severe('Servidor primario fallido: ${currentServerName.value}');
            // Auto-failover: iterar servidores alternativos
            bool foundWorking = false;
            final serverEntries = availableServers.entries.toList()..sort((a,b){
              double score(String name)=>SourceScore.evaluate(UnifiedCatalogStore.observation(
                runtime.extension.package,runtime.extension.version,server:name)).value(sourceMode);
              return score(b.key).compareTo(score(a.key));
            });
            final serverErrors = <String, String>{}; // Para registrar errores por servidor
            logger.info('Servidores disponibles para failover: ${serverEntries.map((e) => e.key).toList()}');
            for (final entry in serverEntries) {
              if (entry.key == currentServerName.value) continue;
              try {
                logger.info('Failover → probando servidor: ${entry.key}');
                serverFailedMessage.value =
                    'Servidor "${currentServerName.value}" no disponible, '
                    'probando "${entry.key}"...';
                var alt = await runtime.watch(entry.value)
                    as ExtensionBangumiWatch;
                logger.info('Failover ${entry.key} URL: ${alt.url}');
                if (alt.url.startsWith('error://')) {
                  final errorMsg = alt.url.replaceFirst('error://', '');
                  logger.severe('Failover ${entry.key}: error de extracción ($errorMsg)');
                  serverErrors[entry.key] = errorMsg;
                  await _failedServer(entry.key);
                  continue;
                }
                
                bool altWorked = await _tryOpenPlayer(alt.url, alt.headers);
                
                if (!altWorked && alt.headers != null && alt.headers!.containsKey('X-Netu-Alts')) {
                  try {
                    final List<dynamic> alts = jsonDecode(alt.headers!['X-Netu-Alts']!) as List<dynamic>;
                    for (final altUrlDyn in alts) {
                      final altUrlStr = altUrlDyn.toString();
                      logger.info('Failover probando alternativa: $altUrlStr');
                      altWorked = await _tryOpenPlayer(altUrlStr, alt.headers);
                      if (altWorked) {
                        alt = ExtensionBangumiWatch(
                          type: alt.type,
                          url: altUrlStr,
                          subtitles: alt.subtitles,
                          headers: alt.headers,
                          audioTrack: alt.audioTrack,
                        );
                        break;
                      }
                    }
                  } catch (e) {
                    logger.warning('Error parseando X-Netu-Alts en failover: $e');
                  }
                }

                if (!altWorked) {
                  logger.severe('Failover ${entry.key}: no se pudo conectar a ningún host');
                  await _failedServer(entry.key);
                  continue;
                }
                
                // Servidor alternativo alcanzable — usarlo
                currentServerName.value = entry.key;
                watchData = alt;
                _qualityServer=entry.key;_qualityManifest=null;_qualityVariant=null;
                unawaited(getQuality());
                serverFailedMessage.value = '';
                logger.info('Failover exitoso: ${entry.key}');
                foundWorking = true;
                break;
              } catch (e, stackTrace) {
                await _failedServer(entry.key);
                logger.severe('Failover ${entry.key} excepción: $e');
                logger.severe('Stack trace: $stackTrace');
              }
            }
            if (!foundWorking) {
              final errorDetails = serverErrors.entries.map((e) => '${e.key}: ${e.value}').join(', ');
              logger.severe('Todos los servidores fallaron. Errores: $errorDetails');
              serverFailedMessage.value =
                  'Ningún servidor disponible desde tu red.\n'
                  'Errores: $errorDetails\n'
                  'Prueba con una VPN o elige otro episodio.';
              logger.severe('Todos los servidores fallaron, iniciando _safePlayerInit');
              await _finishQuality(failed:true);
              await _safePlayerInit();
              isGettingWatchData.value = false;
              await _requestCatalogRecovery();
              return;
            }
          }
          if (watchData!.audioTrack != null) {
            await player.setAudioTrack(
              AudioTrack.uri(watchData!.audioTrack!),
            );
          }
        }

      }
      if(!_closing&&progressGeneration==_progressLoadGeneration&&
          requestedIndex==index.value&&dlnaDevice.value==null){
        _progressEpisode=requestedIndex;

        if(segmented&&_windowReady&&player.state.position.inSeconds>=playbackWindow!.segment.end)unawaited(_finishWindow());
      }
      isGettingWatchData.value = false;
      // 添加来自扩展的字幕
      subtitles.addAll(
        (watchData!.subtitles ?? []).map(
          (e) => SubtitleTrack.uri(
            e.url,
            language: e.language,
            title: e.title,
          ),
        ),
      );
      player.setSubtitleTrack(SubtitleTrack.no());
    } on StartServerException catch (_) {
      // 如果是 启动 bt server 失败
      if (Platform.isAndroid) {
        await showDialog(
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
      await Future.delayed(const Duration(seconds: 3));
      play();
      return;
    } catch (e) {
      await _finishQuality(failed:true);
      isGettingWatchData.value=false;
      sendMessage(Message(Text(e.toString()),time:const Duration(seconds:5)));
      if(recoverableKeys.contains(canonicalKeys[index.value])){
        await _safePlayerInit();
        await _requestCatalogRecovery();
      }
    }
  }

  Future<void> openBrowserPlayback() async {
    final url = browserPlaybackUrl.value;
    if (_closing || url == null) return;
    final opened = await ExternalBrowserService.openWeb(url);
    if (!_closing && browserPlaybackUrl.value == url && !opened) {
      error.value = 'No se pudo abrir el episodio en el navegador.';
    }
  }

  // 获取 watch 数据
  Future<void> getWatchData() async {
    watchData = null;
    subtitles.clear();
    availableServers.clear();
    serverReferers.clear();
    serverFailedMessage.value = '';
    currentServerName.value='';
    if(!identical(ExtensionUtils.runtimes[runtime.extension.package],runtime)||
      !SearchSourceAccess.canOpen(runtime.extension.package))throw StateError('Source unavailable');
    final playUrl = playList[index.value].url;
    final cached=prepared;
    prepared=null;
    watchData = cached!=null&&index.value==playIndex?cached:await runtime.watch(playUrl) as ExtensionBangumiWatch;

    final headers = watchData!.headers;
    if (headers != null) {
      // Parsear lista de servidores (embed URLs crudos)
      if (headers.containsKey('X-Servers')) {
        try {
          final Map<String, dynamic> parsed = jsonDecode(headers['X-Servers']!) as Map<String,dynamic>;
          availableServers.value =
              parsed.map((k, v) => MapEntry(k, v.toString()));
        } catch (_) {}
      }
      // Parsear referers por servidor
      if (headers.containsKey('X-Server-Referers')) {
        try {
          final Map<String, dynamic> parsed =
              jsonDecode(headers['X-Server-Referers']!) as Map<String,dynamic>;
          serverReferers.addAll(
              parsed.map((k, v) => MapEntry(k, v.toString())));
        } catch (_) {}
      }
      // Servidor actual
      currentServerName.value = headers['X-Primary-Server'] ??
          (availableServers.isNotEmpty ? availableServers.keys.first : '');
      // Limpiar cabeceras especiales — no enviar al player
      watchData!.headers = Map.from(headers)
        ..remove('X-Servers')
        ..remove('X-Server-Referers')
        ..remove('X-Primary-Server');
    }
  }

  // Cambia al servidor — extrae su stream URL on-demand llamando watch(embedUrl)
  Future<void> switchServer(String name)async{
    if(_closing||segmented||_qualityChanging||isGettingWatchData.value||
      !availableServers.containsKey(name)||!SearchSourceAccess.canOpen(runtime.extension.package))return;
    _qualityChanging=true;
    final generation=_progressLoadGeneration;
    serverFailedMessage.value='';
    isGettingWatchData.value=true;
    final old=watchData,oldName=currentServerName.value,oldPosition=player.state.position,oldDuration=player.state.duration;
    try{
      final raw=await runtime.watch(availableServers[name]!);
      if(_closing||generation!=_progressLoadGeneration)return;
      if(raw is! ExtensionBangumiWatch||raw.url.startsWith('error://'))throw StateError('Server unavailable');
      final headers=<String,String>{...?raw.headers}
        ..removeWhere((k,_)=>const {'x-servers','x-server-referers','x-primary-server','x-netu-alts'}.contains(k.toLowerCase()));
      if(!headers.keys.any((k)=>k.toLowerCase()=='referer')&&serverReferers[name]!=null)headers['Referer']=serverReferers[name]!;
      if(!await _isHostReachable(raw.url)||_closing||generation!=_progressLoadGeneration)throw StateError('Server unavailable');
      await _finishQuality();
      _beginQuality();_qualityServer=name;
      currentServerName.value=name;
      watchData=ExtensionBangumiWatch(type:raw.type,url:raw.url,headers:headers,
        subtitles:raw.subtitles,audioTrack:raw.audioTrack);
      _isAutoSeekPosition=true;
      final switched=await _openAtPosition(raw.url,headers,oldPosition,oldDuration,generation);
      if(!switched)throw StateError('Server unavailable');
      if(raw.audioTrack!=null)await player.setAudioTrack(AudioTrack.uri(raw.audioTrack!));
      if(!_closing&&generation==_progressLoadGeneration)unawaited(getQuality());
    }catch(_){
      if(!_closing&&generation==_progressLoadGeneration){
        if(_qualityServer==name){
          await _finishQuality(failed:true);
          watchData=old;currentServerName.value=oldName;
          if(old!=null){
            _beginQuality();_qualityServer=_serverIdentity(old.url,oldName);
            await _openAtPosition(old.url,old.headers,oldPosition,oldDuration,generation);
            unawaited(getQuality());
          }
        }else{await _failedServer(name);}
        serverFailedMessage.value='Servidor "$name" no disponible. Intenta otro.';
      }
    }finally{
      _qualityChanging=false;
      if(!_closing&&generation==_progressLoadGeneration)isGettingWatchData.value=false;
    }
  }

  // 获取 torrent 媒体文件
  getTorrentMediaFile() async {
    if (Get.find<MainController>().btServerisRunning.value == false) {
      await BTServerUtils.startServer();
    }
    sendMessage(
      Message(
        Text('video.torrent-downloading'.i18n),
      ),
    );
    // 下载 torrent
    final torrentFile = path.join(
      JiruHubDirectory.getCacheDirectory,
      'temp.torrent',
    );
    await dio.download(watchData!.url, torrentFile);

    final file = File(torrentFile);
    _torrenHash = await BTServerApi.addTorrent(file.readAsBytesSync());
    final files = await BTServerApi.getFileList(_torrenHash);

    torrentMediaFileList.clear();

    for (final file in files) {
      if (_isSubtitle(file) == true) {
        subtitles.add(
          SubtitleTrack.uri(
            '${BTServerApi.baseApi}/torrent/$_torrenHash/$file',
            title: path.basename(file),
          ),
        );
      } else {
        torrentMediaFileList.add(file);
      }
    }
  }

  // 获取画质
  Future<HlsSourceManifest?> getQuality()async{
    final watch=watchData,generation=_progressLoadGeneration;
    _manifestCancellation?.cancel('New manifest');
    if(watch==null||watch.type!=ExtensionWatchBangumiType.hls||_closing)return null;
    final uri=Uri.tryParse(watch.url);
    final cached=preparedManifest;
    preparedManifest=null;
    final token=DiscoverCancellation();
    _manifestCancellation=token;
    final manifest=cached!=null&&cached.master==uri?cached:
      await UnifiedPlaybackSelection.inspect(watch,token);
    if(_closing||token.cancelled||generation!=_progressLoadGeneration||!identical(watch,watchData))return null;
    _qualityManifest=manifest;qualityMap.clear();
    if(manifest==null)return null;
    final independent=manifest.variants.where((v)=>v.independent).toList();
    if(independent.isNotEmpty){
      qualityMap['Auto (HLS)']=manifest.master.toString();
      for(final v in independent){
        final label=v.quality.label.isEmpty?'HLS':v.quality.label;
        var unique=label,n=2;
        while(qualityMap.containsKey(unique)){unique='$label · $n';n++;}
        qualityMap[unique]=v.uri.toString();
      }
    }
    return manifest;
  }

  // 播放 torrent 媒体文件
  playTorrentFile(String file) {
    if (_closing) return;
    currentTorrentFile.value = file;
    (player.platform as NativePlayer).setProperty("network-timeout", "60");
    player.open(Media('${BTServerApi.baseApi}/torrent/$_torrenHash/$file'));
  }

  // 切换全屏
  toggleFullscreen() async {
    await WindowManager.instance.setFullScreen(!isFullScreen.value);
    isFullScreen.value = !isFullScreen.value;
  }

  // 切换画质
  Future<bool> _openAtPosition(String url,Map<String,String>? headers,Duration position,
      Duration originalDuration,int generation)async{
    try{
      await player.open(Media(url,httpHeaders:headers),play:false);
      final clock=Stopwatch()..start();
      while(!_closing&&generation==_progressLoadGeneration&&player.state.duration<=Duration.zero&&
        clock.elapsed<const Duration(seconds:8)){
        await Future<void>.delayed(const Duration(milliseconds:100));
      }
      if(_closing||generation!=_progressLoadGeneration||player.state.duration<=Duration.zero)return false;
      if(originalDuration>Duration.zero&&(originalDuration-player.state.duration).inSeconds.abs()<=2&&
          position>Duration.zero&&position<player.state.duration){
        _noteQualitySeek();await player.seek(position);
      }
      await player.play();
      return true;
    }catch(_){return false;}
  }
  Future<void> switchQuality(String qualityUrl)async{
    final watch=watchData,manifest=_qualityManifest;
    if(_closing||segmented||_qualityChanging||isGettingWatchData.value||watch==null||manifest==null||
        !qualityMap.containsValue(qualityUrl)||!SearchSourceAccess.canOpen(runtime.extension.package))return;
    final uri=Uri.tryParse(qualityUrl);
    if(uri==null||uri!=manifest.master&&!manifest.variants.any((v)=>v.uri==uri&&v.independent))return;
    _qualityChanging=true;
    final generation=_progressLoadGeneration,position=player.state.position,total=player.state.duration;
    final server=_qualityServer;
    try{
      await _finishQuality();
      if(_closing||generation!=_progressLoadGeneration)return;
      _beginQuality();_qualityServer=server;_qualityManifest=manifest;
      _qualityVariant=uri==manifest.master?null:uri;
      _isAutoSeekPosition=true;
      if(!await _openAtPosition(qualityUrl,watch.headers,position,total,generation)){
        await _finishQuality(failed:true);
        if(_closing||generation!=_progressLoadGeneration)return;
        _beginQuality();_qualityServer=server;_qualityManifest=manifest;
        await _openAtPosition(watch.url,watch.headers,position,total,generation);
      }
      if(watch.audioTrack!=null&&!_closing)await player.setAudioTrack(AudioTrack.uri(watch.audioTrack!));
      if(!_closing&&generation==_progressLoadGeneration){
        preparedManifest=manifest;
        await getQuality();
      }
    }finally{_qualityChanging=false;}
  }

  // 设置字幕
  setSubtitleTrack(SubtitleTrack subtitle) {
    player.setSubtitleTrack(subtitle);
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
    final total=player.state.duration.inSeconds;
    final position=player.state.position.inSeconds;
    if(total<=0||(!completed&&position<=0))return;
    await EpisodeProgressStore.record(package:runtime.extension.package,url:detailUrl,
      group:episodeGroupId,episodeName:ep.name,episodeUrl:ep.url,
      position:completed?total:position,duration:total,completed:completed,canonicalKey:canonicalKeys[i],
      edition:canonicalEditions[i]??EpisodeEdition.unknown,scope:_scope(i))
      .catchError((Object _){});
  }

  // 保存历史记录
  _saveHistory() async {
    if (segmented || duration.value.inSeconds == 0) {
      return;
    }

    final tempDir = JiruHubDirectory.getCacheDirectory;
    final coverDir = path.join(tempDir, 'history_cover');
    Directory(coverDir).createSync(recursive: true);
    final epName = playList[index.value].name;
    final filename = '${title}_$epName';
    final file = File(
        path.join(coverDir, md5.convert(utf8.encode(filename)).toString()));
    if (file.existsSync()) {
      file.deleteSync(recursive: true);
    }

    final data = await player.screenshot();
    if (data == null) {
      return;
    }
    await file.writeAsBytes(data);

    logger.info('save history');

    await DatabaseService.putHistory(
      History()
        ..url = detailUrl
        ..cover = file.path
        ..episodeGroupId = episodeGroupId
        ..package = runtime.extension.package
        ..type = runtime.extension.type
        ..episodeId = index.value
        ..episodeTitle = epName
        ..title = title
        ..progress = player.state.position.inSeconds.toString()
        ..totalProgress = player.state.duration.inSeconds.toString(),
    );
    await Get.find<HomePageController>().onRefresh();
  }

  // 判断文件是否是字幕
  _isSubtitle(String file) {
    return file.endsWith('.srt') ||
        file.endsWith('.vtt') ||
        file.endsWith(".ass");
  }

  // 发送消息
  sendMessage(Message message) {
    messageQueue.add(message);

    if (messageQueue.length == 1) {
      _processNextMessage();
    }
  }

  // 处理消息提示
  _processNextMessage() async {
    if (messageQueue.isEmpty) {
      cuurentMessageWidget.value = null;
      return;
    }

    final message = messageQueue.first;
    cuurentMessageWidget.value = message.child;
    // 等待消息显示完毕
    await Future.delayed(message.time);
    messageQueue.removeAt(0);
    _processNextMessage();
  }

  // 切换侧边栏
  toggleSideBar(SidebarTab tab) {
    if (showSidebar.value) {
      showSidebar.value = false;
      return;
    }
    initSidebarTab.value = tab;
    showSidebar.value = true;
  }

  // 添加本地字幕文件
  addSubtitleFile() async {
    final file = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt', 'vtt'],
      allowMultiple: false,
    );
    if (file == null) {
      return;
    }
    final data = File(file.files.first.path!).readAsStringSync();
    subtitles.add(
      SubtitleTrack.data(
        data,
        title: file.files.first.name,
      ),
    );
  }

  // 连接 DLNA 设备
  connectDLNADevice(DLNADevice device) async {
    if(segmented){sendMessage(Message(const Text('Los intervalos verificados no admiten DLNA.')));return;}
    if (watchData == null) {
      sendMessage(Message(Text('等待视频加载'.i18n)));
      return;
    }
    final url = watchData!.url;
    dlnaDevice.value = device;
    await device.setUrl(url);
    await device.play();
    await player.stop();
    _dlnaTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      _getDLNAStatus();
    });
  }

  // 断开 DLNA 设备
  disconnectDLNADevice() async {
    if (dlnaDevice.value == null) {
      return;
    }
    final device = dlnaDevice.value!;
    dlnaDevice.value = null;
    device.stop();
    _dlnaTimer?.cancel();
  }

  // 获取 DLNA 播放状态
  _getDLNAStatus() async {
    final device = dlnaDevice.value;
    if (device == null) {
      return;
    }
    final transportInfo = await device.getTransportInfo();
    if (transportInfo.contains("PLAYING")) {
      isPlaying.value = true;
    } else {
      isPlaying.value = false;
    }
    final dlnaPosition = await device.position();
    final positionParser = PositionParser(dlnaPosition);
    final absTimeArr = positionParser.AbsTime.split(":");
    final absTime = Duration(
      hours: int.parse(absTimeArr[0]),
      minutes: int.parse(absTimeArr[1]),
      seconds: int.parse(absTimeArr[2]),
    );
    position.value = absTime;
    positionParser.TrackDurationInt;
    duration.value = Duration(seconds: positionParser.TrackDurationInt);
  }

  // Verifica si el host de una URL es alcanzable vía TCP.
  // Dart maneja EHOSTUNREACH (errno 113) limpiamente;
  // libmpv/libavformat tienen un bug que causa SIGSEGV con ese errno.
  Future<bool> _isHostReachable(String url) async {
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
      logger.severe('Host inalcanzable: $url — ${e.message}');
      return false;
    } catch (_) {
      return true; // Error desconocido: dejar que libmpv lo intente
    }
  }

  // Intenta abrir el player con la URL dada.
  // Retorna true si el player fue abierto correctamente.
  // Retorna false si la URL es error:// o el host no es alcanzable.
  Future<bool> _tryOpenPlayer(
      String url, Map<String, String>? headers) async {
    if (url.startsWith('error://')) {
      logger.severe('URL de error recibida: $url');
      return false;
    }
    if (!await _isHostReachable(url)) {
      return false;
    }
    if (_closing || !playbackLease.isActive) return false;
    final window=playbackWindow;
    if(window==null){await player.open(Media(url,httpHeaders:headers));return true;}
    // Validate the real duration while paused before revealing a segment.
    // No guessed timestamps, and alternate servers must match the same cut.
    try{
      _windowReady=false;
      await player.open(Media(url,httpHeaders:headers),play:false);
      final clock=Stopwatch()..start();
      while(!_closing&&player.state.duration.inSeconds<=0&&clock.elapsed<const Duration(seconds:8)){
        await Future<void>.delayed(const Duration(milliseconds:100));
      }
      if(_closing||!window.segment.matchesDuration(player.state.duration.inSeconds)){
        await player.stop();return false;
      }
      await player.seek(Duration(seconds:window.initial));
      final seeking=Stopwatch()..start();
      while(!_closing&&(player.state.position.inSeconds-window.initial).abs()>1&&seeking.elapsed<const Duration(seconds:4)){
        await Future<void>.delayed(const Duration(milliseconds:100));
      }
      if(_closing||(player.state.position.inSeconds-window.initial).abs()>1||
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
  Future<void> _safePlayerInit() async {
    if (_closing) return;
    try {
      // av://lavfi:color genera frames localmente sin red — siempre disponible
      // play:false evita que mpv empiece a reproducir (wakelock=1)
      await player.open(
        Media('av://lavfi:color=black:size=2x2:rate=1'),
        play: false,
      );
      // Esperar a que mpv procese el open antes de stop()
      await Future.delayed(const Duration(milliseconds: 300));
      await player.stop();
      // Esperar a que el stop complete (estado 'idle') antes de retornar
      // Si retornamos muy rápido y el usuario navega atrás, video_output_dispose
      // puede correr mientras el stop aún está en progreso → crash
      await Future.delayed(const Duration(milliseconds: 500));
      logger.info('_safePlayerInit completado');
    } catch (e) {
      logger.severe('_safePlayerInit error: $e');
      try {
        await Future.delayed(const Duration(milliseconds: 500));
        await player.stop();
      } catch (_) {}
    }
  }

  // 播放器相关操作
  playOrPause() async {
    if (_closing||segmented&&(!_windowReady||_segmentFinishing)) return;
    if (dlnaDevice.value == null) {
      player.playOrPause();
      return;
    }
    if (isPlaying.value) {
      await dlnaDevice.value!.pause();
    } else {
      await dlnaDevice.value!.play();
    }
  }

  seek(Duration duration) async {
    _noteQualitySeek();
    if (dlnaDevice.value == null) {
      if(segmented){if(_windowReady&&!_segmentFinishing)await player.seek(playbackWindow!.physical(duration));}
      else await player.seek(duration);
      return;
    }
    final curr = await dlnaDevice.value!.position();
    final diff = duration - position.value;
    await dlnaDevice.value!.seekByCurrent(curr, diff.inSeconds);
  }

  @override
  void onClose() async {
    if (_closing) return;
    final saveProgress=_recordEpisodeProgress();
    final saveQuality=_finishQuality();
    _closing = true;
    _qualityTimer?.cancel();_manifestCancellation?.cancel('Player closed');
    _recoveryTimer?.cancel();
    try {
    await saveProgress;await saveQuality;
    _tasteTimer?.cancel();
    await _tastePermission?.cancel();
    _flushTaste();
    _resetTaste();
    final tracking=canonicalKeys[index.value];
    if (!_recovering&&(!segmented||_segmentCompleted&&playbackWindow!.last)&&JiruHubStorage.getSetting(SettingKey.autoTracking)==true && anilistID != "" &&
      (canonicalKeys.isEmpty||tracking?.releaseId.toString()==anilistID&&tracking!.number>0)) {
      AniListProvider.editList(
        status: AnilistMediaListStatus.current,
        progress: tracking?.number??playIndex + 1,
        mediaId: anilistID,
      );
    }
    if (Platform.isAndroid) {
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
    _dlnaTimer?.cancel();
    final remote = dlnaDevice.value;
    if (remote != null) {
      try { await remote.stop(); } catch (_) {}
      dlnaDevice.value = null;
    }
    try { await player.pause(); } catch (_) {}
    try {
      await player.stop();
      // Dar tiempo a libmpv para liquidar su estado antes de dispose
      await Future.delayed(const Duration(milliseconds: 400));
    } catch (_) {}
    try {
      await _saveHistory();
    } catch (_) {}
    } finally {
      try {
        await player.dispose();
        playbackLease.release();
      } catch (e) {
        // Keep previews blocked if actual episode teardown fails.
        logger.severe('player.dispose error: $e');
      }
      logger.info('dispose video controller');
      super.onClose();
    }
  }
}

class Message {
  final Widget child;
  final Duration time;
  Message(this.child, {this.time = const Duration(seconds: 3)});
}
