import 'dart:convert';

import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/history.dart';

/// Local playback history, independent of recommendation consent. A stable
/// source/title/episode identity is required; never infer earlier episodes
/// from the last watched index. No video URL is sent outside the device.
class EpisodeProgress {
  const EpisodeProgress(this.position, this.duration, {this.completed = false,this.manual = false,this.savedAt=0,this.edition,this.scope});
  final int position,duration,savedAt;
  final bool completed, manual;
  final String? edition,scope;
  double get fraction => completed ? 1 : duration <= 0 ? 0 :
      (position/duration).clamp(0.0,1.0).toDouble();
  static EpisodeProgress? decode(Object? raw) {
    if (raw is! Map || raw['position'] is! int || raw['duration'] is! int) return null;
    final position=raw['position'] as int,duration=raw['duration'] as int;
    if(duration<0||position<0||(duration==0 && (position!=0||raw['manual']!=true)))return null;
    return EpisodeProgress(position.clamp(0,duration).toInt(),duration,
      completed:raw['completed']==true,manual:raw['manual']==true,savedAt:raw['savedAt'] is int?raw['savedAt'] as int:0,
      edition:raw['edition'] is String?raw['edition'] as String:null,scope:raw['scope'] is String?raw['scope'] as String:null);
  }
  Map<String,Object> toMap()=>{'position':position,'duration':duration,'completed':completed,'savedAt':savedAt,
    if(manual)'manual':true,if(edition!=null)'edition':edition!,if(scope!=null)'scope':scope!};
}

class EpisodeProgressStore {
  static String titleKey(String package,String url)=>jsonEncode([package,url]);
  static String episodeKey(int group,String name,String url)=>jsonEncode([group,name,url]);
  static Map<Object?,Object?> _snapshot() {
    try{
      final raw=JiruHubStorage.getSetting(SettingKey.episodeProgress);
      return raw is Map<Object?,Object?>?raw:const {};
    }catch(_){return const {};}
  }
  static Map<Object?,Object?> _read()=>Map<Object?,Object?>.of(_snapshot());
  static Map<String,EpisodeProgress> decodeTitle(Object? raw,String package,String url) {
    if(raw is! Map)return {};
    final entry=raw[titleKey(package,url)];
    if(entry is! Map)return {};
    final result=<String,EpisodeProgress>{};
    for(final row in entry.entries){
      final progress=EpisodeProgress.decode(row.value);
      if(row.key is String && progress!=null)result[row.key as String]=progress;
    }
    return result;
  }
  static Map<String,EpisodeProgress> read(String package,String url)=>
      decodeTitle(_snapshot(),package,url);

  static String _canonicalTitle(int id)=>jsonEncode(['canonical-release',id]);
  static EpisodeProgress? canonical(CanonicalEpisodeKey key,[Object? snapshot]){
    final raw=snapshot??_snapshot();
    if(raw is! Map<Object?,Object?>)return null;
    final row=raw[_canonicalTitle(key.releaseId)];
    return row is Map<Object?,Object?>?EpisodeProgress.decode(row[key.number.toString()]):null;
  }
  static Map<CanonicalEpisodeKey,EpisodeProgress> canonicalSnapshot(UnifiedEpisodeCatalog catalog,Object? snapshot){
    if(snapshot is! Map<Object?,Object?>)return {};
    final releases=<int,Object?>{};
    final result=<CanonicalEpisodeKey,EpisodeProgress>{};
    for(final ep in catalog.episodes){
      final rows=releases.putIfAbsent(ep.key.releaseId,()=>snapshot[_canonicalTitle(ep.key.releaseId)]);
      if(rows is! Map)continue;
      final p=EpisodeProgress.decode(rows[ep.key.number.toString()]);
      if(p!=null)result[ep.key]=p;
    }
    return result;
  }
  static int? compatibleResume(EpisodeProgress? progress,int actualDuration,{EpisodeEdition? edition,String? scope,bool exactDuration=false}){
    if(progress==null||progress.completed||actualDuration<=0||progress.position<=0)return null;
    if(scope!=null){
      if(progress.edition!=null&&edition!=null&&progress.edition!=edition.name)return null;
      if(progress.scope!=scope&&(edition==null||edition==EpisodeEdition.unknown||progress.edition!=edition.name))return null;
    }
    final tolerance=exactDuration?2:(actualDuration*.02).round().clamp(8,30);
    return (actualDuration-progress.duration).abs()<=tolerance&&progress.position<actualDuration
      ?progress.position:null;
  }

  static Future<void> _tail=Future<void>.value();
  static Future<void> _serial(Future<void> Function() operation){
    final next=_tail.then((_)=>operation());
    _tail=next.catchError((Object _){});
    return next;
  }
  static void _putCanonical(Map<Object?,Object?> all,CanonicalEpisodeKey key,EpisodeProgress progress){
    final title=_canonicalTitle(key.releaseId);
    final previous=all.remove(title);
    final rows=previous is Map<Object?,Object?>?Map<Object?,Object?>.of(previous):<Object?,Object?>{};
    final ep=key.number.toString(),old=EpisodeProgress.decode(rows[ep]);
    if(old==null||progress.savedAt>=old.savedAt){
      rows[ep]=progress.toMap();
    }
    while(rows.length>2000){rows.remove(rows.keys.first);}
    all[title]=rows;
  }
  /// Non-destructive lazy migration from verified legacy episode destinations.
  static int? _legacySeconds(String value){
    final simple=int.tryParse(value);
    if(simple!=null)return simple>=0?simple:null;
    final parts=value.split(':').map(int.tryParse).toList();
    if(parts.length<2||parts.length>3||parts.any((p)=>p==null||p<0)||parts.skip(1).any((p)=>p!>=60))return null;
    return parts.fold<int>(0,(sum,p)=>sum*60+p!);
  }
  static Future<void> migrate(UnifiedEpisodeCatalog catalog,{Iterable<History> histories=const [],
      bool Function()? current})=>_serial(()async{
    if(current?.call()==false)return;
    final snapshot=_snapshot();
    final pending=<int,Map<Object?,Object?>>{};
    final cached=<CatalogSourceKey,Map<String,EpisodeProgress>>{};
    final legacy=<CatalogSourceKey,History>{};
    for(final h in histories){
      final key=(package:h.package,url:h.url);
      final previous=legacy[key];
      if(previous==null||h.date.isAfter(previous.date))legacy[key]=h;
    }
    for(final episode in catalog.episodes){
      for(final d in episode.destinations){
        if(d.timeline!=null)continue;
        final source=cached.putIfAbsent(d.source.key,()=>decodeTitle(snapshot,d.source.package,d.source.url));
        var p=source[episodeKey(d.group,d.episode.name,d.episode.url)];
        final h=legacy[d.source.key];
        if(h!=null&&h.episodeGroupId==d.group&&h.episodeId==d.index&&h.episodeTitle==d.episode.name){
          final position=_legacySeconds(h.progress),duration=_legacySeconds(h.totalProgress);
          if(position!=null&&duration!=null&&duration>0&&p?.manual!=true&&(p==null||h.date.millisecondsSinceEpoch>p.savedAt)){
            p=EpisodeProgress(position.clamp(0,duration).toInt(),duration,
              completed:position>=duration,savedAt:h.date.millisecondsSinceEpoch);
          }
        }
        if(p==null)continue;
        final release=episode.key.releaseId,number=episode.key.number.toString();
        final oldRows=pending[release]??snapshot[_canonicalTitle(release)];
        final old=oldRows is Map?EpisodeProgress.decode(oldRows[number]):null;
        if(old==null||p.savedAt>old.savedAt&&(old.manual!=true||p.manual)){
          final rows=pending.putIfAbsent(release,(){
            final stored=snapshot[_canonicalTitle(release)];
            return stored is Map<Object?,Object?>?Map<Object?,Object?>.of(stored):<Object?,Object?>{};
          });
          rows[number]=p.toMap();
        }
      }
    }
    if(pending.isEmpty||current?.call()==false)return;
    final all=Map<Object?,Object?>.of(snapshot);
    for(final entry in pending.entries){
      final rows=entry.value,title=_canonicalTitle(entry.key);
      while(rows.length>2000){rows.remove(rows.keys.first);}
      all.remove(title);
      all[title]=rows;
    }
    while(all.length>400){all.remove(all.keys.first);}
    await JiruHubStorage.setSetting(SettingKey.episodeProgress,all);
  });

  /// A manual mark is local to this episode, independent of AniList and
  /// play history. A zero duration means that playback has not started yet.
  static Future<void> markWatched({
    required String package, required String url, required int group,
    required String episodeName, required String episodeUrl, required bool watched,
    int? duration, CanonicalEpisodeKey? canonicalKey,
    EpisodeEdition? edition, String? scope, bool canonicalOnly = false,
  }) => _serial(() async {
    if (package.isEmpty || url.isEmpty || group < 0 || episodeUrl.isEmpty ||
        (canonicalOnly && canonicalKey == null) ||
        (canonicalKey != null && canonicalKey.releaseId <= 0)) {
      throw ArgumentError('An exact episode destination is required');
    }
    final all = _read();
    final time = DateTime.now().millisecondsSinceEpoch;
    EpisodeProgress marked(EpisodeProgress? old) {
      final total = (old?.duration ?? 0) > 0 ? old!.duration :
          duration != null && duration > 0 ? duration : 0;
      // Clearing a finished episode starts it at zero. Never synthesize a
      // playback position, a history row or a tracking edit from this action.
      return EpisodeProgress(0, total, completed: watched, manual: true,
        savedAt: time, scope: scope ?? old?.scope, edition: edition?.name ?? old?.edition);
    }
    if (!canonicalOnly) {
      final key = titleKey(package, url);
      final previous = all.remove(key);
      final entries = previous is Map<Object?,Object?> ? Map.of(previous) : <Object?,Object?>{};
      final locator = episodeKey(group, episodeName, episodeUrl);
      entries[locator] = marked(EpisodeProgress.decode(entries.remove(locator))).toMap();
      while (entries.length > 2000) { entries.remove(entries.keys.first); }
      all[key] = entries;
    }
    if (canonicalKey != null) {
      _putCanonical(all, canonicalKey, marked(canonical(canonicalKey, all)));
    }
    while (all.length > 400) { all.remove(all.keys.first); }
    await JiruHubStorage.setSetting(SettingKey.episodeProgress, all);
  });

  static Future<void> record({required String package,required String url,
    required int group,required String episodeName,required String episodeUrl,
    required int position,required int duration,bool completed=false,CanonicalEpisodeKey? canonicalKey,
    EpisodeEdition? edition,String? scope}) => _serial(()async{
    if(duration<=0||position<0||episodeUrl.trim().isEmpty)return;
    final all=_read();
    final key=titleKey(package,url);
    final existing=all.remove(key);
    final entries=existing is Map<Object?,Object?>?Map<Object?,Object?>.of(existing):<Object?,Object?>{};
    final epKey=episodeKey(group,episodeName,episodeUrl);
    final previous=EpisodeProgress.decode(entries.remove(epKey));
    entries[epKey]=EpisodeProgress(position.clamp(0,duration).toInt(),duration,
      completed:completed || previous?.completed==true,manual:previous?.manual==true&&previous?.completed==true,savedAt:DateTime.now().millisecondsSinceEpoch,edition:edition?.name,scope:scope).toMap();
    while(entries.length>2000){entries.remove(entries.keys.first);}
    all[key]=entries;
    if(canonicalKey!=null){
      final old = canonical(canonicalKey, all);
      final keepMark = old?.manual == true && old?.completed == true;
      _putCanonical(all,canonicalKey,EpisodeProgress(position.clamp(0,duration).toInt(),duration,
        manual:keepMark,completed:completed||keepMark,savedAt:DateTime.now().millisecondsSinceEpoch,edition:edition?.name,scope:scope));
    }
    while(all.length>400){all.remove(all.keys.first);}
    await JiruHubStorage.setSetting(SettingKey.episodeProgress,all);
  });
  static Future<void> recordWindow(EpisodePlaybackWindow window,int physicalPosition,{bool completed=false})=>_serial(()async{
    final segment=window.segment,total=window.binding.canonicalDuration;
    if(physicalPosition<segment.start)return;
    final position=completed?segment.canonicalEnd:segment.canonicalPosition(physicalPosition);
    final all=_read();
    final old = canonical(window.key, all);
    final keepMark = old?.manual == true && old?.completed == true;
    _putCanonical(all,window.key,EpisodeProgress(position,total,manual:keepMark,completed:keepMark||completed&&window.last,
      savedAt:DateTime.now().millisecondsSinceEpoch,edition:window.binding.edition.name,scope:window.binding.scope));
    while(all.length>400){all.remove(all.keys.first);}
    await JiruHubStorage.setSetting(SettingKey.episodeProgress,all);
  });
  // A regular playback scope has five fields, a reviewed timeline has eight.
  // Never infer ownership from the release ID alone.
  static bool _belongsTo(EpisodeProgress progress, String package, String url,
      int release, String number) {
    try {
      final scope = jsonDecode(progress.scope!);
      if (scope is! List || (scope.length != 5 && scope.length != 8) ||
          scope[0] != package || scope[2] != url) return false;
      if (scope.length == 5) {
        return scope[1] is String && scope[3] is int && scope[4] is String;
      }
      return scope[3] == release && scope[4] == int.tryParse(number);
    } catch (_) {
      return false;
    }
  }

  static void _editCanonical(Map<Object?, Object?> all, String package, String url,
      EpisodeProgress? Function(EpisodeProgress) edit) {
    for (final title in all.entries.toList(growable: false)) {
      final key = title.key, original = title.value;
      if (key is! String || original is! Map<Object?, Object?>) continue;
      Object? identity;
      try {
        identity = jsonDecode(key);
      } catch (_) {
        continue;
      }
      if (identity is! List || identity.length != 2 ||
          identity[0] != 'canonical-release' || identity[1] is! int) continue;
      Map<Object?, Object?>? changed;
      for (final row in original.entries) {
        final progress = EpisodeProgress.decode(row.value);
        final number = row.key;
        if (progress == null || progress.scope == null || number is! String ||
            !_belongsTo(progress, package, url, identity[1] as int, number)) continue;
        final updated = edit(progress);
        if (identical(progress, updated)) continue;
        changed ??= Map<Object?, Object?>.of(original);
        if (updated == null) {
          changed.remove(number);
        } else {
          changed[number] = updated.toMap();
        }
      }
      if (changed == null) continue;
      if (changed.isEmpty) {
        all.remove(key);
      } else {
        all[key] = changed;
      }
    }
  }

  /// Complete only the saved locator, in the same queue as player writes.
  /// Legacy rows without a local locator are handled by the Isar history.
  static Future<void> completeHistory({
    required History history,
    required String? episodeUrl,
    required EpisodeTimelineBinding? timeline,
    required int savedAt,
  }) => _serial(() async {
    final all = _read();
    final package = history.package, url = history.url;
    final at = history.date.millisecondsSinceEpoch;
    EpisodeProgress finish(EpisodeProgress old) => EpisodeProgress(
      old.duration, old.duration, completed: true, savedAt: savedAt,
      edition: old.edition, scope: old.scope,
    );
    if (timeline != null) {
      final old = canonical(timeline.key, all);
      if (old == null || old.scope != timeline.scope || old.savedAt != at ||
          !timeline.matches(package, timeline.version, url)) {
        throw StateError('Saved interval changed');
      }
      _putCanonical(all, timeline.key, finish(old));
    } else {
      if (episodeUrl == null) return;
      final title = titleKey(package, url);
      final original = all[title];
      if (original is! Map<Object?, Object?>) throw StateError('Missing playback');
      final group = history.episodeGroupId;
      // The cached title may have been renamed since the last playback.
      EpisodeProgress? previous;
      String? previousKey;
      for (final entry in original.entries) {
        final key = entry.key;
        if (key is! String) continue;
        Object? locator;
        try {
          locator = jsonDecode(key);
        } catch (_) {
          continue;
        }
        if (locator is! List || locator.length != 3 ||
            locator[0] != group || locator[2] != episodeUrl) continue;
        final candidate = EpisodeProgress.decode(entry.value);
        if (candidate != null && (previous == null || candidate.savedAt > previous.savedAt)) {
          previous = candidate;
          previousKey = key;
        }
      }
      final old = previous;
      if (old == null || old.savedAt > at ||
          old.duration != _legacySeconds(history.totalProgress)) {
        throw StateError('Saved episode changed');
      }
      final rows = Map<Object?, Object?>.of(original)..remove(previousKey);
      rows[episodeKey(group, history.episodeTitle, episodeUrl)] = finish(old).toMap();
      all[title] = rows;
      if (old.scope != null) {
        _editCanonical(all, package, url, (progress) =>
            progress.scope == old.scope && progress.duration == old.duration &&
            progress.position == old.position && progress.savedAt <= savedAt
                ? finish(progress) : progress);
      }
    }
    await JiruHubStorage.setSetting(SettingKey.episodeProgress, all);
  });

  static Future<void> remove(String package, String url) => _serial(() async {
    final all = _read()..remove(titleKey(package, url));
    _editCanonical(all, package, url, (_) => null);
    await JiruHubStorage.setSetting(SettingKey.episodeProgress, all);
  });
  /// Sync shares the same writer queue as live player progress.
  static Future<void> applySynced(bool Function(Map<Object?,Object?>) update)=>_serial(()async{
    final current=JiruHubStorage.progress.read();
    if(current!=null && current is! Map<Object?,Object?>)throw const FormatException('Invalid progress');
    final all=Map<Object?,Object?>.of((current as Map<Object?,Object?>?)??const {});
    if(update(all))await JiruHubStorage.setSetting(SettingKey.episodeProgress,all);
  });

  static Future<void> clear()=>_serial(()=>JiruHubStorage.progress.clear());
}
