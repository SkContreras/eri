import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;

enum IdentityConfidence { weak, probable, strong, confirmed }

/// Manami identifies releases. Its airing season and untyped relationships
/// must never be interpreted as TV seasons or as an adult-content verdict.
class OfflineAnimeIdentity {
  const OfflineAnimeIdentity({required this.title,required this.aliases,required this.ids,
    required this.type,required this.status,this.year,this.episodes});
  final String title,type,status;
  final List<String> aliases;
  final Map<String,List<int>> ids;
  final int? year,episodes;
  int? id(String provider){
    final values=ids[provider];
    return values?.length==1?values!.single:null;
  }
  int? get anilist=>id('anilist');
  int? get mal=>id('mal');
  int? get anidb=>id('anidb');

  static String key(String value)=>value.trim().toLowerCase()
    .replaceAll(RegExp(r'\s+'),' ').replaceAll(RegExp('[‘’＇]'),"'")
    .replaceAll(RegExp('[‐‑‒–—−]'),'-').replaceAll('：',':');
  static String? providerKey(String value){
    final u=Uri.tryParse(value);
    if(u==null||!const {'https','http'}.contains(u.scheme)||u.userInfo.isNotEmpty)return null;
    final host=u.host.toLowerCase(),parts=u.pathSegments.where((s)=>s.isNotEmpty).toList();
    final provider=switch(host){
      'anilist.co'||'www.anilist.co'=>'anilist',
      'myanimelist.net'||'www.myanimelist.net'=>'mal',
      'anidb.net'||'www.anidb.net'=>'anidb',
      _=>null,
    };
    if(provider==null||parts.length<2||parts[0]!='anime')return null;
    final id=int.tryParse(parts[1]);
    return id!=null&&id>0&&id<=2147483647?'$provider:$id':null;
  }
  static OfflineAnimeIdentity? parse(Object? raw){
    if(raw is! Map<String,dynamic>)return null;
    final title=raw['title'],type=raw['type'],status=raw['status'];
    if(title is! String||title.trim().isEmpty||title.length>1024||
      type is! String||!const {'TV','MOVIE','OVA','ONA','SPECIAL','UNKNOWN'}.contains(type)||
      status is! String||!const {'FINISHED','ONGOING','UPCOMING','UNKNOWN'}.contains(status))return null;
    final aliases=<String>{title.trim()};
    final synonyms=raw['synonyms'];
    if(synonyms is List)aliases.addAll(synonyms.whereType<String>()
      .where((s)=>s.trim().isNotEmpty&&s.length<=1024).map((s)=>s.trim()).take(256));
    final ids=<String,List<int>>{};
    final sources=raw['sources'];
    if(sources is! List)return null;
    for(final value in sources.whereType<String>().take(64)){
      final k=providerKey(value);
      if(k==null)continue;
      final parts=k.split(':'),id=int.parse(parts[1]);
      final list=ids.putIfAbsent(parts[0],()=>[]);
      if(!list.contains(id))list.add(id);
    }
    if(ids.isEmpty)return null;
    final season=raw['animeSeason'],count=raw['episodes'];
    final year=season is Map?season['year']:null;
    return OfflineAnimeIdentity(title:title,aliases:List.unmodifiable(aliases),
      ids:Map.unmodifiable(ids.map((k,v)=>MapEntry(k,List<int>.unmodifiable(v)))),
      type:type,status:status,year:year is int&&year>=1900&&year<=2100?year:null,
      episodes:count is int&&count>0&&count<=20000?count:null);
  }
  Map<String,Object?> toJson()=>{'title':title,'aliases':aliases,'ids':ids,'type':type,
    'status':status,'year':year,'episodes':episodes};
  static OfflineAnimeIdentity? decode(Object? raw){
    if(raw is! Map<String,dynamic>||raw['title'] is! String||raw['aliases'] is! List||
        raw['ids'] is! Map||raw['type'] is! String||raw['status'] is! String)return null;
    final ids=<String,List<int>>{};
    for(final e in (raw['ids'] as Map).entries){
      if(e.key is String&&const {'anilist','mal','anidb'}.contains(e.key)&&e.value is List){
        ids[e.key as String]=(e.value as List).whereType<int>().where((n)=>n>0).toSet().toList();
      }
    }
    return OfflineAnimeIdentity(title:raw['title'] as String,
      aliases:List.unmodifiable((raw['aliases'] as List).whereType<String>()),ids:Map.unmodifiable(ids),
      type:raw['type'] as String,status:raw['status'] as String,
      year:raw['year'] is int?raw['year'] as int:null,
      episodes:raw['episodes'] is int?raw['episodes'] as int:null);
  }
}

class OfflineIdentityMatch {
  const OfflineIdentityMatch(this.identity,this.confidence);
  final OfflineAnimeIdentity identity;
  final IdentityConfidence confidence;
  bool get strong=>confidence==IdentityConfidence.strong||confidence==IdentityConfidence.confirmed;
}

/// Immutable disk index. Each title/ID points to a byte interval in the
/// records file. Only six of 256 index shards can be cached in RAM.
class OfflineAnimeIndex {
  OfflineAnimeIndex(this.directory);
  final Directory directory;
  static const schema=1,shards=256,maxRecords=150000,maxLine=1024*1024;
  static const repository='https://github.com/manami-project/anime-offline-database';
  static const license='Open Data Commons Open Database License (ODbL) v1.0 + Database Contents License (DbCL) v1.0';
  static const maxCachedShards=6;
  // Each index instance belongs to one immutable generation. Reuse decoded
  // rows across both ID and alias queries, without holding an open file.
  static const maxRecent=96;
  final _recent=LinkedHashMap<(int,int),OfflineAnimeIdentity>();
  final _cache=LinkedHashMap<int,Map<String,List<(int,int)>>>();
  final _pending=<int,Future<Map<String,List<(int,int)>>>>{};
  static int shard(String key){
    var h=2166136261;
    for(final c in key.codeUnits){h=((h^c)*16777619)&0xffffffff;}
    return h%shards;
  }
  static File _indexFile(Directory dir,int n)=>File(p.join(dir.path,'i$n.jsonl'));
  static File _records(Directory dir)=>File(p.join(dir.path,'records.jsonl'));
  static bool validHeader(Object? header){
    if(header is! Map||header['repository']!=repository||header['lastUpdate'] is! String)return false;
    final meta=header['license'];
    if(meta is! Map||meta['name'] is! String||meta['url'] is! String)return false;
    final name=meta['name'] as String,url=meta['url'] as String;
    return name.contains('ODbL')&&name.contains('DbCL')&&url.startsWith('$repository/blob/');
  }

  /// Run in a worker isolate. Stream input and flush bounded buffers.
  static Future<int> build(File source,Directory output,{int minRecords=1})async{
    await output.create(recursive:true);
    final records=await _records(output).open(mode:FileMode.write);
    final buffers=<int,StringBuffer>{};
    // Buffer record writes, without materializing the dataset in RAM.
    // Offsets remain byte offsets into the identical on-disk JSONL format.
    final recordBuffer=BytesBuilder(copy:false);
    const recordBatchBytes=128*1024;
    var buffered=0,offset=0,count=0,lines=0;
    Future<void> flushRecords()async{
      if(recordBuffer.isNotEmpty)await records.writeFrom(recordBuffer.takeBytes());
    }
    Future<void> flush()async{
      await flushRecords();
      for(final e in buffers.entries){
        await _indexFile(output,e.key).writeAsString(e.value.toString(),mode:FileMode.append);
      }
      buffers.clear();buffered=0;
    }
    try{
      await for(final line in source.openRead().transform(utf8.decoder).transform(const LineSplitter())){
        if(line.length>maxLine)throw const FormatException('Oversized Manami row');
        if(line.trim().isEmpty)continue;
        final raw=jsonDecode(line);
        if(lines++==0){
          if(!validHeader(raw))throw const FormatException('Unexpected Manami license or metadata');
          await File(p.join(output.path,'source.json')).writeAsString(jsonEncode(raw),flush:true);
          continue;
        }
        if(lines>maxRecords+1)throw const FormatException('Dataset exceeds record budget');
        final entry=OfflineAnimeIdentity.parse(raw);
        if(entry==null)continue;
        final bytes=utf8.encode(jsonEncode(entry.toJson())+'\n');
        if(recordBuffer.length+bytes.length>recordBatchBytes)await flushRecords();
        if(bytes.length>=recordBatchBytes){
          await records.writeFrom(bytes);
        }else{
          recordBuffer.add(bytes);
        }
        final keys=<String>{
          for(final alias in entry.aliases)if(OfflineAnimeIdentity.key(alias).isNotEmpty)'title:'+OfflineAnimeIdentity.key(alias),
          for(final provider in entry.ids.entries)for(final id in provider.value)'${provider.key}:$id',
        };
        for(final key in keys){
          final row=jsonEncode([key,offset,bytes.length])+'\n';
          buffers.putIfAbsent(shard(key),()=>StringBuffer()).write(row);
          buffered+=row.length;
        }
        count++;offset+=bytes.length;
        if(buffered>=1024*1024)await flush();
      }
      await flush();
      if(lines==0||count<minRecords||count<(lines-1)*.20)throw const FormatException('Incomplete dataset');
      await records.flush();
      await File(p.join(output.path,'index.json')).writeAsString(jsonEncode({'schema':schema,'count':count}),flush:true);
      return count;
    }finally{await records.close();}
  }

  Future<Map<String,List<(int,int)>>> _readShard(int n)async{
    final cached=_cache.remove(n);
    if(cached!=null){_cache[n]=cached;return cached;}
    return _pending.putIfAbsent(n,()=>_loadShard(n).whenComplete((){_pending.remove(n);}));
  }
  Future<Map<String,List<(int,int)>>> _loadShard(int n)async{
    final result=<String,List<(int,int)>>{};
    final file=_indexFile(directory,n);
    if(await file.exists()){
      if(await file.length()>16*1024*1024)throw const FormatException('Index shard exceeds budget');
      await for(final line in file.openRead().transform(utf8.decoder).transform(const LineSplitter())){
        final row=jsonDecode(line);
        if(row is List&&row.length==3&&row[0] is String&&row[1] is int&&row[2] is int){
          final k=row[0] as String,o=row[1] as int,l=row[2] as int;
          if(o>=0&&l>0&&l<=maxLine&&shard(k)==n)(result[k]??=[]).add((o,l));
        }
      }
    }
    _cache[n]=result;
    while(_cache.length>maxCachedShards){_cache.remove(_cache.keys.first);}
    return result;
  }
  Future<List<OfflineAnimeIdentity>> lookup(Iterable<String> keys)async{
    final offsets=<(int,int)>{};
    try{
      final grouped=<int,List<String>>{};
      for(final key in keys.toSet().take(12)){
        (grouped[shard(key)]??=[]).add(key);
      }
      for(final entry in grouped.entries){
        final rows=await _readShard(entry.key);
        for(final key in entry.value){
          offsets.addAll(rows[key]??const []);
          if(offsets.length>64)return const [];
        }
      }
      if(offsets.isEmpty)return const [];
      final hits=<(int,int),OfflineAnimeIdentity>{};
      for(final location in offsets){
        final cached=_recent.remove(location);
        if(cached!=null){hits[location]=cached;_recent[location]=cached;}
      }
      final ordered=offsets.toList()..sort((a,b)=>a.$1.compareTo(b.$1));
      if(hits.length==ordered.length)return [for(final key in ordered)hits[key]!];
      final file=await _records(directory).open();
      try{
        final length=await file.length(),result=<OfflineAnimeIdentity>[];
        var position=0;
        for(final location in ordered){
          if(hits[location] case final row?){result.add(row);continue;}
          if(location.$1+location.$2>length)return const [];
          if(position!=location.$1)await file.setPosition(location.$1);
          final raw=await file.read(location.$2);
          if(raw.length!=location.$2)return const [];
          position=location.$1+location.$2;
          final row=OfflineAnimeIdentity.decode(jsonDecode(utf8.decode(raw)));
          if(row!=null){
            result.add(row);
            if(location.$2<=32768)_recent[location]=row;
            while(_recent.length>maxRecent){_recent.remove(_recent.keys.first);}
          }
        }
        return result;
      }finally{await file.close();}
    }catch(_){return const [];}
  }
  Future<OfflineAnimeIdentity?> byId(String provider,int id)async{
    if(!const {'anilist','mal','anidb'}.contains(provider)||id<=0)return null;
    final rows=await lookup(['$provider:$id']);
    return rows.length==1&&rows.single.id(provider)==id?rows.single:null;
  }

  /// Exact alias + independent date/completed count is strong. Source hints
  /// cannot disambiguate an otherwise ambiguous title.
  Future<OfflineIdentityMatch?> resolve(String title,{int? year,int? count,int? hint,
      String? type,int? verifiedId,Iterable<String> altTitles=const [],int? malId})async{
    final exact=OfflineAnimeIdentity.key(title);
    if(exact.isEmpty||title.length>1024)return null;
    final suffix=RegExp(r'\s*[\[(](19\d{2}|20\d{2})[\])]\s*$').firstMatch(title);
    final suffixYear=int.tryParse(suffix?.group(1)??'');
    if(year!=null&&suffixYear!=null&&year!=suffixYear)return null;
    year??=suffixYear;
    final keys=<String>{'title:$exact',
      if(suffix!=null)'title:'+OfflineAnimeIdentity.key(title.substring(0,suffix.start)),
      if(verifiedId!=null)'anilist:$verifiedId',
      if(malId!=null)'mal:$malId',
      for(final name in altTitles.take(8))
        if(name.trim().isNotEmpty&&name.length<=240)'title:'+OfflineAnimeIdentity.key(name)};
    final rows=await lookup(keys);
    final matches=rows.where((r){
      if(r.anilist==null||r.mal==null&&r.anidb==null)return false;
      if(year!=null&&r.year!=null&&year!=r.year)return false;
      if(count!=null&&r.episodes!=null&&count!=r.episodes&&
         !(r.status=='ONGOING'&&count<=r.episodes!))return false;
      if(type!=null&&r.type!=type)return false;
      if(verifiedId!=null&&r.anilist!=verifiedId)return false;
      return r.aliases.any((a)=>keys.contains('title:'+OfflineAnimeIdentity.key(a)));
    }).toList();
    if(matches.isEmpty)return null;
    int score(OfflineAnimeIdentity row)=>40+
      (verifiedId!=null&&verifiedId==row.anilist?100:0)+
      (year!=null&&year==row.year?30:0)+
      (count!=null&&row.episodes!=null&&
        (row.status=='FINISHED'&&count==row.episodes||row.status=='ONGOING'&&count<=row.episodes!)?25:0)+
      (type!=null&&type==row.type?20:0);
    matches.sort((a,b)=>score(b).compareTo(score(a)));
    if(matches.length>1&&score(matches.first)-score(matches[1])<25)return null;
    final r=matches.first;
    if(hint!=null&&hint!=r.anilist||malId!=null&&r.mal!=null&&malId!=r.mal)return null;
    final confirmed=verifiedId!=null&&verifiedId==r.anilist;
    final strong=(year!=null&&year==r.year)||(count!=null&&count==r.episodes&&r.status=='FINISHED');
    return OfflineIdentityMatch(r,confirmed?IdentityConfidence.confirmed:
      strong?IdentityConfidence.strong:IdentityConfidence.probable);
  }
}
