import 'dart:convert';
import 'package:jiruhub/data/services/episode_ordinal.dart';
import 'package:jiruhub/models/extension.dart';

typedef CanonicalEpisodeKey=({int releaseId,int number});

/// A verified interval of a physical file, measured in seconds. The length
/// of the physical interval equals the corresponding canonical interval.
class EpisodeSegment {
  const EpisodeSegment({required this.group,required this.index,required this.url,
    required this.mediaDuration,required this.start,required this.end,required this.canonicalStart});
  final int group,index,mediaDuration,start,end,canonicalStart;
  final String url;
  int get length=>end-start;
  int get canonicalEnd=>canonicalStart+length;
  bool get valid=>group>=0&&index>=0&&url.trim().isNotEmpty&&url.length<=4096&&
    mediaDuration>0&&mediaDuration<=86400&&start>=0&&end>start&&end<=mediaDuration&&canonicalStart>=0;
  bool matchesDuration(int seconds)=>seconds>0&&(seconds-mediaDuration).abs()<=2&&seconds>=end-1;
  int canonicalPosition(int physical)=>canonicalStart+(physical-start).clamp(0,length).toInt();
  int physicalPosition(int canonical)=>start+(canonical-canonicalStart).clamp(0,length).toInt();
  bool overlaps(EpisodeSegment other)=>url==other.url&&start<other.end&&other.start<end;

  Map<String,Object> toJson()=>{'group':group,'index':index,'episodeUrl':url,
    'mediaDuration':mediaDuration,'start':start,'end':end,'canonicalStart':canonicalStart};
  static EpisodeSegment? decode(Object? raw){
    if(raw is! Map<Object?,Object?>)return null;
    final g=raw['group'],i=raw['index'],url=raw['episodeUrl'],d=raw['mediaDuration'],
      s=raw['start'],e=raw['end'],c=raw['canonicalStart'];
    if(g is! int||i is! int||url is! String||d is! int||s is! int||e is! int||c is! int)return null;
    final row=EpisodeSegment(group:g,index:i,url:url,mediaDuration:d,start:s,end:e,canonicalStart:c);
    return row.valid?row:null;
  }
}

class EpisodeTimelineBinding {
  EpisodeTimelineBinding({required this.package,required this.version,required this.detailUrl,
    required this.key,required this.canonicalDuration,required this.edition,
    required Iterable<EpisodeSegment> segments}):segments=List.unmodifiable(segments);
  final String package,version,detailUrl;
  final CanonicalEpisodeKey key;
  final int canonicalDuration;
  final EpisodeEdition edition;
  final List<EpisodeSegment> segments;
  bool get valid {
    if(package.isEmpty||package.length>256||version.isEmpty||version.length>100||
        detailUrl.isEmpty||detailUrl.length>4096||key.releaseId<=0||
        EpisodeOrdinal.fromKey(key.number)==null||canonicalDuration<=0||canonicalDuration>86400||
        segments.isEmpty||segments.length>16)return false;
    var next=0;
    for(final s in segments){
      if(!s.valid||s.canonicalStart!=next)return false;
      next=s.canonicalEnd;
    }
    if(next!=canonicalDuration)return false;
    for(var i=0;i<segments.length;i++){
      for(var j=i+1;j<segments.length;j++){
        if(segments[i].overlaps(segments[j]))return false;
      }
    }
    return true;
  }
  String get scope=>jsonEncode([package,version,detailUrl,key.releaseId,key.number,
    edition.name,canonicalDuration,segments.map((s)=>s.toJson()).toList()]);
  bool matches(String p,String v,String u)=>package==p&&version==v&&detailUrl==u;
  bool validatesDetail(ExtensionDetail detail){
    if(!valid)return false;
    final groups=detail.episodes??const <ExtensionEpisodeGroup>[];
    for(final s in segments){
      if(s.group>=groups.length||s.index>=groups[s.group].urls.length)return false;
      final g=groups[s.group],ep=g.urls[s.index];
      if(ep.url!=s.url||ep.durationSeconds!=null&&!s.matchesDuration(ep.durationSeconds!))return false;
      final known=episodeEdition(ep,g,detail.title);
      if(known!=EpisodeEdition.unknown&&known!=edition)return false;
    }
    return true;
  }
  bool conflicts(EpisodeTimelineBinding other){
    if(!matches(other.package,other.version,other.detailUrl))return false;
    if(key==other.key&&edition==other.edition)return true;
    return segments.any((a)=>other.segments.any(a.overlaps));
  }
  int segmentIndex(int position){
    final p=position.clamp(0,canonicalDuration-1).toInt();
    final i=segments.indexWhere((s)=>p>=s.canonicalStart&&p<s.canonicalEnd);
    return i<0?0:i;
  }
  Map<String,Object> toJson()=>{'package':package,'version':version,'detailUrl':detailUrl,
    'releaseId':key.releaseId,'episode':EpisodeOrdinal.fromKey(key.number)!.label,
    'canonicalDuration':canonicalDuration,'edition':edition.name,'segments':segments.map((s)=>s.toJson()).toList()};
  static EpisodeTimelineBinding? decode(Object? raw){
    if(raw is! Map<Object?,Object?>)return null;
    final p=raw['package'],v=raw['version'],u=raw['detailUrl'],r=raw['releaseId'],
      n=raw['episode'],d=raw['canonicalDuration'],ed=raw['edition'],ss=raw['segments'];
    if(p is! String||v is! String||u is! String||r is! int||n is! String||d is! int||
      ed is! String||ss is! List<Object?>||ss.length>16)return null;
    final ordinal=EpisodeOrdinal.parse(n),edition=EpisodeEdition.values.where((e)=>e.name==ed).firstOrNull;
    if(ordinal==null||edition==null)return null;
    final segments=ss.map(EpisodeSegment.decode).whereType<EpisodeSegment>().toList();
    if(segments.length!=ss.length)return null;
    final row=EpisodeTimelineBinding(package:p,version:v,detailUrl:u,key:(releaseId:r,number:ordinal.key),
      canonicalDuration:d,edition:edition,segments:segments);
    return row.valid?row:null;
  }
}

/// A single physical segment, used exclusively by the built-in player.
/// Time coordinates in the player are segment-relative for controls and
/// release-relative for persisted canonical progress.
class EpisodePlaybackWindow {
  const EpisodePlaybackWindow(this.binding,this.part,{this.resume=0});
  final EpisodeTimelineBinding binding;
  final int part,resume;
  EpisodeSegment get segment=>binding.segments[part];
  CanonicalEpisodeKey get key=>binding.key;
  bool get last=>part==binding.segments.length-1;
  int get initial=>segment.physicalPosition(resume);
  Duration relative(Duration physical)=>Duration(milliseconds:
    (physical.inMilliseconds-segment.start*1000).clamp(0,segment.length*1000).toInt());
  Duration physical(Duration relative)=>Duration(milliseconds:
    segment.start*1000+relative.inMilliseconds.clamp(0,segment.length*1000-1).toInt());
}
