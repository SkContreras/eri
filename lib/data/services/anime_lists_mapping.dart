import 'package:xml/xml.dart';

typedef TvEpisodeRef=({int season,int episode});
typedef AniDbEpisodeRef=({int season,int episode});

class AnimeListsRange {
  const AnimeListsRange(this.sourceSeason,this.start,this.end,this.targetSeason,this.offset);
  final int sourceSeason,start,end,targetSeason,offset;
  List<int> toJson()=>[sourceSeason,start,end,targetSeason,offset];
}

/// A reviewed Anime-Lists entry. TVDB IDs/offsets are intentionally ignored.
/// A target of zero denotes an explicitly unmapped episode. Multiple targets
/// and multiple source episodes sharing a target are not timing instructions.
class AnimeListsMapping {
  AnimeListsMapping({required this.anidbId,required this.tmdbId,
    required this.defaultSeason,required this.offset,required this.explicit,required this.ranges});
  final int anidbId,tmdbId,offset;
  final int? defaultSeason;
  final Map<AniDbEpisodeRef,List<TvEpisodeRef>> explicit;
  final List<AnimeListsRange> ranges;
  static const repository='https://github.com/Anime-Lists/anime-lists';
  static const maxRows=60000,maxEpisode=20000;

  List<TvEpisodeRef> targets(int season,int episode){
    if(!const {0,1}.contains(season)||episode<1||episode>maxEpisode)return const [];
    final direct=explicit[(season:season,episode:episode)];
    if(direct!=null)return direct;
    final candidates=ranges.where((r)=>r.sourceSeason==season&&episode>=r.start&&episode<=r.end)
      .map((r)=>(season:r.targetSeason,episode:episode+r.offset)).toSet();
    if(candidates.isNotEmpty){
      return candidates.length==1&&candidates.single.episode>0&&candidates.single.episode<=maxEpisode
        ?[candidates.single]:const [];
    }
    if(season!=1||defaultSeason==null||episode+offset<=0||episode+offset>maxEpisode)return const [];
    return [(season:defaultSeason!,episode:episode+offset)];
  }

  Map<String,Object?> toJson()=>{'anidb':anidbId,'tmdb':tmdbId,'season':defaultSeason,'offset':offset,
    'ranges':ranges.map((r)=>r.toJson()).toList(),
    'explicit':[for(final e in explicit.entries)[e.key.season,e.key.episode,
      for(final t in e.value)[t.season,t.episode]]]};
  static AnimeListsMapping? decode(Object? raw){
    if(raw is! Map<Object?,Object?>)return null;
    final a=raw['anidb'],t=raw['tmdb'],s=raw['season'],o=raw['offset'];
    if(a is! int||a<=0||t is! int||t<=0||o is! int||o.abs()>maxEpisode||
      (s!=null&&(s is! int||s<0||s>200)))return null;
    final explicit=<AniDbEpisodeRef,List<TvEpisodeRef>>{},ranges=<AnimeListsRange>[];
    final es=raw['explicit'],rs=raw['ranges'];
    if(es is! List<Object?>||rs is! List<Object?>||es.length>maxEpisode||rs.length>200)return null;
    for(final item in es){
      if(item is! List<Object?>||item.length<2||item[0] is! int||item[1] is! int)return null;
      final season=item[0] as int,n=item[1] as int;
      if(!const {0,1}.contains(season)||n<1||n>maxEpisode)return null;
      final key=(season:season,episode:n),values=<TvEpisodeRef>[];
      if(explicit.containsKey(key)||item.length>18)return null;
      for(final v in item.skip(2)){
        if(v is! List<Object?>||v.length!=2||v[0] is! int||v[1] is! int)return null;
        final ts=v[0] as int,tn=v[1] as int;
        if(ts<0||ts>200||tn<1||tn>maxEpisode)return null;
        values.add((season:ts,episode:tn));
      }
      explicit[key]=List.unmodifiable(values);
    }
    for(final row in rs){
      if(row is! List<Object?>||row.length!=5||row.any((x)=>x is! int))return null;
      final v=row.cast<int>();
      if(!const {0,1}.contains(v[0])||v[1]<1||v[2]<v[1]||v[2]>maxEpisode||v[3]<0||v[3]>200||v[4].abs()>maxEpisode)return null;
      ranges.add(AnimeListsRange(v[0],v[1],v[2],v[3],v[4]));
    }
    return AnimeListsMapping(anidbId:a,tmdbId:t,defaultSeason:s as int?,offset:o,
      explicit:Map.unmodifiable(explicit),ranges:List.unmodifiable(ranges));
  }

  static int? _integer(String? raw,{int min=0,int max=maxEpisode}){
    final v=int.tryParse(raw??'');
    return v!=null&&v>=min&&v<=max?v:null;
  }

  static AnimeListsMapping? _parse(XmlElement anime){
    final id=_integer(anime.getAttribute('anidbid'),min:1,max:2147483647);
    final tmdb=_integer(anime.getAttribute('tmdbtv'),min:1,max:2147483647);
    if(id==null||tmdb==null||anime.getAttribute('tvdbid')=='hentai')return null;
    final defaultSeason=_integer(anime.getAttribute('tmdbseason'),max:200);
    final rawOffset=anime.getAttribute('tmdboffset');
    final offset=rawOffset==null||rawOffset.trim().isEmpty?0:_integer(rawOffset,min:-maxEpisode);
    if(offset==null)return null;
    final explicit=<AniDbEpisodeRef,List<TvEpisodeRef>>{};
    final ranges=<AnimeListsRange>[];
    final conflicts=<AniDbEpisodeRef>{};
    for(final list in anime.findElements('mapping-list')){
      for(final m in list.findElements('mapping')){
        final from=_integer(m.getAttribute('anidbseason'),max:1);
        final to=_integer(m.getAttribute('tmdbseason'),max:200);
        if(from==null||to==null)continue; // Never substitute a TVDB field.
        final start=_integer(m.getAttribute('start'),min:1),end=_integer(m.getAttribute('end'),min:1);
        final off=_integer(m.getAttribute('offset'),min:-maxEpisode);
        if(start!=null&&end!=null&&end>=start&&off!=null&&ranges.length<200){
          ranges.add(AnimeListsRange(from,start,end,to,off));
        }
        for(final item in m.innerText.split(';').map((s)=>s.trim()).where((s)=>s.isNotEmpty)){
          final pair=RegExp(r'^(\d+)\s*-\s*(\d+(?:\s*\+\s*\d+)*)$').firstMatch(item);
          if(pair==null)continue;
          final n=_integer(pair.group(1),min:1);
          if(n==null)continue;
          final key=(season:from,episode:n);
          final numbers=pair.group(2)!.split('+').map((s)=>_integer(s.trim())).toList();
          if(numbers.length>16||numbers.any((n)=>n==null)||numbers.contains(0)&&numbers.length!=1){
            conflicts.add(key);continue;
          }
          final values=<TvEpisodeRef>[for(final v in numbers)if(v!=null&&v>0)(season:to,episode:v)];
          if(values.toSet().length!=values.length){conflicts.add(key);continue;}
          final previous=explicit[key];
          if(previous!=null){
            final before=previous.toSet(),after=values.toSet();
            if(before.length!=after.length||!before.containsAll(after))conflicts.add(key);
          }else{explicit[key]=List.unmodifiable(values);}
        }
      }
    }
    for(final key in conflicts){explicit[key]=const [];}
    if(defaultSeason==null&&explicit.isEmpty&&ranges.isEmpty)return null;
    return AnimeListsMapping(anidbId:id,tmdbId:tmdb,defaultSeason:defaultSeason,offset:offset,
      explicit:Map.unmodifiable(explicit),ranges:List.unmodifiable(ranges));
  }

  static Map<int,AnimeListsMapping> parse(String xml){
    if(xml.length>16*1024*1024||RegExp(r'<!\s*(DOCTYPE|ENTITY)',caseSensitive:false).hasMatch(xml)){
      throw const FormatException('Invalid or oversized Anime-Lists XML');
    }
    final doc=XmlDocument.parse(xml);
    if(doc.rootElement.name.local!='anime-list')throw const FormatException('Unexpected Anime-Lists root');
    final result=<int,AnimeListsMapping>{},duplicates=<int>{};
    var count=0;
    for(final element in doc.rootElement.findElements('anime')){
      if(++count>maxRows)throw const FormatException('Anime-Lists row budget exceeded');
      final entry=_parse(element);
      if(entry==null)continue;
      if(result.containsKey(entry.anidbId)||duplicates.contains(entry.anidbId)){
        result.remove(entry.anidbId);duplicates.add(entry.anidbId);continue;
      }
      result[entry.anidbId]=entry;
    }
    if(result.isEmpty)throw const FormatException('No explicit TMDB television mappings');
    return result;
  }
}
