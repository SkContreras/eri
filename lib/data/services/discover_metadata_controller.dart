import 'package:jiruhub/data/services/discover_media_memory.dart';
import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/discovery_identity_key.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

typedef MetadataLookup = Future<List<CatalogMedia>> Function(List<String>, CancelToken);
typedef EvidenceReader = Future<CatalogEvidence> Function(CatalogDestination);

/// Screen-scoped enrichment. All network results are transient and scoped to
/// the active query/category. No title lookup is authorized by Home consent.
class DiscoverMetadataController extends ChangeNotifier {
  DiscoverMetadataController({
    bool Function()? onlineAllowed,
    Iterable<CatalogMedia> Function()? homeCache,
    MetadataLookup? lookup,
    DiscoverMediaMemory? memory,
    EvidenceReader? readEvidence,
    Duration debounce = const Duration(milliseconds: 120),
    Duration spacing = const Duration(milliseconds: 900),
  }) : _onlineAllowed = onlineAllowed ?? (() => AnimeDiscovery.discoverMetadataEnabled),
       _memory = memory ?? (lookup == null ? DiscoverMediaMemory.shared : DiscoverMediaMemory()),
       _homeCache = homeCache ?? (() => AnimeDiscovery.cachedCatalogMedia),
       _lookup = lookup ?? AnimeDiscovery.discoverMetadataCandidates,
       _readEvidence = readEvidence ?? _readLocal,
       _debounce = debounce, _spacing = spacing {
    _offlineVersion=OfflineAnimeDatabase.status.value.version;
    OfflineAnimeDatabase.status.addListener(_offlineChanged);
    if (readEvidence == null) {
      _links = DatabaseService.bindingChanges.listen((change) {
        final key = (package: change.package, url: change.url);
        if (_closed || !_visible.containsKey(key)) return;
        final old = _local[key];
        final id = change.id;
        final manual = id != null && id > 0;
        _local[key] = CatalogEvidence(
          id: manual ? id : UnifiedCatalogStore.releaseFor(change.package, change.url),
          manual: manual,
          title: old?.title,
          episodes: old?.episodes,
        );
        notifyListeners();
      });
    }
  }

  StreamSubscription<({String package, String url, int? id})>? _links;

  final bool Function() _onlineAllowed;
  final Iterable<CatalogMedia> Function() _homeCache;
  final DiscoverMediaMemory _memory;
  final MetadataLookup _lookup;
  final EvidenceReader _readEvidence;
  final Duration _debounce, _spacing;
  static const batchSize = 4;
  static const queryBudget = 24;
  static const localBudget = 400;

  final _local = <CatalogDestination, CatalogEvidence>{};
  final _online = <int, CatalogMedia>{};
  final _attempted = <String>{};
  Map<CatalogDestination, ({Extension source, ExtensionListItem item})> _visible = {};
  List<CatalogMedia> _cached = [];
  List<({Extension source, List<ExtensionListItem>? rows})>? _sources;
  Object? _session;
  CancelToken _token = CancelToken();
  int _generation = 0;
  bool _closed = false, _running = false, _dirty = false;
  bool _loading = false, _failed = false;
  bool _lastAllowed = false;
  Timer? _timer;
  String? _offlineVersion;
  void _offlineChanged(){
    final version=OfflineAnimeDatabase.status.value.version;
    if(_closed||_offlineVersion==version)return;
    _offlineVersion=version;
    _reset();_dirty=_visible.isNotEmpty;
    notifyListeners();_schedule();
  }

  bool get enabled => !_closed && _onlineAllowed();
  bool get loading => enabled && _loading;
  bool get failed => enabled && _failed;
  List<CatalogMedia> get media => [
    if (enabled && _failed)
      ..._memory.rows.where((row) => !_online.containsKey(row['id'])),
    ..._cached, if (enabled) ..._online.values,
  ];
  Map<CatalogDestination, CatalogEvidence> get localEvidence =>
      Map.unmodifiable({for (final entry in _local.entries)
        if (entry.value.id != null || entry.value.offlineId!=null || entry.value.title != null || entry.value.episodes != null)
          entry.key: entry.value});

  static Future<CatalogEvidence> _readLocal(CatalogDestination source) async {
    int? id = UnifiedCatalogStore.releaseFor(source.package, source.url);
    var manual = false;
    String? title;
    int? episodes;
    try {
      final detail = await DatabaseService.getJiruHubDetail(source.package, source.url);
      final linked = int.tryParse(detail?.aniListID ?? '');
      if (linked != null && linked > 0) {
        id = linked;
        manual = true;
      }
      if (detail != null) {
        final raw = jsonDecode(detail.data);
        if (raw is Map<String, dynamic>) {
          final parsed = ExtensionDetail.fromJson(raw);
          title = parsed.title;
          final groups = parsed.episodes;
          // A multi-season detail must not be treated as one season's count.
          if (groups != null && groups.length == 1) {
            final count = groups.single.urls.where((ep) => ep.url.trim().isNotEmpty)
                .map((ep) => ep.url).toSet().length;
            if (count > 0) episodes = count;
          }
        }
      }
    } catch (_) {
      // A missing/malformed cached detail never blocks discovery.
    }
    if (id == null && AnimeDiscovery.enabled) {
      // Compatible with the Home identity store from PR #16. No automatic
      // association is written here or used to change manual tracking IDs.
      final key = discoveryIdentityKey(source.package, source.url);
      final saved = JiruHubStorage.settings.get(key);
      if (saved is Map) id = ExtensionListItem.readPositiveInt(saved['id']);
    }
    return CatalogEvidence(id: id, title: title, episodes: episodes, manual: manual);
  }

  void _reset() {
    ++_generation;
    _token.cancel('Discover metadata superseded');
    _token = CancelToken();
    _local.clear();
    _online.clear();
    _attempted.clear();
    _loading = false;
    _failed = false;
  }

  void update(List<SearchResult> sources, Object session, {bool permissionsChanged = false}) {
    if (_closed) return;
    final allowed = enabled;
    if (!allowed || permissionsChanged) _memory.clear();
    final changed = session != _session || allowed != _lastAllowed || permissionsChanged;
    _session = session;
    _lastAllowed = allowed;
    if (changed) _reset();
    final cached = _homeCache().toList(growable: false);
    final snapshot = [
      for (final source in sources)
        if (source.runitme.extension.type == ExtensionType.bangumi && !source.runitme.extension.nsfw)
          (source: source.runitme.extension, rows: source.result),
    ];
    final resultsChanged = !listEquals(snapshot, _sources);
    final cacheChanged = !listEquals(cached, _cached);
    if (!changed && !resultsChanged && !cacheChanged) return;
    _sources = snapshot;
    _cached = cached;
    if (changed || resultsChanged) _visible = {
      for (final source in sources)
        if (source.runitme.extension.type == ExtensionType.bangumi &&
            !source.runitme.extension.nsfw)
          for (final item in source.result ?? const <ExtensionListItem>[])
            if (item.title.trim().isNotEmpty && item.url.trim().isNotEmpty)
              (package: source.runitme.extension.package, url: item.url):
                  (source: source.runitme.extension, item: item),
    };
    if (changed || resultsChanged) _local.removeWhere((destination, _) => !_visible.containsKey(destination));
    _dirty = true;
    notifyListeners();
    _schedule();
  }

  bool _visibleTab = true;

  // Preserve resolved metadata, suspend the queue and retry only the
  // interrupted batch on return. Permission changes still invalidate data.
  void setVisible(bool visible) {
    if (_closed || _visibleTab == visible) return;
    _visibleTab = visible;
    if (!visible) {
      _timer?.cancel();
      if (_running) {
        ++_generation;
        _token.cancel('Discover hidden');
        _token = CancelToken();
        _loading = false;
        _dirty = true;
      }
    } else {
      _schedule();
    }
  }

  void _schedule() {
    if (_closed || !_visibleTab || _running || !_dirty) return;
    _timer?.cancel();
    _timer = Timer(_debounce, () => unawaited(_drain()));
  }

  void _accept(Iterable<CatalogMedia> rows) {
    for (final row in rows) {
      final id = row['id'];
      if (id is int && id > 0 && row['isAdult'] == false) {
        _online[id] = row;
        _memory.remember(row);
      }
    }
  }

  Future<void> _drain() async {
    if (_closed || _running || !_visibleTab) return;
    _running = true;
    _dirty = false;
    final generation = _generation;
    final token = _token;
    bool current() => !_closed && generation == _generation && !token.isCancelled;
    try {
      final missing = _visible.keys.where((key) => !_local.containsKey(key))
          .take((localBudget - _local.length).clamp(0, localBudget).toInt()).toList();
      for (var start = 0; start < missing.length && current(); start += 8) {
        final batch = missing.skip(start).take(8).toList();
        final values = await Future.wait(batch.map((key) async {
          CatalogEvidence local;
          try{local=await _readEvidence(key);}catch(_){local=const CatalogEvidence();}
          final visible=_visible[key];
          // Startup loads the optional offline index independently. Never wait
          // on filesystem initialization in the online enrichment pipeline.
          // _offlineChanged schedules a new generation when it becomes ready.
          if(local.id!=null||visible==null||!current()||OfflineAnimeDatabase.status.value.version==null)return local;
          try{
            final item=visible.item;
            final match=await OfflineAnimeDatabase.resolve(item.title,
              year:DiscoverIdentityIndex.itemYear(item),count:item.episodeCount??local.episodes,
              hint:item.anilistId);
            if(match?.strong==true&&current()){
              final cached=local.title==null?null:await OfflineAnimeDatabase.resolve(local.title!,
                count:local.episodes,verifiedId:match!.identity.anilist);
              if(local.title==null||cached?.strong==true){
                return CatalogEvidence(title:local.title,episodes:local.episodes,offlineId:match!.identity.anilist);
              }
            }
          }catch(_){}
          return local;
        }));
        if (!current()) return;
        var updated = false;
        for (var i = 0; i < batch.length; i++) {
          // An explicit relink can finish while an older batch is being read.
          if (_visible.containsKey(batch[i]) && !_local.containsKey(batch[i])) {
            final value = values[i];
            _local[batch[i]] = value;
            if (value.id != null || value.offlineId!=null || value.title != null || value.episodes != null) updated = true;
          }
        }
        if (updated) notifyListeners();
      }

      if (!current() || !enabled || _failed) return;
      while (current() && enabled && _attempted.length < queryBudget) {
        final index = DiscoverIdentityIndex(media);
        final titles = <String, String>{};
        for (final entry in _visible.entries) {
          final item = entry.value.item;
          if (item.title.length > 200) continue;
          final identity = index.resolve(entry.value.source, item, _local[entry.key]);
          if (identity.media != null || _local[entry.key]?.offlineId!=null) continue;
          final key = DiscoverIdentityIndex.titleKey(item.title);
          if (!_attempted.contains(key)) titles.putIfAbsent(key, () => item.title);
          if (titles.length >= batchSize ||
              titles.length + _attempted.length >= queryBudget) break;
        }
        if (titles.isEmpty) break;
        _loading = true;
        _failed = false;
        notifyListeners();
        try {
          final result = await _lookup(titles.values.toList(), token)
              .timeout(const Duration(seconds: 12), onTimeout: () {
            token.cancel('Discover metadata timed out');
            throw TimeoutException('Discover metadata timed out');
          });
          if (!current() || !enabled) return;
          _attempted.addAll(titles.keys);
          _accept(result);
          notifyListeners();
        } on PartialDiscoverMetadata catch (partial) {
          if (!current() || !enabled) return;
          _accept(partial.rows);
          _attempted.addAll(titles.keys.where((key) => partial.completed.contains(titles[key])));
          _failed = true;
          break;
        } catch (_) {
          if (_closed || generation != _generation || !enabled) return;
          _failed = true;
          // Stop this wave instead of repeatedly hammering an offline or
          // rate-limited provider. A user can explicitly retry later.
          break;
        }
        if (_spacing > Duration.zero) await Future<void>.delayed(_spacing);
      }
    } finally {
      _running = false;
      if (!_closed) {
        if (generation == _generation) {
          _loading = false;
          notifyListeners();
        }
        _schedule();
      }
    }
  }

  void retry() {
    if (!enabled || _closed || _running) return;
    if (_token.isCancelled) _token = CancelToken();
    _failed = false;
    _dirty = true;
    notifyListeners();
    _schedule();
  }

  @override
  void dispose() {
    OfflineAnimeDatabase.status.removeListener(_offlineChanged);
    unawaited(_links?.cancel());
    _memory.clear();
    _closed = true;
    ++_generation;
    _timer?.cancel();
    _token.cancel('Discover closed');
    _visible.clear();
    _online.clear();
    _local.clear();
    super.dispose();
  }
}
