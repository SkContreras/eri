// ignore_for_file: use_build_context_synchronously

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_windows_webview/flutter_windows_webview.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/views/dialogs/tmdb_binding.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/views/pages/watch/watch_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/utils/external_player.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/messenger.dart';

class DetailPageController extends GetxController {
  DetailPageController({
    required this.package,
    required this.url,
    this.heroTag,
  });

  final String package;
  final String url;
  final String? heroTag;

  ScrollController scrollController = ScrollController();

  final RxBool isFavorite = false.obs;
  final Rx<ExtensionDetail?> data = Rx(null);
  final Rx<History?> history = Rx(null);
  final RxString error = ''.obs;
  final RxBool isLoading = true.obs;
  final RxInt selectEpGroup = 0.obs;
  final RxString aniListID = ''.obs;
  final Rx<TMDBDetail?> tmdb = Rx(null);
  final Rx<OfficialAnimeStructure?> officialStructure = Rx(null);
  int _structureEpoch=0;
  StreamSubscription<dynamic>? _structurePermission;
  final Rx<ExtensionService?> runtime = Rx(null);
  ExtensionType get type =>
      runtime.value?.extension.type ?? ExtensionType.bangumi;
  Extension? get extension => runtime.value?.extension;

  ExtensionDetail? get detail => data.value;
  set detail(ExtensionDetail? value) => data.value = value;

  TMDBDetail? get tmdbDetail => tmdb.value;
  set tmdbDetail(TMDBDetail? value) => tmdb.value = value;

  String? get backgorund {
    String? bg;
    if (tmdbDetail != null && tmdbDetail!.backdrop != null) {
      bg = TmdbApi.getImageUrl(tmdbDetail!.backdrop!) ?? '';
    } else {
      bg = detail?.cover;
    }
    return bg;
  }

  JiruHubDetail? _miruDetail;

  int _tmdbID = -1;
  bool _closed = false, _refreshing = false;
  bool get _sourceAvailable => !_closed && runtime.value != null &&
      identical(ExtensionUtils.runtimes[package], runtime.value) &&
      SearchSourceAccess.allows(runtime.value?.extension,
        adultAllowed: SearchSourceAccess.adultAllowed());

  bool get sourceAvailable => _sourceAvailable;
  final _flyoutController = fluent.FlyoutController();

  @override
  void onInit() {
    _structurePermission=JiruHubStorage.settings.watch(key:SettingKey.homeMetadata).listen((_) {
      ++_structureEpoch;officialStructure.value=null;
      if(AnimeDiscovery.metadataEnabled) unawaited(_loadOfficialStructure());
    });
    onRefresh();
    if (Get.isRegistered<MainController>()) Get.find<MainController>().setAcitons([
      fluent.IconButton(
        icon: const Icon(fluent.FluentIcons.pop_expand),
        onPressed: () async {
          if (!_sourceAvailable) return;
          final webview = FlutterWindowsWebview();
          await webview.setUA(JiruHubStorage.getUASetting().toString());
          webview.launchWebview(
            extension!.webSite + url,
            WebviewOptions(
              onNavigation: (url) {
                if (Uri.parse(url).host != Uri.parse(extension!.webSite).host) {
                  return false;
                }
                webview.getCookies(url).then((value) async {
                  if (value.containsKey("cf_clearance")) {
                    debugPrint("验证通过");
                  }
                  runtime.value!.setCookie(
                    value.entries
                        .map((e) => '${e.key}=${e.value}')
                        .toList()
                        .join(';'),
                  );
                });

                return false;
              },
            ),
          );
        },
      ),
      fluent.FlyoutTarget(
        controller: _flyoutController,
        child: fluent.IconButton(
          icon: const Icon(fluent.FluentIcons.more),
          onPressed: () {
            _flyoutController.showFlyout(builder: (context) {
              return SizedBox(
                width: 300,
                child: Card(
                    child: fluent.Column(
                  mainAxisSize: fluent.MainAxisSize.min,
                  children: [
                    if (detail != null)
                      fluent.ListTile(
                        title: Text(
                          'detail.modify-tmdb-binding'.i18n,
                        ),
                        onPressed: () {
                          router.pop();
                          modifyTMDBBinding();
                        },
                      )
                  ],
                )),
              );
            });
          },
        ),
      )
    ]);
    super.onInit();
  }

  Future<void> onRefresh() async {
    if (_closed || _refreshing) return;
    _refreshing = true;
    ++_structureEpoch;officialStructure.value=null;
    error.value = '';
    isLoading.value = true;
    runtime.value = ExtensionUtils.runtimes[package];
    try {
      if (!_sourceAvailable) throw StateError('search.source-blocked'.i18n);
      await refreshFavorite();
      if (!_sourceAvailable) return;
      _miruDetail = await DatabaseService.getJiruHubDetail(package, url);
      if (!_sourceAvailable) return;
      _tmdbID = _miruDetail?.tmdbID ?? -1;
      aniListID.value = _miruDetail?.aniListID ?? '';
      await getDetail();
      if (!_sourceAvailable) return;
      // Optional metadata/history failures must not block playable details.
      // TMDB enrichment is not a prerequisite for opening the detail.
      getTMDBDetail().catchError((Object _) {});
      unawaited(_loadOfficialStructure());
      if (!_sourceAvailable) return;
      try { await getHistory(); } catch (_) {}
    } catch (_) {
      if (!_closed) error.value = 'search.detail-load-failed'.i18n;
    } finally {
      _refreshing = false;
      if (!_closed) {
        if (!_sourceAvailable) error.value = 'search.source-blocked'.i18n;
        isLoading.value = false;
      }
    }
  }

  // 修改 tmdb 绑定
  modifyTMDBBinding() async {
    // 判断是否有 key
    if (JiruHubStorage.getSetting(SettingKey.tmdbKey) == "") {
      showPlatformSnackbar(
        context: currentContext,
        content: 'detail.tmdb-key-missing'.i18n,
        severity: fluent.InfoBarSeverity.error,
      );
      return;
    }

    dynamic data;
    if (Platform.isAndroid) {
      data = await Get.to(TMDBBinding(
        title: detail!.title,
      ));
    } else {
      data = await fluent.showDialog(
        context: currentContext,
        builder: (context) => TMDBBinding(title: detail!.title),
      );
    }
    if (data is Map && data['id'] is int && data['media_type'] is String) {
      await getRemoteTMDBDetail(
        id: data['id'] as int,
        mediaType: data['media_type'] as String,
      );
    }
  }

  Future<void> getDetail() async {
    ExtensionDetail? cached;
    try {
      final stored = _miruDetail;
      if (stored != null) {
        final decoded = jsonDecode(stored.data);
        if (decoded is Map) cached = ExtensionDetail.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // Malformed persisted data can be replaced by a fresh response.
    }
    if (!_sourceAvailable) return;
    try {
      await getRemoteDeatil();
    } catch (_) {
      if (!_sourceAvailable) return;
      if (cached == null) rethrow;
      detail = cached;
    }
  }

  Future<void> getRemoteDeatil() async {
    if (!_sourceAvailable) return;
    final result = await runtime.value!.detail(url);
    if (!_sourceAvailable) return;
    detail = result;
    // Local storage failure must not discard a usable remote detail.
    try {
      await DatabaseService.putJiruHubDetail(package, url, result,
        tmdbID: _tmdbID, anilistID: aniListID.value);
    } catch (_) {}
  }

  Future<void> _loadOfficialStructure() async {
    final selected=detail, epoch=++_structureEpoch;
    final linked=int.tryParse(aniListID.value);
    bool current()=>_sourceAvailable && identical(detail,selected) &&
      epoch==_structureEpoch && AnimeDiscovery.metadataEnabled &&
      (int.tryParse(aniListID.value)==linked);
    if(selected==null||type!=ExtensionType.bangumi||extension?.nsfw==true||!current())return;
    try {
      final raw=linked!=null&&linked>0
        ?await AnimeDiscovery.seriesInstallmentById(linked)
        :await AnimeDiscovery.seriesInstallmentByTitle(selected.title);
      if(!current())return;
      final seed=OfficialInstallment.decode(raw);
      if(seed==null||!seed.regular)return;
      final structure=await OfficialSeriesLoader.load(seed,(id)async=>
        OfficialInstallment.decode(await AnimeDiscovery.seriesInstallmentById(id)),current:current);
      if(!current() || (!structure.corroborates(selected) && (linked==null||linked!=seed.id)))return;
      officialStructure.value=structure;
      // Only resolve by the verified root if no cached/user TMDB binding.
      // No tracking ID is changed during metadata enrichment.
      if(tmdbDetail==null && _tmdbID<=0 && current()) {
        final remote=await TmdbApi.getAnimeSeriesDetail(structure.root.title,aliases:structure.root.aliases);
        if(remote==null||!current()||tmdbDetail!=null||_tmdbID>0)return;
        if(structure.placements(remote).isEmpty)return;
        tmdbDetail=remote;
        final stored=await DatabaseService.putTMDBDetail(remote.id,remote,remote.mediaType);
        if(!current()||!identical(tmdbDetail,remote))return;
        _tmdbID=stored;
        await DatabaseService.putJiruHubDetail(package,url,selected,
          tmdbID:stored,anilistID:aniListID.value);
      }
    } catch (_) {
      // Metadata is optional. Existing source playback remains available.
    }
  }

  Future<void> getTMDBDetail() async {
    final stored = await DatabaseService.getTMDBDetail(_tmdbID);
    if (!_sourceAvailable) return;
    tmdbDetail = stored;
    if (detail == null) {
      return;
    }
    if (tmdbDetail == null) {
      await getRemoteTMDBDetail();
      return;
    }
    await getRemoteTMDBDetail(id: tmdbDetail!.id, mediaType: tmdbDetail!.mediaType);
  }

  Future<void> getRemoteTMDBDetail({int? id, String? mediaType}) async {
    final selected = detail;
    if (selected == null || !_sourceAvailable) return;
    final remote = id != null && mediaType != null
        ? await TmdbApi.getDetail(id, mediaType)
        : type == ExtensionType.bangumi
          ? await TmdbApi.getAnimeSeriesDetail(selected.title)
          : await TmdbApi.getDetailBySearch(selected.title);
    if (remote == null || !_sourceAvailable || !identical(detail, selected)) return;
    if(id==null&&tmdbDetail!=null)return;
    tmdbDetail = remote;
    final storedId = await DatabaseService.putTMDBDetail(remote.id, remote, remote.mediaType);
    if (!_sourceAvailable || !identical(detail, selected)) return;
    _tmdbID = storedId;
    await DatabaseService.putJiruHubDetail(package, url, selected,
      tmdbID: _tmdbID, anilistID: aniListID.value);
  }

  saveAniListIds() async {
    await DatabaseService.putJiruHubDetail(
      package,
      url,
      detail!,
      tmdbID:_tmdbID,
      anilistID: aniListID.value,
    );
    officialStructure.value=null;
    unawaited(_loadOfficialStructure());
  }

  getHistory() async {
    // 获取历史记录
    final history_ = await DatabaseService.getHistoryByPackageAndUrl(
      package,
      url,
    );
    if (history_ != null) {
      // 并且剧集的数量大于历史记录的剧集列表数量 防止历史记录超出剧集列表数量
      final groups = detail?.episodes;
      if (groups != null && history_.episodeGroupId >= 0 &&
          history_.episodeGroupId < groups.length && history_.episodeId >= 0 &&
          history_.episodeId < groups[history_.episodeGroupId].urls.length &&
          !_closed) {
        history.value = history_;
        selectEpGroup.value = history_.episodeGroupId;
        return;
      }
    }
    if (!_closed) history.value = null;
  }

  refreshFavorite() async {
    isFavorite.value = await DatabaseService.isFavorite(
      package: package,
      url: url,
    );
  }

  toggleFavorite() async {
    if (detail == null) {
      return;
    }
    try {
      await DatabaseService.toggleFavorite(
        package: package,
        url: url,
        cover: detail!.cover,
        name: detail!.title,
      );
    } catch (e) {
      showPlatformSnackbar(
        context: currentContext,
        content: e.toString().split('\n')[0],
        severity: fluent.InfoBarSeverity.error,
      );
      rethrow;
    }
    await refreshFavorite();
    Get.find<HomePageController>().onRefresh();
  }

  goWatch(
    BuildContext context,
    List<ExtensionEpisode> urls,
    int index,
    int selectEpGroup,
  ) async {
    if (index < 0 || index >= urls.length || detail == null || _closed) return;
    if (!_sourceAvailable) {
      showPlatformSnackbar(
        context: currentContext,
        content: FlutterI18n.translate(
          currentContext,
          'common.extension-missing',
          translationParams: {
            'package': package,
          },
        ),
        severity: fluent.InfoBarSeverity.error,
      );
      return;
    }

    if (type == ExtensionType.bangumi) {
      final player = JiruHubStorage.getSetting(SettingKey.videoPlayer).toString();

      if (player != 'built-in') {
        showPlatformSnackbar(
          context: currentContext,
          content: FlutterI18n.translate(
            currentContext,
            'external-player-launching',
            translationParams: {
              'player': player,
            },
          ),
        );
        late ExtensionBangumiWatch watchData;
        try {
          watchData = await runtime.value!.watch(urls[index].url)
              as ExtensionBangumiWatch;
        } catch (e) {
          showPlatformSnackbar(
            context: currentContext,
            content: e.toString().split('\n')[0],
            severity: fluent.InfoBarSeverity.error,
          );
          return;
        }
        try {
          if (!_sourceAvailable || !context.mounted) return;
          if (GetPlatform.isMobile) {
            await launchMobileExternalPlayer(watchData.url, player);
            return;
          }
          await launchDesktopExternalPlayer(watchData.url, player,
              watchData.headers ?? {}, watchData.subtitles ?? []);
          return;
        } catch (e) {
          showPlatformSnackbar(
            context: currentContext,
            content: e.toString().split('\n')[0],
            severity: fluent.InfoBarSeverity.error,
          );
        }
      }
    }

    if (!_sourceAvailable || !context.mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 600),
        pageBuilder: ((context, animation, secondaryAnimation) {
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(
              CurvedAnimation(
                parent: animation,
                curve: Curves.ease,
              ),
            ),
            child: WatchPage(
              cover: detail!.cover,
              playList: urls,
              package: package,
              playerIndex: index,
              title: detail!.title,
              episodeGroupId: selectEpGroup,
              detailUrl: url,
              anilistID: aniListID.value,
            ),
          );
        }),
      ),
    );
    if (!_closed && _sourceAvailable) {
      try { await getHistory(); } catch (_) {}
    }
  }

  @override
  void onClose() {
    _closed = true;
    ++_structureEpoch;
    unawaited(_structurePermission?.cancel());
    scrollController.dispose();
    if (Get.isRegistered<MainController>()) Get.find<MainController>().setAcitons([]);
    super.onClose();
  }
}
