import 'dart:convert';

import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Local playback history, independent of recommendation consent. A stable
/// source/title/episode identity is required; never infer earlier episodes
/// from the last watched index. No video URL is sent outside the device.
class EpisodeProgress {
  const EpisodeProgress(this.position, this.duration, {this.completed = false,this.savedAt=0});
  final int position,duration,savedAt;
  final bool completed;
  double get fraction => completed ? 1 : duration <= 0 ? 0 :
      (position/duration).clamp(0.0,1.0).toDouble();
  static EpisodeProgress? decode(Object? raw) {
    if (raw is! Map || raw['position'] is! int || raw['duration'] is! int) return null;
    final position=raw['position'] as int,duration=raw['duration'] as int;
    if(duration<=0||position<0)return null;
    return EpisodeProgress(position.clamp(0,duration).toInt(),duration,
      completed:raw['completed']==true,savedAt:raw['savedAt'] is int?raw['savedAt'] as int:0);
  }
  Map<String,Object> toMap()=>{'position':position,'duration':duration,'completed':completed,'savedAt':savedAt};
}

class EpisodeProgressStore {
  static String titleKey(String package,String url)=>jsonEncode([package,url]);
  static String episodeKey(int group,String name,String url)=>jsonEncode([group,name,url]);
  static Map _read() {
    final raw=JiruHubStorage.getSetting(SettingKey.episodeProgress);
    return raw is Map ? Map.of(raw) : {};
  }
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
      decodeTitle(_read(),package,url);

  static Future<void> record({required String package,required String url,
    required int group,required String episodeName,required String episodeUrl,
    required int position,required int duration,bool completed=false}) async {
    if(duration<=0||position<0||episodeUrl.trim().isEmpty)return;
    final all=_read();
    final key=titleKey(package,url);
    final existing=all.remove(key);
    final entries=existing is Map?Map.of(existing):{};
    final epKey=episodeKey(group,episodeName,episodeUrl);
    final previous=EpisodeProgress.decode(entries.remove(epKey));
    entries[epKey]=EpisodeProgress(position.clamp(0,duration).toInt(),duration,
      completed:completed || previous?.completed==true,savedAt:DateTime.now().millisecondsSinceEpoch).toMap();
    while(entries.length>2000){entries.remove(entries.keys.first);}
    all[key]=entries;
    while(all.length>200){all.remove(all.keys.first);}
    await JiruHubStorage.setSetting(SettingKey.episodeProgress,all);
  }
  static Future<void> remove(String package,String url)async{
    final all=_read()..remove(titleKey(package,url));
    await JiruHubStorage.setSetting(SettingKey.episodeProgress,all);
  }
  static Future<void> clear()=>JiruHubStorage.settings.delete(SettingKey.episodeProgress);
}
