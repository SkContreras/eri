import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/media/episode_sources.dart';
import 'package:jiruhub/views/pages/watch/episode_source_host.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/detail_crosswalk.dart';
import 'package:jiruhub/views/dialogs/anilist_binding_dialog.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/data/services/discover_media_memory.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
// ignore_for_file: use_build_context_synchronously

import 'dart:async';
import 'package:jiruhub/services/reader/reader_union.dart';
import 'dart:convert';
import 'dart:io';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/data/services/detail_metadata_identity.dart';
import 'package:jiruhub/data/services/detail_metadata_retry.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/services/media/episode_context.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:jiruhub/views/pages/extension/extension_web_page.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/anime_lists_mapping.dart';
import 'package:jiruhub/data/services/anime_lists_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_source_discovery.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/unified_playback_selection.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/views/dialogs/tmdb_binding.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/views/pages/watch/watch_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/services/reader/reader_languages.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/detail_preview_cache.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/utils/external_player.dart';
import 'package:jiruhub/services/media/desktop_players.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/messenger.dart';

class DetailPageController extends GetxController {
  DetailPageController({
    required this.package,
    required this.url,
    this.heroTag,this.searchCatalogHint,
  });

  final String package;
  final String url;
  final String? heroTag;
  final SearchCatalogHint? searchCatalogHint;

  ScrollController scrollController = ScrollController();

  final RxBool isFavorite = false.obs;
  final Rx<ExtensionDetail?> data = Rx(null);
  final Rx<History?> history = Rx(null);
  final RxString error = ''.obs;
  final RxBool isLoading = true.obs;
  final localPreview = Rx<ExtensionDetail?>(null);
  final RxInt selectEpGroup = 0.obs;
  final readerBanner = RxnString();
  final readerCover = RxnString();
  final RxString aniListID = ''.obs;
  final Rx<TMDBDetail?> tmdb = Rx(null);
  final animeChoices=<OfficialInstallment>[].obs;
  final tmdbChoices=<TmdbChoice>[].obs;
  final Rx<OfficialAnimeStructure?> officialStructure = Rx(null);
  final RxBool structureLoading = false.obs;

  // Reuse the exact season data already loaded for the episode cards. No
  // additional lookup or title-based guess is needed to open the watch page.
  final _watchSeasons = <(int, int), Map<int, TmdbEpisodeArtwork>>{};
  Future<Map<int, TmdbEpisodeArtwork>> watchSeason(int id, int season, CancelToken token) async {
    final data = await TmdbApi.getSeasonEpisodes(id, season, cancelToken:token);
    if (!_closed && !token.isCancelled && data.isNotEmpty && tmdbDetail?.id == id) {
      _watchSeasons[(id,season)] = data;
      while (_watchSeasons.length > 4) { _watchSeasons.remove(_watchSeasons.keys.first); }
    }
    return data;
  }

  Map<int,TmdbEpisodeArtwork> _watchMetadata(ExtensionDetail source, int group,
      List<ExtensionEpisode> episodes, Map<int,CanonicalEpisodeKey> keys) {
    final meta = tmdbDetail;
    if (meta == null || _watchSeasons.isEmpty || meta.mediaType != 'tv' ||
        (JiruHubStorage.getSetting(SettingKey.tmdbKey) as String? ?? '').isEmpty) return const {};
    final result = <int,TmdbEpisodeArtwork>{};
    void add(int i, int? season, int? n) {
      final info = _watchSeasons[(meta.id, season)]?[n];
      if (info != null) result[i] = info;
    }
    final catalog = unifiedCatalog.value;
    if (keys.isNotEmpty && catalog != null) {
      final byKey = {for (final ep in catalog.episodes) ep.key:ep};
      final seasons = {for (final section in catalog.sections) section.id:section.season};
      for (final e in keys.entries) {
        final ep = byKey[e.value];
        if (ep != null) add(e.key, seasons[ep.section], ep.artworkNumber);
      }
    } else if (keys.isEmpty) {
      for (final slice in SeasonResolver.resolve(source, meta)) {
        if (slice.group != group || slice.artworkOffset == null) continue;
        for (final i in slice.indices) {
          if (i >= 0 && i < episodes.length) add(i, slice.season, slice.episodeNumber(episodes[i]));
        }
      }
    }
    return result;
  }
  int _structureEpoch=0;
  final _structureRetry = DetailMetadataRetry();
  final metadataWaiting = false.obs;

  int _nextStructureEpoch() {
    _structureRetry.cancel();
    if (!_closed) metadataWaiting.value = false;
    return ++_structureEpoch;
  }

  final Rx<UnifiedEpisodeCatalog?> unifiedCatalog=Rx(null);
  final RxBool catalogLoading=false.obs;
  final _catalogSources=<CatalogSourceKey,CatalogSourceDetail>{};
  final _catalogProjections=CatalogProjectionCache();
  Map<int,AnimeListsMapping> _crosswalks=const {};
  String? _crosswalkVersion;
  void _crosswalkChanged(){
    final digest=AnimeListsStore.status.value.digest;
    if(_closed||digest==_crosswalkVersion)return;
    _crosswalkVersion=digest;
    unawaited(_refreshCrosswalks());
  }
  Future<void> _refreshCrosswalks()async{
    final graph=officialStructure.value;
    if(!_usesUnifiedCatalog||graph==null||_localCatalogOnly||!AnimeDiscovery.metadataEnabled)return;
    final version=AnimeListsStore.status.value.digest;
    final result=<int,AnimeListsMapping>{};
    for(final release in graph.releases){
      if(release.anidbId==null)continue;
      final row=await AnimeListsStore.lookup(release.anidbId!);
      if(row!=null)result[release.id]=row;
    }
    if(_closed||!identical(graph,officialStructure.value)||version!=AnimeListsStore.status.value.digest)return;
    _crosswalks=result;
    _publishCatalog();
  }
  final _catalogHistory=<CatalogSourceKey,Future<History?>>{};
  Timer? _catalogPublishTimer;
  int _catalogMigrationGeneration=0;
  DiscoverCancellation? _catalogCancellation;
  int? _catalogTargetRelease;
  DiscoverCancellation? _selectionCancellation;
  int _catalogEpoch=0;
  StreamSubscription<dynamic>? _structurePermission;
  bool _localCatalogOnly=false;
  bool get localCatalogOnly=>_localCatalogOnly;
  String? _offlineVersion;
  void _offlineChanged(){
    final version=OfflineAnimeDatabase.status.value.version;
    if(_closed||_offlineVersion==version)return;
    _offlineVersion=version;
    if(detail==null||_refreshing)return;
    _nextStructureEpoch();officialStructure.value=null;_resetCatalog();
    unawaited(_refreshMetadata());
  }
  final Rx<ExtensionService?> runtime = Rx(null);
  ExtensionType get type =>
      runtime.value?.extension.type ?? ExtensionType.bangumi;
  Extension? get extension => runtime.value?.extension;

  ExtensionDetail? get detail => data.value;
  set detail(ExtensionDetail? value) => data.value = value;

  TMDBDetail? get tmdbDetail => tmdb.value;
  set tmdbDetail(TMDBDetail? value) {
    tmdb.value=value;
    if(officialStructure.value!=null&&_catalogSources.isNotEmpty)_publishCatalog();
  }

  JiruHubDetail? _miruDetail;

  int _tmdbID = -1;
  int _tmdbEpoch = 0;
  bool _closed = false, _refreshing = false;
  bool get _sourceAvailable => !_closed && runtime.value != null &&
      identical(ExtensionUtils.runtimes[package], runtime.value) &&
      SearchSourceAccess.allows(runtime.value?.extension,
        adultAllowed: SearchSourceAccess.adultAllowed());

  bool get sourceAvailable => _sourceAvailable;
  bool _scenePlaybackTaken = false;
  bool _historyPlaybackTaken = false;

  bool historyPlaybackPending(HistoryPlaybackIntent intent) {
    if (type != ExtensionType.bangumi || !intent.opens(package, url) || !_sourceAvailable ||
        error.value.isNotEmpty) return false;
    // The original verified source is sufficient; do not wait for probes of
    // other extensions or optional artwork before resuming that destination.
    if (historyPlaybackSelection(intent)?.canonical != null) return false;
    return (intent.replacement?.originalDetail != null || intent.timeline != null ||
        (int.tryParse(aniListID.value) ?? 0) > 0 ||
        UnifiedCatalogStore.releaseFor(package, url) != null) &&
        (structureLoading.value || catalogLoading.value);
  }

  HistoryPlaybackSelection? takeHistoryPlayback(HistoryPlaybackIntent intent) {
    if (isLoading.value || _historyPlaybackTaken) return null;
    _historyPlaybackTaken = true;
    return historyPlaybackSelection(intent);
  }

  HistoryPlaybackSelection? historyPlaybackSelection(
    HistoryPlaybackIntent intent,
  ) {
    final selected = detail;
    if (!_sourceAvailable || error.value.isNotEmpty || selected == null ||
        type != intent.type) return null;
    if (type != ExtensionType.bangumi) {
      final chapter = intent.episodeFor(selected, package: package, url: url);
      return chapter == null ? null : HistoryPlaybackSelection(chapter.group, chapter.index);
    }
    return intent.resolve(selected, package: package, url: url,
        version: extension!.version, catalog: unifiedCatalog.value);
  }

  /// A scene card can request one opening after the detail has loaded. Returning
  /// from the player, rebuilding, or refreshing must never open it a second time.
  SceneEpisodeSelection? takeScenePlayback(ScenePlaybackIntent intent) {
    if (isLoading.value || _scenePlaybackTaken) return null;
    _scenePlaybackTaken = true;
    final selected = detail;
    if (!_sourceAvailable || error.value.isNotEmpty || selected == null ||
        type != ExtensionType.bangumi || intent.package != package || intent.url != url ||
        !identical(intent.runtime, runtime.value)) {
      return null;
    }
    return intent.episodeFor(selected, linkedId: int.tryParse(aniListID.value),
      verifiedId: UnifiedCatalogStore.releaseFor(package, url));
  }
  final _flyoutController = fluent.FlyoutController();

  StreamSubscription<dynamic>? _aniListLibraryChanges;
  Worker? _aniListIdentityChanges;

  @override
  void onInit() {
    _offlineVersion=OfflineAnimeDatabase.status.value.version;
    OfflineAnimeDatabase.status.addListener(_offlineChanged);
    _crosswalkVersion=AnimeListsStore.status.value.digest;
    AnimeListsStore.status.addListener(_crosswalkChanged);
    unawaited(AnimeListsStore.initialize());
    _structurePermission=JiruHubStorage.settings.watch(key:SettingKey.homeMetadata).listen((_) {
      _nextStructureEpoch();officialStructure.value=null;
      _resetCatalog();
      unawaited(_refreshMetadata());
    });
    _aniListLibraryChanges = JiruHubStorage.settings.watch().listen((change) {
      if (change.key == AniListLibrarySync.libraryKey ||
          change.key == AniListLibrarySync.pendingKey ||
          change.key == AniListLibrarySync.knownKey ||
          change.key == UnifiedCatalogStore.bindingsKey ||
          change.key == SettingKey.aniListToken ||
          change.key == SettingKey.aniListUserId) {
        unawaited(refreshFavorite().catchError((Object _) {}));
      }
    });
    _aniListIdentityChanges = ever(aniListID, (_) {
      _selectedRelease = null;
      _releaseReported = false;
      unawaited(refreshFavorite().catchError((Object _) {}));
    });
    unawaited(AniListLibrarySync.shared.refreshIfStale().catchError((Object _) {}));
    onRefresh(preferVerifiedCache: true);
    super.onInit();
  }

  List<Widget> desktopActions() => [
      Builder(builder: (context) => fluent.IconButton(
        icon: const Icon(Icons.public),
        onPressed: () async {
          if (_sourceAvailable) await openExtensionWeb(context, package, detail: url);
        },
      )),
      fluent.FlyoutTarget(
        controller: _flyoutController,
        child: fluent.IconButton(
          icon: const Icon(fluent.FluentIcons.more),
          onPressed: () {
            _flyoutController.showFlyout<void>(builder: (context) {
              return SizedBox(
                width: 300,
                child: Card(
                    child: fluent.Column(
                  mainAxisSize: fluent.MainAxisSize.min,
                  children: [
                    if (detail != null && type==ExtensionType.bangumi)
                      fluent.ListTile(
                        title:Text('detail.modify-anilist-binding'.i18n),
                        onPressed:(){
                          Navigator.of(context).pop();
                          unawaited(modifyAniListBinding());
                        },
                      ),
                    if (detail != null)
                      fluent.ListTile(
                        title: Text(
                          'detail.modify-tmdb-binding'.i18n,
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                          if (_sourceAvailable) modifyTMDBBinding();
                        },
                      )
                  ],
                )),
              );
            });
          },
        ),
      )
    ];

  Future<void> onRefresh({bool preferVerifiedCache = false}) async {
    if (_closed || _refreshing) return;
    _refreshing = true;
    ++_tmdbEpoch;
    animeChoices.clear();tmdbChoices.clear();
    _nextStructureEpoch();officialStructure.value=null;
    _selectedRelease = null;
    _releaseReported = false;
    _resetCatalog();
    error.value = '';
    isLoading.value = true;
    runtime.value = ExtensionUtils.runtimes[package];
    try {
      if (!_sourceAvailable) throw StateError('search.source-blocked'.i18n);
      // Favorite state is optional; never serialize it ahead of details.
      final favorite=refreshFavorite().catchError((Object _){});
      final historyRequest=DatabaseService.getHistoryByPackageAndUrl(package,url)
        .catchError((Object _)=>null);
      localPreview.value = DetailPreviewCache.peek(runtime.value, url);
      _miruDetail = await DatabaseService.getJiruHubDetail(package, url);
      if (!_sourceAvailable) return;
      _tmdbID = _miruDetail?.tmdbID ?? -1;
      aniListID.value = _miruDetail?.aniListID ?? '';
      final plan = searchCatalogHint?.readerPlan;
      if(type==ExtensionType.manga && plan!=null && identical(plan.primary.hit.source,extension) && plan.primary.hit.item.url==url){
        final loaded=plan.apply();
        detail=loaded;
        final pending=plan.pending;
        if(pending!=null){
          unawaited(pending.then((editions){
            if(!_sourceAvailable||!identical(detail,loaded))return;
            final primary=plan.primary;
            final language=primary.detail.episodes![primary.group].title;
            final tail=combineEditions(editions.where((e)=>
              identical(ExtensionUtils.runtimes[e.hit.source.package]?.extension,e.hit.source) &&
              SearchSourceAccess.canOpen(e.hit.source.package,requireAvailable:true) &&
              baseLanguage(e.detail.episodes![e.group].title)==baseLanguage(language)).toList(),language);
            if(tail==null)return;
            final chapters=plan.chapters;
            final last=chapters.map(chapterNumber).whereType<double>().lastOrNull;
            if(last==null)return;
            final extra=tail.chapters.where((ep)=>(chapterNumber(ep)??-1)>last).toList();
            if(extra.isEmpty)return;
            chapters.addAll(extra);
            data.refresh();
          }));
        }
      }else{
        await getDetail(preferVerifiedCache: preferVerifiedCache);
      }
      if (!_sourceAvailable) return;
      // Optional metadata/history failures must not block playable details.
      // TMDB enrichment is not a prerequisite for opening the detail.
      unawaited(_refreshMetadata());
      if (!_sourceAvailable) return;
      // These local queries started before remote detail extraction. Commit
      // their results before user interaction, so late history cannot change
      // the episode group that the user just selected.
      await favorite;
      int? readingSelection;
      if (type != ExtensionType.bangumi && _sourceAvailable) {
        final groups = detail?.episodes ?? const <ExtensionEpisodeGroup>[];
        if (groups.isNotEmpty && groups.any(languageGroup)) {
          final saved = JiruHubStorage.getSetting(_languageKey);
          final selected = searchCatalogHint?.readerPlan?.primary.group ?? readerGroup(groups, saved is String ? saved : null,
              locale: Get.locale?.languageCode ?? 'es');
          await selectReaderGroup(selected, remember: false);
          readingSelection = selected;
        }
      }
      if (!_sourceAvailable) return;
      try { await getHistory(pending: historyRequest); } catch (_) {}
      if (_sourceAvailable && readingSelection != null) {
        selectEpGroup.value = readingSelection;
      }
    } catch (_) {
      if (!_closed) error.value = 'search.detail-load-failed'.i18n;
    } finally {
      _refreshing = false;
      if (!_closed) {
        if (!_sourceAvailable) error.value = 'search.source-blocked'.i18n;
        isLoading.value = false;
        localPreview.value = null;
      }
    }
  }

  Future<void> modifyAniListBinding()async{
    final selected=detail;
    if(selected==null||!_sourceAvailable||type!=ExtensionType.bangumi)return;
    final dialog=AnilistBindingDialog(title:AnimeTitleEvidence.withoutYear(selected.title),type:AnilistType.anime);
    final result=Platform.isAndroid?await Get.to<Object?>(()=>dialog):
      await fluent.showDialog<Object?>(context:currentContext,builder:(_)=>dialog);
    if(result is! Map||!identical(detail,selected))return;
    final id=int.tryParse(result['id'].toString());
    if(id!=null)await chooseAniList(id);
  }

  Future<void> chooseAniList(int id)async{
    if(id<=0||detail==null||!_sourceAvailable)return;
    final previous=aniListID.value;
    aniListID.value=id.toString();
    try{await saveAniListIds();}
    catch(_){
      if(!_sourceAvailable||aniListID.value!=id.toString())return;
      aniListID.value=previous;
      showPlatformSnackbar(context:currentContext,content:'settings.save-failed'.i18n);
    }
  }

  Future<void> chooseTmdb(TmdbChoice choice)async{
    if(!tmdbChoices.contains(choice)||!_sourceAvailable)return;
    try{await getRemoteTMDBDetail(id:choice.id,mediaType:choice.type);}
    catch(_){if(_sourceAvailable)showPlatformSnackbar(context:currentContext,content:'search.detail-load-failed'.i18n);}
  }

  // 修改 tmdb 绑定
  Future<void> modifyTMDBBinding() async {
    final selected = detail;
    if (selected == null || !_sourceAvailable) return;
    // 判断是否有 key
    if (JiruHubStorage.getSetting(SettingKey.tmdbKey) == "") {
      showPlatformSnackbar(
        context: currentContext,
        content: 'detail.tmdb-key-missing'.i18n,
        severity: fluent.InfoBarSeverity.error,
      );
      return;
    }

    final Object? data;
    if (Platform.isAndroid) {
      data = await Get.to<Object?>(() => TMDBBinding(title: selected.title));
    } else {
      data = await fluent.showDialog<Object?>(
        context: currentContext,
        builder: (context) => TMDBBinding(title: selected.title),
      );
    }
    if (!_sourceAvailable || !identical(selected, detail)) return;
    if (data is Map && data['id'] is int && data['media_type'] is String) {
      await getRemoteTMDBDetail(
        id: data['id'] as int,
        mediaType: data['media_type'] as String,
      );
    }
  }

  Future<void> getDetail({bool preferVerifiedCache = false}) async {
    ExtensionDetail? cached;
    try {
      final stored = _miruDetail;
      if (stored != null) {
        cached = DetailPreviewCache.peek(runtime.value, url, raw: stored.data);
        if (cached == null) {
          final decoded = jsonDecode(stored.data);
          if (decoded is Map) cached = ExtensionDetail.fromJson(Map<String, dynamic>.from(decoded));
        }
        if (_sourceAvailable) localPreview.value = cached;
      }
    } catch (_) {
      // Malformed persisted data can be replaced by a fresh response.
    }
    if (!_sourceAvailable) return;
    try {
      await getRemoteDeatil(preferVerifiedCache: preferVerifiedCache);
    } catch (_) {
      if (!_sourceAvailable) return;
      if (cached == null) rethrow;
      detail = cached;
    }
  }

  Future<void> getRemoteDeatil({bool preferVerifiedCache = false}) async {
    if (!_sourceAvailable) return;
    final source = runtime.value!;
    final result = (preferVerifiedCache ? CatalogDetailCache.shared.read(source, url) : null)
        ?? await source.detail(url);
    if (!_sourceAvailable) return;
    detail = result;
    if(type==ExtensionType.bangumi)unawaited(UnifiedCatalogStore.revalidate(package,url,result));
    // Local storage failure must not discard a usable remote detail.
    try {
      await DatabaseService.putJiruHubDetail(package, url, result,
        tmdbID: _tmdbID, anilistID: aniListID.value, preserveAniListLink: true);
    } catch (_) {}
  }

  // A saved local TMDB binding is the only anime request that can run in
  // parallel with AniList. A later manual choice supersedes the entire lookup.
  Future<void> _refreshMetadata()async{
    final selected=detail, epoch=++_tmdbEpoch;
    animeChoices.clear();tmdbChoices.clear();
    if(selected==null||!_sourceAvailable)return;
    try {
      if (type != ExtensionType.bangumi) {
        readerBanner.value = null;
        readerCover.value = null;
        final hint=searchCatalogHint;
        final id = int.tryParse(aniListID.value) ?? selected.anilistId ?? hint?.item.anilistId;
        bool current()=>_sourceAvailable && epoch==_tmdbEpoch && identical(detail,selected) && AnimeDiscovery.metadataEnabled;
        if(extension?.nsfw==false && current()){
          final art=hint?.readerCover==null?await AnimeDiscovery.readerArt(selected.title,id):null;
          if(!current())return;
          readerBanner.value=hint?.readerBanner??ExtensionDetail.readOptionalText(art?['bannerImage']);
          readerCover.value=hint?.readerCover??ExtensionDetail.readOptionalText(art?['coverImage']?['extraLarge']??art?['coverImage']?['large']);
          final mal=hint?.readerMal??selected.malId??art?['idMal'];
          if(mal is int){
            final image=await AnimeDiscovery.malReaderCover(mal);
            if(current()&&image!=null)readerCover.value=image;
          }
        }
        return;
      }
      if (extension?.nsfw == true) {
        if (_tmdbID > 0) await getTMDBDetail(epoch);
        return;
      }
      await DetailMetadataIdentity.enrich(
        saved:_tmdbID>0,
        official:_loadOfficialStructure,
        stored:()=>getTMDBDetail(epoch),
        current:()=>_sourceAvailable&&identical(detail,selected)&&epoch==_tmdbEpoch&&
          _tmdbID<=0&&animeChoices.isEmpty&&!_localCatalogOnly,
        search:()=>getRemoteTMDBDetail(requestEpoch:epoch),
      );
    } catch (_) {
      // Provider failures cannot prevent playing the original source.
    }
  }

  bool get _usesUnifiedCatalog=>DetailMetadataIdentity.usesUnifiedCatalog(android:Platform.isAndroid,tv:isTvEdition);

  Future<void> _loadOfficialStructure({int attempt = 0}) async {
    final selected=detail, epoch=_nextStructureEpoch();
    final linked=int.tryParse(aniListID.value);
    final cachedRelease=UnifiedCatalogStore.releaseFor(package,url,title:selected?.title);
    final verified=selected?.anilistId==null||selected?.anilistId==cachedRelease?cachedRelease:null;
    bool current()=>_sourceAvailable && identical(detail,selected) &&
      epoch==_structureEpoch &&
      (int.tryParse(aniListID.value)==linked);
    if(selected==null||type!=ExtensionType.bangumi||extension?.nsfw==true||!current()){
      if (!_closed) structureLoading.value=false;
      return;
    }
    structureLoading.value=true;
    var incomplete = false;
    try {
      final counts=OfficialInstallment.detailCounts(selected);
      final artworkId=DiscoverIdentityIndex.artworkAniListId(selected.cover);
      final existing=linked!=null&&linked>0?linked:verified;
      final permitted=AnimeDiscovery.metadataEnabled;
      final navigation = searchCatalogHint;
      final listing = navigation?.matchesSource(extension, url) == true
          ? navigation : null;
      final independentlyBound = listing != null &&
          SearchCatalogHint.hasFreshBinding(
            selected, linkedId: linked, verifiedId: verified);
      final validListing = listing == null ||
          listing.applies(extension, url, selected, knownIds: [linked, verified]);
      if (!validListing && !independentlyBound && linked==null) return;
      final hint = validListing ? listing : null;
      final localEvidence = independentlyBound ? null : hint;
      Iterable<CatalogMedia> candidates() sync* {
        yield* AnimeDiscovery.cachedCatalogMedia;
        if (AnimeDiscovery.discoverMetadataEnabled) yield* DiscoverMediaMemory.shared.rows;
      }
      final hinted = permitted ? hint?.lookupId ??
          hint?.resolveCandidates(candidates()) : null;
      final homeId=permitted?DetailMetadataIdentity.homeId(
        HomeAnimeIdentityStore.cached((package:package,url:url)),selected,
        linkedId:linked,verifiedId:verified):null;
      final localFuture=OfflineAnimeDatabase.resolve(AnimeTitleEvidence.clean(selected.title),
        year:ExtensionDetail.readYear(selected.premiere)??(localEvidence==null?null:DiscoverIdentityIndex.itemYear(localEvidence.item)),
        count:selected.episodeCount??localEvidence?.reportedCount??(counts.length==1?counts.single:null),
        verifiedId:existing,hint:selected.anilistId,type:selected.format?.toUpperCase(),
        altTitles:selected.altTitles.map(AnimeTitleEvidence.clean),malId:selected.malId);
      // Existing IDs do not depend on the optional local index lookup.
      final remoteFuture=permitted&&existing!=null&&existing>0
        ?AnimeDiscovery.seriesInstallmentById(existing):null;
      final local=await localFuture;
      if(!current()||AnimeDiscovery.metadataEnabled!=permitted)return;
      final known=existing??(local?.strong==true&&
          (artworkId==null||artworkId==local!.identity.anilist)?local!.identity.anilist:null);
      final mal=selected.malId;
      final malIdentity=known==null&&mal!=null?await OfflineAnimeDatabase.byId('mal',mal):null;
      if(!current())return;
      final target=known??artworkId??hinted??homeId??malIdentity?.anilist??selected.anilistId;
      Future<Map<Object?,Object?>?> byTitle() => AnimeDiscovery.seriesInstallmentByTitle(
        selected.title,
        detailCounts: counts,
        artworkId: artworkId ?? hint?.artworkId, reportedId:hint?.reportedId,
        date: selected.premiere??hint?.releaseDate,
        count: selected.episodeCount??hint?.reportedCount,detail:selected,current:current,
        onConflict:(rows){if(current())animeChoices.assignAll(rows);},
      );
      Map<Object?,Object?>? raw;
      if(permitted){
        raw=remoteFuture!=null?await remoteFuture:target!=null&&target>0
          ?await AnimeDiscovery.seriesInstallmentById(target)
          :mal != null ? await AnimeDiscovery.seriesInstallmentByMal(mal) : await byTitle();
        if (mal != null && target == null && current() && AnimeDiscovery.metadataEnabled) {
          final row = OfficialInstallment.decode(raw);
          if (row == null || row.malId != mal ||
              !row.agreesWithDate(selected.premiere) || !row.agreesWithCount(selected.episodeCount) ||
              !(row.exactTitle(selected.title) || selected.altTitles.any(row.exactTitle))) {
            raw = await byTitle();
          }
        }
      }
      if(!current()||AnimeDiscovery.metadataEnabled!=permitted)return;
      var resolved=OfficialInstallment.decode(raw);
      // Revalidate the hint using the official metadata and fresh detail.
      // If it is stale, revert to normal title resolution without binding IDs.
      if(permitted&&known==null&&target!=null&&
          (resolved==null||!resolved.exactTitle(selected.title)&&!selected.altTitles.any(resolved.exactTitle)||
            !resolved.agreesWithDate(selected.premiere)||!resolved.agreesWithCount(selected.episodeCount)||
            selected.malId!=null&&resolved.malId!=null&&selected.malId!=resolved.malId||
            selected.anilistId!=null&&selected.anilistId!=resolved.id||
            target==malIdentity?.anilist&&artworkId==null&&hinted==null&&homeId==null||
            hinted!=null&&hint!=null&&!hint.confirms(resolved,selected))){
        raw=await byTitle();
        if(!current()||!AnimeDiscovery.metadataEnabled)return;
        resolved=OfficialInstallment.decode(raw);
      }
      if(animeChoices.isNotEmpty)return;
      incomplete = permitted && resolved == null;
      if (permitted && resolved == null && AnimeDiscovery.discoverMetadataEnabled) {
        raw = DiscoverMediaMemory.shared.recover(selected.title, id: known,
          artworkId: artworkId ?? hint?.reportedId ?? hint?.artworkId,
          counts: counts, date: hint?.releaseDate, count: hint?.reportedCount);
        resolved = OfficialInstallment.decode(raw);
      }
      // A confirmed manual choice or a high-confidence alternate title is
      // scoped to this detail. Never add a source alias to the shared cache.
      if(resolved!=null&&raw!=null&&!resolved.exactTitle(selected.title)&&
          (linked==resolved.id||selected.altTitles.any(resolved.exactTitle)||target==null)){
        resolved=OfficialInstallment.decode({...raw,'synonyms':[...resolved.aliases,selected.title]});
      }
      final seed=resolved;
      if(seed==null){
        // Offline-only identity is deliberately a single release. Manami has
        // no typed sequel graph/adult flags. Never search other extensions or
        // persist a series-wide binding using this incomplete structure.
        final identity=local?.strong==true?local!.identity:null;
        if(identity==null||identity.anilist==null||!const {'TV','ONA'}.contains(identity.type))return;
        final release=OfficialInstallment(id:identity.anilist!,title:identity.title,
          aliases:identity.aliases,format:identity.type,count:identity.episodes,date:identity.year?.toString(),
          finished:identity.status=='FINISHED',relationsKnown:false,prequels:const {},
          sequels:const {},related:const {},malId:identity.mal);
        final graph=OfficialAnimeStructure.build(release,[release]);
        if ((hint != null && !hint.allowsStructure(graph, selected) &&
                (!independentlyBound || release.id != existing)) ||
            !graph.corroborates(selected) || !current()) {
          return;
        }
        if(!_usesUnifiedCatalog){_localCatalogOnly=true;officialStructure.value=graph;return;}
        final origin=_origin(selected,release.id);
        if(origin==null)return;
        _resetCatalog();
        _localCatalogOnly=true;
        officialStructure.value=graph;_catalogSources[origin.key]=origin;
        unawaited(refreshFavorite().catchError((Object _) {}));
        _publishCatalog(localOnly:true);
        return;
      }
      if(!seed.regular){
        if(seed.format=='MOVIE'&&(linked==seed.id||seed.exactTitle(selected.title))) {
          officialStructure.value=OfficialAnimeStructure.build(seed,[seed]);
        }
        return;
      }
      final structure=!_usesUnifiedCatalog&&(JiruHubStorage.getSetting(SettingKey.tmdbKey)??'')==''
        ?OfficialAnimeStructure.build(seed,[seed]):await OfficialSeriesLoader.load(seed,(id)async=>
        OfficialInstallment.decode(await AnimeDiscovery.seriesInstallmentById(id)),
        current:()=>current()&&AnimeDiscovery.metadataEnabled);
      incomplete = incomplete || !structure.complete;
      final listingAgrees = hint == null || hint.allowsStructure(structure, selected);
      if (!current() || !AnimeDiscovery.metadataEnabled ||
          (linked!=seed.id&&(!structure.sourceTitleMatches(seed, selected.title) ||
          (artworkId != null && artworkId != seed.id) ||
          (!listingAgrees && (!independentlyBound || seed.id != existing))))) {
        return;
      }
      final searchConfirmed=listingAgrees&&hint!=null&&(known==null||known==seed.id)&&
        hint.corroborates(seed,selected,structure:structure,candidates:[
          ...candidates(),
          if(raw!=null)raw,
        ])&&
        (hint.rootId==null||!structure.complete||hint.rootId==structure.root.id);
      final corroborated=structure.corroborates(selected)||linked==seed.id||verified==seed.id||searchConfirmed;
      if(!current())return;
      officialStructure.value=structure;
      if(!_usesUnifiedCatalog)return;
      if(corroborated){
        unawaited(refreshFavorite().catchError((Object _) {}));
        unawaited(_startCatalog(structure,selected));
      }else{
        _tryTmdbCatalog();
      }
    } catch (_) {
      // Metadata is optional. Existing source playback remains available.
    } finally {
      if (!_closed && epoch == _structureEpoch) {
        structureLoading.value = false;
        if (incomplete) {
          _structureRetry.schedule(
            attempt: attempt,
            current: () => current() && AnimeDiscovery.metadataEnabled &&
                animeChoices.isEmpty && extension?.nsfw == false,
            retry: () => unawaited(_loadOfficialStructure(attempt: attempt + 1)),
            waiting: (value) => metadataWaiting.value = value,
          );
        }
      }
    }
  }

  void _tryTmdbCatalog(){
    final selected=detail,graph=officialStructure.value,meta=tmdbDetail;
    if(!_usesUnifiedCatalog||selected==null||graph==null||!graph.seed.regular||
        meta==null||_localCatalogOnly||_catalogSources.isNotEmpty||!AnimeDiscovery.metadataEnabled)return;
    final source=_origin(selected,graph.seedId);
    if(source!=null&&UnifiedEpisodeCatalog.build(graph,meta,[source]).playable){
      unawaited(_startCatalog(graph,selected));
    }
  }

  CatalogSourceDetail? _origin(ExtensionDetail selected,int? hint,{bool verifiedRelease=false}){
    final ext=extension;
    return ext==null?null:CatalogSourceDetail(package:package,version:ext.version,name:ext.name,
      url:url,detail:selected,releaseHint:hint,verifiedRelease:verifiedRelease);
  }
  void _resetCatalog(){
    ++_catalogEpoch;
    _catalogCancellation?.cancel('Catalog superseded');
    _catalogCancellation=null;
    _catalogTargetRelease=null;
    _selectionCancellation?.cancel('Catalog superseded');
    _catalogPublishTimer?.cancel();_catalogPublishTimer=null;
    ++_catalogMigrationGeneration;
    _catalogProjections.clear();
    _catalogSources.clear();_catalogHistory.clear();_localCatalogOnly=false;_crosswalks=const {};
    unifiedCatalog.value=null;
    _downloadIndexCatalog=null; _downloadIndex.clear();
    catalogLoading.value=false;
  }
  bool _destinationAvailable(EpisodeDestination d){
    final rt=ExtensionUtils.runtimes[d.source.package];
    return rt!=null&&rt.isAvailable&&rt.extension.type==ExtensionType.bangumi&&
      !rt.extension.nsfw&&rt.extension.version==d.source.version&&SearchSourceAccess.canOpen(d.source.package);
  }
  List<CatalogSourceDetail> get catalogSources=>List.unmodifiable(_catalogSources.values);
  List<EpisodeTimelineBinding> get catalogTimelines {
    final graph=officialStructure.value;
    return graph==null?const []:UnifiedCatalogStore.timelines(graph.root.id);
  }
  List<OfficialEpisodeEquivalence> get catalogEquivalences=>UnifiedCatalogStore.equivalences(officialStructure.value,tmdbDetail);
  void refreshCatalogEquivalences()=>_publishCatalog();
  void _scheduleCatalogPublish(){
    if(_catalogPublishTimer!=null)return;
    final epoch=_catalogEpoch;
    _catalogPublishTimer=Timer(const Duration(milliseconds:80),(){
      _catalogPublishTimer=null;
      if(!_closed&&epoch==_catalogEpoch)_publishCatalog();
    });
  }
  Future<void> _migrateCatalogProgress(UnifiedEpisodeCatalog catalog)async{
    final generation=++_catalogMigrationGeneration;
    bool current()=>!_closed&&generation==_catalogMigrationGeneration&&
      identical(unifiedCatalog.value,catalog)&&_sourceAvailable&&AnimeDiscovery.metadataEnabled;
    try{
      final keys=<CatalogSourceKey>{
        for(final ep in catalog.episodes)
          for(final d in ep.destinations)if(d.timeline==null)d.source.key,
      };
      final histories=await Future.wait([
        for(final key in keys)_catalogHistory.putIfAbsent(key,()async{
          try{return await DatabaseService.getLatestAnimeHistory(key.package,key.url);}
          catch(_){return null;}
        }),
      ]);
      if(current())await EpisodeProgressStore.migrate(catalog,
        histories:histories.whereType<History>(),current:current);
    }catch(_){}
  }
  void _publishCatalog({bool localOnly=false}){
    _catalogPublishTimer?.cancel();_catalogPublishTimer=null;
    localOnly=localOnly||_localCatalogOnly;
    final structure=officialStructure.value;
    if(structure==null||!_sourceAvailable||(!localOnly&&!AnimeDiscovery.metadataEnabled))return;
    final catalog=UnifiedEpisodeCatalog.build(structure,localOnly?null:tmdbDetail,_catalogSources.values,
      equivalences:localOnly?const []:catalogEquivalences,crosswalks:localOnly?const {}:_crosswalks,
      timelines:localOnly?const []:catalogTimelines,projectionCache:_catalogProjections);
    unifiedCatalog.value=catalog;
    if(catalog.playable&&!localOnly)unawaited(_migrateCatalogProgress(catalog));
  }
  Future<void> _startCatalog(OfficialAnimeStructure structure,ExtensionDetail selected)async{
    if(!_usesUnifiedCatalog)return;
    _resetCatalog();
    final origin=_origin(selected,structure.seedId,verifiedRelease:true);
    if(origin==null)return;
    _catalogSources[origin.key]=origin;
    _publishCatalog();
    unawaited(_refreshCrosswalks());
    await _discoverCatalog(structure,origin);
  }

  Future<void> findSeasonSources(int releaseId) async {
    final catalog = unifiedCatalog.value;
    final origin = _catalogSources[(package: package, url: url)];
    if (catalog == null || origin == null || _localCatalogOnly ||
        !_sourceAvailable || !AnimeDiscovery.metadataEnabled ||
        !catalog.structure.releases.any((release) => release.id == releaseId)) return;
    if (catalog.episodes.any((episode) => episode.key.releaseId == releaseId &&
        episode.destinations.any(_destinationAvailable))) return;
    if (_catalogTargetRelease == releaseId && _catalogCancellation?.cancelled == false) return;
    await _discoverCatalog(catalog.structure, origin, releaseId: releaseId);
  }

  Future<void> _discoverCatalog(OfficialAnimeStructure structure,CatalogSourceDetail origin,
      {int? releaseId})async{
    if(!_usesUnifiedCatalog)return;
    _catalogCancellation?.cancel('Catalog search superseded');
    final token=DiscoverCancellation();
    _catalogCancellation=token;
    _catalogTargetRelease=releaseId;
    final epoch=_catalogEpoch;
    final selected=origin.detail;
    bool current()=>!_closed&&_sourceAvailable&&AnimeDiscovery.metadataEnabled&&
      epoch==_catalogEpoch&&identical(_catalogCancellation,token)&&
      identical(officialStructure.value,structure)&&identical(detail,selected);
    catalogLoading.value=true;
    try{
      if(!current())return;
      final hint=searchCatalogHint;
      final candidates=hint!=null&&hint.applies(extension,url,selected,
        knownIds:[int.tryParse(aniListID.value),UnifiedCatalogStore.releaseFor(package,url)])&&
        hint.confirms(structure.seed,selected)&&
        (hint.rootId==null||!structure.complete||hint.rootId==structure.root.id)
        ?hint.alternatives:const <SearchCatalogHint>[];
      await UnifiedSourceDiscovery.discover(structure,origin:origin,cancellation:token,current:current,
        releaseId:releaseId,searchCandidates:candidates,onFound:(source){
          if(!current())return;
          _catalogSources[source.key]=source;
          _scheduleCatalogPublish();
        });
    }catch(_){}finally{
      if(current()){
        if(_catalogPublishTimer!=null)_publishCatalog();
        catalogLoading.value=false;
        final catalog=unifiedCatalog.value;
        if(catalog!=null&&catalog.playable)try{
          await UnifiedCatalogStore.remember(catalog);
          if(current())await refreshFavorite();
        }catch(_){}
      }
      if(identical(_catalogCancellation,token)){
        _catalogCancellation=null;
        _catalogTargetRelease=null;
      }
    }
  }

  UnifiedEpisodeCatalog? _downloadIndexCatalog;
  final _downloadIndex = <(String,String,int,int,String),
    List<({CanonicalEpisode episode, EpisodeDestination destination})>>{};

  void _ensureDownloadIndex(UnifiedEpisodeCatalog catalog) {
    if (identical(_downloadIndexCatalog, catalog)) return;
    _downloadIndexCatalog = catalog;
    _downloadIndex.clear();
    for (final e in catalog.episodes) {
      for (final d in e.destinations) {
        if (d.timeline != null) continue;
        final key = (d.source.package, d.source.url, d.group, d.index, d.episode.url);
        _downloadIndex.putIfAbsent(key, () => []).add((episode:e,destination:d));
      }
    }
  }

  final _downloadUrlCounts = Expando<Map<String,int>>();

  List<List<Object?>> _sourceDownloadIds(String source, String series, int group,
      int index, ExtensionEpisodeGroup g, ExtensionEpisode ep) {
    final legacy = <Object?>['source',source,series,group,g.title,index,ep.url];
    // Reordering a list should not duplicate a uniquely identified episode.
    final counts = _downloadUrlCounts[g] ??= <String,int>{};
    if (counts.isEmpty) {
      for (final row in g.urls) { counts[row.url]=(counts[row.url]??0)+1; }
    }
    final stable = <Object?>['source-v2',source,series,group,g.title,ep.url,
      if(counts[ep.url]!=1)index];
    return [stable,legacy];
  }

  /// Construct stable requests without resolving streams or retaining a screen.
  EpisodeDownloadRequest? originalDownloadRequest(int group, int index) {
    final selected = detail, rt = runtime.value;
    final groups = selected?.episodes;
    if (!_sourceAvailable || type != ExtensionType.bangumi || selected == null ||
        rt == null || groups == null || group < 0 || group >= groups.length ||
        index < 0 || index >= groups[group].urls.length) return null;
    final g = groups[group], ep = g.urls[index];
    final catalog = unifiedCatalog.value;
    if (catalog != null) {
      _ensureDownloadIndex(catalog);
      final matches = _downloadIndex[(package,url,group,index,ep.url)];
      if (matches?.length == 1 && _destinationAvailable(matches!.single.destination)) {
        final match = matches.single;
        final preference = UnifiedCatalogStore.preference(catalog.structure.root.id);
        final origin = match.destination;
        final alternatives = !_localCatalogOnly && AnimeDiscovery.metadataEnabled &&
          preference.mode != SourceMode.manual
          ? SourceSelection.rank(match.episode.destinations.where((d) =>
              d.timeline == null && !identical(d,origin) &&
              _destinationAvailable(d) && compatibleRecoveryAudio(origin,d)),
              SourcePreference(mode:preference.mode, package:preference.package),
              (d)=>UnifiedCatalogStore.observation(d.source.package,d.source.version),
              origin:package)
          : <EpisodeDestination>[];
        return _downloadRequest(match.episode, [origin,...alternatives], preference);
      }
    }
    final ids = _sourceDownloadIds(package,url,group,index,g,ep);
    return EpisodeDownloadRequest(
      allowPresence: !rt.extension.nsfw,
      identity: ids.first, aliasIdentities: ids.skip(1),
      medalId: episodeStamp(package:package, detail:url, group:group, locator:ep.url),
      seriesIdentity: ['source-series',package,url],
      title: selected.title, group: g.title, episode: ep.name,
      candidates: [DownloadCandidate(package, rt.extension.version, ep.url,
        stableLocator: ep.downloadLocatorStable)]);
  }

  EpisodeDownloadRequest? unifiedDownloadRequest(CanonicalEpisode episode,
      SourcePreference preference) {
    final catalog = unifiedCatalog.value;
    if (catalog == null || !_sourceAvailable ||
        (!AnimeDiscovery.metadataEnabled && !_localCatalogOnly)) return null;
    final current = catalog.episodeFor(episode.key);
    if (current == null) return null;
    _ensureDownloadIndex(catalog);
    // A segmented destination is not a complete downloadable episode.
    // Pick the best whole-episode destination satisfying the chosen filters.
    final ranked = SourceSelection.rank(current.destinations.where((d) =>
      d.timeline == null && _destinationAvailable(d) && (!_localCatalogOnly ||
        (d.source.package == package && d.source.url == url))),
      preference, (d) => UnifiedCatalogStore.observation(d.source.package, d.source.version),
      origin: package);
    if (ranked.isEmpty) return null;
    return _downloadRequest(current, ranked, preference);
  }

  EpisodeDownloadRequest _downloadRequest(CanonicalEpisode episode,
      List<EpisodeDestination> ranked, SourcePreference preference) {
    final first = ranked.first;
    final unknown = first.audio==CatalogAudio.unknown || first.edition==EpisodeEdition.unknown;
    final compatible = ranked.where((d) => d.timeline == null &&
      (identical(d, first) || compatibleRecoveryAudio(first, d))).take(12).toList();
    List<Object?> previousId(EpisodeDestination d) =>
      ['canonical',episode.key.releaseId,episode.key.number,d.audio.name,d.audioLabel,d.edition.name,
        if (d.audio==CatalogAudio.unknown || d.edition==EpisodeEdition.unknown)
          [d.source.package,d.source.url,d.group,d.index]];
    final aliases = <List<Object?>>[];
    for (final d in compatible) {
      aliases.add(previousId(d));
      final matches = _downloadIndex[(d.source.package,d.source.url,d.group,d.index,d.episode.url)];
      if (matches?.length == 1 && matches!.single.episode.key == episode.key) {
        aliases.addAll(_sourceDownloadIds(d.source.package,d.source.url,d.group,d.index,d.episodeGroup,d.episode));
      }
    }
    return EpisodeDownloadRequest(
      allowPresence: compatible.every((d)=>ExtensionUtils.runtimes[d.source.package]?.extension.nsfw==false),
      identity: ['canonical-v2',episode.key.releaseId,episode.key.number,first.audio.name,
        if(first.audio==CatalogAudio.other||first.audio==CatalogAudio.unknown)first.audioLabel.trim().toLowerCase(),
        first.edition.name,if(unknown)[first.source.package,first.source.url,first.group,first.episode.url]],
      canonical:true, aliasIdentities:aliases,
      finishedRelease: FinishedRelease.fromCatalog(episode.release.id, episode.release.count,
        finished:episode.release.finished),
      medalId: episodeStamp(package:first.source.package, detail:first.source.url,
        group:first.group, locator:first.episode.url, canonical:episode.key),
      seriesIdentity:['canonical-series',unifiedCatalog.value?.structure.root.id??episode.release.id],
      title: unifiedCatalog.value?.structure.root.title ?? episode.release.title,
      group: [episode.release.title,first.audioLabel,
        if(first.edition!=EpisodeEdition.unknown)first.edition.name].join(' · '),
      episode: episode.displayNumber, lowData: preference.mode==SourceMode.data,
      candidates: [for(final d in compatible)
        DownloadCandidate(d.source.package,d.source.version,d.episode.url,
          stableLocator:d.episode.downloadLocatorStable)]);
  }

  Future<void> playUnified(BuildContext context,CanonicalEpisode episode,SourcePreference preference,
      {EpisodeDestination? resumeDestination})async{
    if (Platform.isAndroid && !isTvEdition && preference.mode == SourceMode.auto) {
      preference = SourcePreference(mode: SourceMode.quality, package: preference.package,
          audio: preference.audio, edition: preference.edition, recover: preference.recover);
    }
    if(_catalogPublishTimer!=null)_publishCatalog();
    final catalog=unifiedCatalog.value;
    if(catalog==null||!_sourceAvailable||(!AnimeDiscovery.metadataEnabled&&!_localCatalogOnly))return;
    final currentEpisode=catalog.episodeFor(episode.key);
    if(currentEpisode==null)return;
    bool selectedDestination(EpisodeDestination destination) => resumeDestination == null ||
        destination.source.key == resumeDestination.source.key &&
        destination.source.version == resumeDestination.source.version &&
        destination.group == resumeDestination.group && destination.index == resumeDestination.index &&
        destination.episode.url == resumeDestination.episode.url &&
        destination.timeline?.scope == resumeDestination.timeline?.scope;
    if(_localCatalogOnly){
      // Offline identification does not grant permission to query another
      // extension or metadata service. Resolve only the already-open source.
      final target=currentEpisode.destinations.where((d)=>d.source.package==package&&
        d.source.url==url&&_destinationAvailable(d)&&SourceSelection.matches(d,preference)&&
        selectedDestination(d)).firstOrNull;
      if(target!=null)await goWatch(context,target.episodeGroup.urls,target.index,target.group,
        destination:target,canonicalKeys:catalog.playlistKeys(target),canonicalEditions:catalog.playlistEditions(target),sourceMode:preference.mode,releaseId:currentEpisode.release.id);
      else if(context.mounted)showPlatformSnackbar(context:context,content:'detail.catalog-unavailable'.i18n);
      return;
    }
    final candidates=currentEpisode.destinations.where((d)=>_destinationAvailable(d)&&
        selectedDestination(d)).toList();
    final coverage=SourceSelection.coverageFor(catalog,preference,available:_destinationAvailable);
    final ranked=SourceSelection.rank(candidates,preference,
      (d)=>UnifiedCatalogStore.observation(d.source.package,d.source.version),coverage:coverage,origin:package);
    if(ranked.isEmpty){
      if(context.mounted)showPlatformSnackbar(context:context,content:'detail.catalog-unavailable'.i18n);
      return;
    }
    // Keep collecting matching sources while the episode is on screen.
    final token=DiscoverCancellation();
    _selectionCancellation?.cancel('New playback selection');
    _selectionCancellation=token;
    final route = ModalRoute.of(context);
    bool active()=>!_closed&&context.mounted&&route?.isCurrent!=false&&
      _sourceAvailable&&AnimeDiscovery.metadataEnabled&&
      identical(_selectionCancellation,token)&&!token.cancelled;
    var selected=currentEpisode;
    var options=ranked;
    EpisodeDestination? previous;
    final excluded=<String>{};
    for(var attempt=0;attempt<3&&active()&&options.isNotEmpty;attempt++){
      final choice=await UnifiedPlaybackSelection.prepare(options,preference,token,active:active,
          coverage:coverage,builtIn:JiruHubStorage.getSetting(SettingKey.videoPlayer).toString()=='built-in');
      if(!active())return;
      if (choice == null) {
        // A failed preflight must not strand the viewer on the detail page.
        // The episode page provides retry, manual selection and local recovery.
        final fallback = options.where((d) => d.timeline == null && _destinationAvailable(d)).firstOrNull;
        if (attempt == 0 && fallback != null &&
            JiruHubStorage.getSetting(SettingKey.videoPlayer).toString() == 'built-in') {
          await goWatch(context,fallback.episodeGroup.urls,fallback.index,fallback.group,
            destination:fallback,canonicalKeys:catalog.playlistKeys(fallback),
            canonicalEditions:catalog.playlistEditions(fallback),sourceMode:preference.mode,
            releaseId:selected.release.id,sourcePreference:preference);
          return;
        }
        break;
      }
      if(!_destinationAvailable(choice.destination))break;
      final target=choice.destination;
      // Only an explicitly permitted, independently verified audio edition
      // can recover across extensions. Never guess across unknown languages.
      final recoverable=<CanonicalEpisodeKey>{};
      if(preference.canRecover&&attempt<2&&target.audio!=CatalogAudio.unknown){
        for(final ep in catalog.episodes){
          final original=ep.destinations.where((d)=>d.source.key==target.source.key&&d.group==target.group).firstOrNull;
          if(original==null)continue;
          if(ep.destinations.any((d)=>d.source.package!=target.source.package&&
            !excluded.contains(d.source.package)&&_destinationAvailable(d)&&compatibleRecoveryAudio(original,d))){
            recoverable.add(ep.key);
          }
        }
      }
      final outcome=target.timeline!=null
        ?await _playTimeline(context,target,choice,preference.mode,active:active,
          recoverableKeys:recoverable)
        :await goWatch(context,target.episodeGroup.urls,target.index,target.group,destination:target,
          canonicalKeys:catalog.playlistKeys(target),canonicalEditions:catalog.playlistEditions(target),
          prepared:choice.watch,preparedManifest:choice.manifest,extractionMs:choice.extractionMs,
          sourceMode:preference.mode,releaseId:selected.release.id,sourcePreference:preference);
      if(outcome == null ||!active()||!recoverable.contains(outcome.key))return;
      // Pop completion is NOT native disposal completion.
      try{await outcome.released.timeout(const Duration(seconds:15));}catch(_){break;}
      if(!active())return;
      excluded.add(target.source.package);
      previous=target;
      final next=catalog.episodeFor(outcome.key);
      if(next==null)break;
      selected=next;
      options=SourceSelection.rank(next.destinations.where((d)=>!excluded.contains(d.source.package)&&
        _destinationAvailable(d)&&compatibleRecoveryAudio(previous!,d)),preference,
        (d)=>UnifiedCatalogStore.observation(d.source.package,d.source.version),coverage:coverage,origin:package);
    }
    if(active())showPlatformSnackbar(context:context,content:'detail.catalog-unavailable'.i18n,
      severity:fluent.InfoBarSeverity.error);
  }

  Future<CatalogPlaybackRecovery?> _playTimeline(BuildContext context,EpisodeDestination target,
      PreparedEpisode prepared,SourceMode sourceMode,{required bool Function() active,
      required Set<CanonicalEpisodeKey> recoverableKeys})async{
    final binding=target.timeline!;
    if(!binding.validatesDetail(target.source.detail)||!active())return null;
    final shared=EpisodeProgressStore.canonical(binding.key);
    final resume=EpisodeProgressStore.compatibleResume(shared,binding.canonicalDuration,
      edition:binding.edition,scope:binding.scope,exactDuration:true)??0;
    for(var part=binding.segmentIndex(resume);part<binding.segments.length&&active();part++){
      final segment=binding.segments[part];
      final groups=target.source.detail.episodes!;
      final window=EpisodePlaybackWindow(binding,part,resume:resume);
      final partTarget=EpisodeDestination(target.source,segment.group,segment.index,timeline:binding);
      if(!context.mounted||!_destinationAvailable(partTarget))return null;
      final result=await goWatch(context,groups[segment.group].urls,segment.index,segment.group,
        destination:partTarget,prepared:part==0?prepared.watch:null,
        preparedManifest:part==0?prepared.manifest:null,extractionMs:part==0?prepared.extractionMs:0,sourceMode:sourceMode,
        canonicalKeys:{segment.index:binding.key},canonicalEditions:{segment.index:binding.edition},
        releaseId:binding.key.releaseId,recoverableKeys:recoverableKeys.contains(binding.key)?{binding.key}:{},
        playbackWindow:window);
      if(result == null ||!active()||result.key!=binding.key)return null;
      if(!result.segmentCompleted)return result;
      // The next fragment cannot start until native player teardown finishes.
      try{await result.released.timeout(const Duration(seconds:15));}catch(_){return null;}
      if(window.last)return null;
    }
    return null;
  }

  Future<void> getTMDBDetail(int epoch) async {
    final selected=detail;
    final stored = await DatabaseService.getTMDBDetail(_tmdbID);
    if (!_sourceAvailable || epoch!=_tmdbEpoch || !identical(selected,detail)) return;
    // A late empty database read must not erase enrichment already supplied
    // by the verified release graph while this request was pending.
    if(stored!=null){tmdbDetail=stored;_tryTmdbCatalog();}
    if (selected == null) return;
    if (tmdbDetail == null) {
      if(type!=ExtensionType.bangumi)await getRemoteTMDBDetail(requestEpoch:epoch);
      return;
    }
    await getRemoteTMDBDetail(id: tmdbDetail!.id, mediaType: tmdbDetail!.mediaType,requestEpoch:epoch);
  }

  Future<void> getRemoteTMDBDetail({int? id, String? mediaType,int? requestEpoch}) async {
    final selected = detail;
    if (selected == null || !_sourceAvailable) return;
    final epoch=requestEpoch??++_tmdbEpoch;
    bool current()=>_sourceAvailable&&epoch==_tmdbEpoch&&identical(detail,selected);
    if(!current())return;
    final graph=officialStructure.value;
    final root=graph?.root;
    int? mapped;
    if(id==null&&root!=null&&AnimeDiscovery.metadataEnabled){
      final cross=await DetailCrosswalk.lookup(root);
      final anidb=root.anidbId??cross?.anidb;
      final xml=anidb!=null&&root.regular?await AnimeListsStore.lookup(anidb):null;
      mapped=xml?.tmdbId??cross?.tmdb;
    }
    if(!current())return;
    final remote = id != null && mediaType != null
        ? await TmdbApi.getDetail(id, mediaType)
        : type == ExtensionType.bangumi
          ? await TmdbApi.getAnimeSeriesDetail(root?.title??selected.title,
              aliases:root?.aliases??selected.altTitles,date:root?.date??selected.premiere,
              format:root?.format??selected.format,count:root?.count??selected.episodeCount,
              current:current,mappedId:mapped,onConflict:(rows){if(current())tmdbChoices.assignAll(rows);})
          : await TmdbApi.getDetailBySearch(selected.title);
    if (remote == null || !current()) return;
    if(id==null&&tmdbDetail!=null)return;
    tmdbChoices.clear();
    tmdbDetail = remote;
    _tryTmdbCatalog();
    final storedId = await DatabaseService.putTMDBDetail(remote.id, remote, remote.mediaType);
    if (!current()) return;
    _tmdbID = storedId;
    await DatabaseService.putJiruHubDetail(package, url, selected,
      tmdbID: _tmdbID, anilistID: aniListID.value, preserveAniListLink: true);
  }

  Future<void> saveAniListIds() async {
    final requested = aniListID.value;
    ++_tmdbEpoch;
    _nextStructureEpoch();
    await DatabaseService.putJiruHubDetail(
      package,
      url,
      detail!,
      tmdbID:_tmdbID,
      anilistID: aniListID.value,
    );
    if (!_sourceAvailable || requested != aniListID.value) return;
    officialStructure.value=null;
    _resetCatalog();
    unawaited(_refreshMetadata());
    final id = int.tryParse(requested);
    if (type == ExtensionType.bangumi && id != null && id > 0 &&
        AniListLibrarySync.connected &&
        await DatabaseService.isFavorite(package: package, url: url) &&
        _sourceAvailable && requested == aniListID.value) {
      unawaited(_syncAniListFavorite(id));
    }
    await refreshFavorite();
  }

  String get _languageKey => 'reader.language.$package';
  final readingBusy = false.obs;
  final readingFailed = false.obs;

  Future<void> selectReaderGroup(int index, {bool remember = true}) async {
    final groups = detail?.episodes;
    if (!_sourceAvailable || readingBusy.value || groups == null ||
        index < 0 || index >= groups.length || type == ExtensionType.bangumi) return;
    final group = groups[index];
    selectEpGroup.value = index;
    readingFailed.value = false;
    if (group.edition == 'reader-language' && group.urls.isEmpty) {
      readingBusy.value = true;
      try {
        final rows = await runtime.value!.readerChapters(url, group.title);
        if (!_sourceAvailable || !identical(groups, detail?.episodes)) return;
        group.urls.addAll(rows);
      } catch (_) {
        readingFailed.value = true;
        return;
      } finally {
        readingBusy.value = false;
      }
    }
    if (remember && languageGroup(group)) {
      try {
        await JiruHubStorage.setSetting(_languageKey, languageCode(group.title));
      } catch (_) {}
    }
  }

  Future<void> getHistory({Future<History?>? pending}) async {
    final history_ = await (pending??DatabaseService.getHistoryByPackageAndUrl(
      package,
      url,
    ));
    if(!_sourceAvailable)return;
    if (history_ != null) {
      // 并且剧集的数量大于历史记录的剧集列表数量 防止历史记录超出剧集列表数量
      final groups = detail?.episodes;
      if (groups != null && history_.episodeGroupId >= 0 &&
          history_.episodeGroupId < groups.length && history_.episodeId >= 0 &&
          (history_.episodeId < groups[history_.episodeGroupId].urls.length ||
            searchCatalogHint?.readerPlan?.primary.group==history_.episodeGroupId) &&
          !_closed) {
        history.value = history_;
        selectEpGroup.value = history_.episodeGroupId;
        return;
      }
    }
    if (!_closed) {
      history.value = null;
      final groups = detail?.episodes;
      final selected = selectEpGroup.value;
      if (groups == null || groups.isEmpty) {
        selectEpGroup.value = 0;
      } else if (selected < 0 || selected >= groups.length ||
          (type == ExtensionType.bangumi && groups[selected].urls.isEmpty)) {
        final first = groups.indexWhere((group) => group.urls.isNotEmpty);
        selectEpGroup.value = first < 0 ? 0 : first;
      }
    }
  }

  int? _selectedRelease;
  bool _releaseReported = false;
  int? get _originId {
    if (type != ExtensionType.bangumi) return null;
    final manual = int.tryParse(aniListID.value);
    if (manual != null && manual > 0) return manual;
    return officialStructure.value?.seedId ??
        UnifiedCatalogStore.releaseFor(package, url);
  }

  /// A special or ambiguous split can have no verified ID even if the
  /// original source is linked. Never apply that selection to the seed.
  bool get releaseNeedsConfirmation {
    if (!_releaseReported || type != ExtensionType.bangumi) return false;
    final selected = _selectedRelease;
    final graph = officialStructure.value;
    if (selected == null) {
      return graph != null || (int.tryParse(aniListID.value) ?? 0) > 0;
    }
    if (selected == _originId) return false;
    return graph == null || graph.seedId != _originId ||
        !graph.releases.any((row) => row.id == selected);
  }

  /// Keep the source URL's manual link separate from the visible installment.
  int? get libraryAniListId =>
      releaseNeedsConfirmation ? null : _selectedRelease ?? _originId;

  String get trackingMediaId => type == ExtensionType.bangumi
      ? libraryAniListId?.toString() ?? '' : aniListID.value;

  Future<void> selectRelease(int? id) async {
    if (_closed || type != ExtensionType.bangumi) return;
    final previous = (libraryAniListId, releaseNeedsConfirmation);
    _releaseReported = true;
    _selectedRelease = id;
    if (previous == (libraryAniListId, releaseNeedsConfirmation)) return;
    isFavorite.value = false;
    await refreshFavorite();
  }

  bool _matchesRelease(Favorite row, int? id, int? linked) {
    final original = row.package == package && row.url == url;
    if (type != ExtensionType.bangumi) return original;
    if (linked != null) return linked == id;
    if (original) return id == _originId;
    return id != null && UnifiedCatalogStore.releaseFor(row.package, row.url) == id;
  }

  Future<List<Favorite>> _releaseFavorites(int? id) async {
    final rows = await DatabaseService.getFavoritesByType(type: type);
    final releases = await FavoriteReleases.load(rows);
    return rows.where((row) =>
        _matchesRelease(row, id, releases.links[FavoriteReleases.key(row)]))
        .toList(growable: false);
  }

  Future<CatalogSourceKey?> _favoriteDestination(int? id) async {
    if (id == null || id == _originId) return (package: package, url: url);
    final catalog = unifiedCatalog.value;
    if (catalog != null && catalog.structure.complete) {
      // The newly discovered season may not have finished saving yet.
      await UnifiedCatalogStore.remember(catalog);
    }
    for (final key in UnifiedCatalogStore.sourcesForRelease(id)) {
      if ((key.package == package && key.url == url) ||
          !SearchSourceAccess.canOpen(key.package, requireAvailable: true)) {
        continue;
      }
      final manual = await DatabaseService.linkedAniListId(key.package, key.url);
      if (manual == null || manual == id) return key;
    }
    return null;
  }

  int _favoriteRevision = 0;
  Future<void> refreshFavorite() async {
    final revision = ++_favoriteRevision;
    if (releaseNeedsConfirmation) {
      isFavorite.value = false;
      return;
    }
    final id = libraryAniListId;
    final local = (id == _originId &&
        await DatabaseService.isFavorite(package: package, url: url)) ||
        (id != null && (await _releaseFavorites(id)).isNotEmpty);
    if (!_closed && revision == _favoriteRevision && libraryAniListId == id) {
      isFavorite.value = AniListLibrarySync.shared.isSaved(id, locally: local);
    }
  }

  Future<void> toggleFavorite() async {
    final selected = detail;
    if (selected == null || !_sourceAvailable || releaseNeedsConfirmation) return;
    final id = libraryAniListId;
    final token = AniListProvider.anilistToken;
    final owner = AniListProvider.userid;
    bool sameAccount() => token == AniListProvider.anilistToken && owner == AniListProvider.userid;
    bool current() => _sourceAvailable && identical(selected, detail) &&
        !releaseNeedsConfirmation && libraryAniListId == id && sameAccount();
    final sync = AniListLibrarySync.shared;
    final bool added;
    try {
      final grouped = await _releaseFavorites(id);
      if (!current()) return;
      added = !sync.isSaved(id, locally: grouped.isNotEmpty);
      if (added && grouped.isEmpty) {
        final target = await _favoriteDestination(id);
        if (!current()) return;
        if (target == null && token.isEmpty) {
          showPlatformSnackbar(context: currentContext,
              content: 'home.saved-season-unavailable'.i18n);
          return;
        }
        if (target != null) {
          final release = id == _originId ? null : officialStructure.value
              ?.releases.where((row) => row.id == id).firstOrNull;
          await DatabaseService.addFavorite(
            package: target.package, url: target.url,
            cover: release == null ? selected.cover : release.cover,
            name: release?.title ?? selected.title,
          );
        }
      } else if (!added && grouped.isNotEmpty) {
        final removed = await DatabaseService.removeFavorites(
          grouped,
          matches: (row, link) => current() && _matchesRelease(row, id, link),
        );
        if (!removed) {
          if (!_closed) await refreshFavorite();
          return;
        }
      }
    } catch (e) {
      showPlatformSnackbar(
        context: currentContext,
        content: e.toString().split('\n')[0],
        severity: fluent.InfoBarSeverity.error,
      );
      rethrow;
    }
    if (id != null && token.isNotEmpty && sameAccount()) {
      if (current()) {
        ++_favoriteRevision;
        isFavorite.value = added;
      }
      unawaited(_syncAniListFavorite(id, saved: added));
    } else {
      await refreshFavorite();
      if (added && type == ExtensionType.bangumi &&
          AniListLibrarySync.connected && id == null && !_closed) {
        showPlatformSnackbar(context: currentContext, content: 'anilist.link-favorite'.i18n);
      }
    }
    if (Get.isRegistered<HomePageController>()) {
      Get.find<HomePageController>().onRefresh();
    }
  }

  Future<void> _syncAniListFavorite(int id, {bool? saved}) async {
    try {
      final sync = AniListLibrarySync.shared;
      if (saved == null) {
        await sync.syncLocalFavorites([id]);
      } else {
        await sync.setSaved(id, saved);
      }
    } catch (_) {
      if (!_closed && AniListLibrarySync.connected) {
        showPlatformSnackbar(context: currentContext, content: 'anilist.sync-error'.i18n,
          severity: fluent.InfoBarSeverity.warning);
      }
    } finally {
      if (!_closed) await refreshFavorite().catchError((Object _) {});
    }
  }

  Future<CatalogPlaybackRecovery?> goWatch(
    BuildContext context,
    List<ExtensionEpisode> urls,
    int index,
    int selectEpGroup, {
    EpisodeDestination? destination,
    Map<int,CanonicalEpisodeKey> canonicalKeys=const {},
    Map<int,EpisodeEdition> canonicalEditions=const {},
    EpisodePlaybackWindow? playbackWindow,
    ExtensionBangumiWatch? prepared,
    HlsSourceManifest? preparedManifest,
    int extractionMs=0,SourceMode sourceMode=SourceMode.auto,
    int? releaseId,
    SourcePreference? sourcePreference,
    Set<CanonicalEpisodeKey> recoverableKeys=const {},
  }) async {
    if (!context.mounted || index < 0 || index >= urls.length ||
        detail == null || _closed) {
      return null;
    }
    final route = ModalRoute.of(context);
    bool current() => context.mounted && route?.isCurrent != false && !_closed;
    if (!current()) return null;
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
      return null;
    }

    final targetPackage=destination?.source.package??package;
    final targetUrl=destination?.source.url??url;
    final targetDetail=destination?.source.detail??detail!;
    final targetRuntime=ExtensionUtils.runtimes[targetPackage];
    bool targetAvailable()=>_sourceAvailable&&targetRuntime!=null&&
      identical(ExtensionUtils.runtimes[targetPackage],targetRuntime)&&
      SearchSourceAccess.canOpen(targetPackage)&&(destination==null||_destinationAvailable(destination));
    if (!targetAvailable()) return null;
    if (type == ExtensionType.bangumi) {
      final player = isTvEdition ? 'built-in' : JiruHubStorage.getSetting(SettingKey.videoPlayer).toString();
      final external = player != 'built-in' && playbackWindow == null &&
          !DesktopRoom.shared.session.active;
      // Resolve before asking the extension for a stream or showing “Launching”.
      // A missing external player must not change the stored preference.
      final executable = external && DesktopPlayers.supported
          ? await DesktopPlayers.executable(player)
          : null;
      if (!targetAvailable() || !current()) return null;
      if (external && !DesktopRoom.shared.session.active &&
          (!DesktopPlayers.supported || executable != null)) {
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
          watchData = prepared??(await targetRuntime!.watch(urls[index].url) as ExtensionBangumiWatch);
        } catch (e) {
          if (!current() || !targetAvailable()) return null;
          showPlatformSnackbar(
            context: currentContext,
            content: e.toString().split('\n')[0],
            severity: fluent.InfoBarSeverity.error,
          );
          return null;
        }
        try {
          if (!targetAvailable() || !current()) return null;
          if (EpisodePlaybackOptions.alternateMp4(watchData.url)) {
            throw StateError(FlutterI18n.translate(currentContext, 'video.internal-only'));
          }
          final delivery = EpisodePlaybackOptions.delivery(watchData);
          if (delivery == EpisodeDelivery.unavailable || delivery == EpisodeDelivery.alternatives) {
            throw StateError('La fuente no entregó un enlace para el reproductor externo.');
          }
          if (delivery == EpisodeDelivery.browser) {
            if (Platform.isAndroid) throw StateError('Try native mirrors first');
            if (!await ExternalBrowserService.openWeb(watchData.url) &&
                current()) {
              showPlatformSnackbar(
                context: currentContext,
                content: 'No se pudo abrir el episodio en el navegador.',
                severity: fluent.InfoBarSeverity.error,
              );
            }
            return null;
          }
          if (GetPlatform.isMobile) {
            await launchMobileExternalPlayer(watchData.url, player);
            return null;
          }
          await launchDesktopExternalPlayer(watchData.url, player,
              watchData.headers ?? {}, watchData.subtitles ?? [],
              executable: executable);
          return null;
        } catch (_) {
          if (!current() || !targetAvailable()) return null;
          prepared ??= watchData;
          showPlatformSnackbar(
            context: currentContext,
            content: Localizations.localeOf(context).languageCode == 'es'
                ? 'No se pudo abrir el reproductor externo. Se usará el incorporado.'
                : 'Could not open the external player. Using the built-in player.',
          );
        }
      }
    }

    if (!targetAvailable() || !current()) return null;
    if(playbackWindow!=null&&JiruHubStorage.getSetting(SettingKey.videoPlayer).toString()!='built-in'){
      showPlatformSnackbar(context:context,content:Localizations.localeOf(context).languageCode=='es'
        ?'Los intervalos verificados requieren el reproductor integrado.':'Reviewed intervals require the built-in player.');
    }
    final result=await Navigator.of(context, rootNavigator: true).push<CatalogPlaybackRecovery>(
      PageRouteBuilder<CatalogPlaybackRecovery>(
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
            child: EpisodeSourceHost(builder: (change,replace) {
              final switched = change?.playback.target;
              final source = switched?.source ?? destination?.source ?? _origin(targetDetail,_originId);
              final selectedPackage = source?.package ?? targetPackage;
              final selectedUrl = source?.url ?? targetUrl;
              final selectedDetail = source?.detail ?? targetDetail;
              final rows = switched?.episodeGroup.urls ?? urls;
              final group = switched?.group ?? selectEpGroup;
              final start = switched?.index ?? index;
              final catalog = unifiedCatalog.value;
              final mapped = switched != null && catalog != null &&
                  catalog.episodes.any((ep) => ep.destinations.any((d) =>
                      d.timeline == null && identical(d.source,switched.source) && d.group==group && d.index==start));
              final keys = switched == null ? canonicalKeys : mapped
                  ? catalog.playlistKeys(switched) : const <int,CanonicalEpisodeKey>{};
              final editions = switched == null ? canonicalEditions : mapped
                  ? catalog.playlistEditions(switched) : const <int,EpisodeEdition>{};
              final bound = keys[start]?.releaseId ?? releaseId ?? _originId;
              CanonicalEpisodeKey? keyAt(int i) {
                if (keys.isNotEmpty) return keys[i];
                final latest = unifiedCatalog.value;
                if (_closed || latest == null || i < 0 || i >= rows.length) return null;
                _ensureDownloadIndex(latest);
                final matches = _downloadIndex[(selectedPackage,selectedUrl,group,i,rows[i].url)];
                return matches?.length == 1 ? matches!.single.episode.key : null;
              }
              final groups = selectedDetail.episodes;
              final sources = source == null || playbackWindow != null || type != ExtensionType.bangumi ||
                  _localCatalogOnly || ExtensionUtils.runtimes[selectedPackage]?.extension.nsfw != false
                ? null : EpisodeSources(
                    source:source,group:group,keyAt:keyAt,previous:change,replace:replace,
                    preference:sourcePreference ?? UnifiedCatalogStore.preferenceForRelease(bound),
                    catalog:() => _closed ? null : unifiedCatalog.value,
                    online:() => _sourceAvailable && !_localCatalogOnly,
                  );
              return WatchPage(
                episodeContext: EpisodeContext(
                  detail:selectedDetail,episodes:rows,group:group,sources:sources,
                  metadata:_watchMetadata(selectedDetail,group,rows,keys),
                  structure:catalog?.structure ?? officialStructure.value,
                  latestStructure:() => _closed ? null : officialStructure.value,
                  structureUpdates:officialStructure.stream,latestKey:keyAt,
                  catalogUpdates:unifiedCatalog.stream,boundId:bound,keys:keys,
                  tags:searchCatalogHint?.item.tags ?? const [],
                  hideSpoilers:JiruHubStorage.getSetting(SettingKey.detailSpoilers)==true,
                ),
                discordEpisodeFor:(i) => DiscordEpisode.online(
                  title:selectedDetail.title,cover:selectedDetail.cover,source:rows[i],
                  group:groups != null && group >= 0 && group < groups.length ? groups[group] : null,
                  catalog:unifiedCatalog.value ?? catalog,key:keyAt(i),window:playbackWindow,
                  animeId:releaseNeedsConfirmation ? null : bound,
                ),
                cover:selectedDetail.cover,playList:rows,package:selectedPackage,
                playerIndex:start,title:selectedDetail.title,episodeGroupId:group,detailUrl:selectedUrl,
                anilistID:bound==null||bound.toString()==aniListID.value?aniListID.value:'',
                canonicalKeys:keys,canonicalEditions:editions,playbackWindow:playbackWindow,
                prepared:change?.playback.watch ?? prepared,
                preparedManifest:change == null ? preparedManifest : null,
                extractionMs:change == null ? extractionMs : 0,
                sourceMode:sourceMode,recoverableKeys:recoverableKeys,
              );
            }),
          );
        }),
      ),
    );
    if (!_closed && _sourceAvailable) {
      try { await getHistory(); } catch (_) {}
    }
    return result;
  }

  @override
  void onClose() {
    _closed = true;
    _nextStructureEpoch();
    _resetCatalog();
    OfflineAnimeDatabase.status.removeListener(_offlineChanged);
    AnimeListsStore.status.removeListener(_crosswalkChanged);
    unawaited(_structurePermission?.cancel());
    unawaited(_aniListLibraryChanges?.cancel());
    _aniListIdentityChanges?.dispose();
    scrollController.dispose();
    _flyoutController.dispose();
    super.onClose();
  }
}
