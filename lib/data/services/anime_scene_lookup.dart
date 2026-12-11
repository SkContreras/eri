import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

class SceneLookupFailure implements Exception {
  const SceneLookupFailure(this.code);
  final String code;
}

const sceneInputLimit = 24 * 1024 * 1024;
const sceneUploadLimit = 4 * 1024 * 1024;
const sceneClipLimit = 250 * 1024 * 1024;

void checkSceneCancellation(CancelToken token) {
  if (token.isCancelled) throw const SceneLookupFailure('cancelled');
}

/// Decode and resize locally, stripping file metadata and animation.
Future<Uint8List> normalizeSceneImage(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > sceneInputLimit) {
    throw const SceneLookupFailure('imageSize');
  }
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width=descriptor.width,height=descriptor.height;
    if (width<=0 || height<=0 || width>16384 || height>16384 ||
        width*height>32000000) {
      throw const SceneLookupFailure('imageSize');
    }
    final scale=math.min(1.0,960/math.max(width,height));
    codec=await descriptor.instantiateCodec(
      targetWidth:math.max(1,(width*scale).round()).toInt(),
      targetHeight:math.max(1,(height*scale).round()).toInt());
    image=(await codec.getNextFrame()).image;
    final data=await image.toByteData(format:ui.ImageByteFormat.png);
    if (data==null || data.lengthInBytes>sceneUploadLimit) {
      throw const SceneLookupFailure('imageSize');
    }
    return Uint8List.fromList(data.buffer.asUint8List(data.offsetInBytes,data.lengthInBytes));
  } on SceneLookupFailure {
    rethrow;
  } catch (_) {
    throw const SceneLookupFailure('invalidImage');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

Future<Uint8List> readSceneImage(String path) async {
  final file=File(path);
  if (await FileSystemEntity.type(path,followLinks:false)!=FileSystemEntityType.file) {
    throw const SceneLookupFailure('invalidImage');
  }
  if (await file.length()>sceneInputLimit) throw const SceneLookupFailure('imageSize');
  final bytes=BytesBuilder(copy:false);
  await for(final chunk in file.openRead()){
    if(bytes.length+chunk.length>sceneInputLimit)throw const SceneLookupFailure('imageSize');
    bytes.add(chunk);
  }
  return normalizeSceneImage(bytes.takeBytes());
}

class SceneMatch {
  const SceneMatch({required this.anilistId,required this.title,
    required this.romaji,required this.episode,required this.from,
    required this.to,required this.similarity,this.preview,this.agreement=1,
    this.nativeTitle='',this.synonyms=const [],this.episodeIsAmbiguous=false});
  final int anilistId;
  final String title,romaji,nativeTitle;
  final List<String> synonyms;
  final String? episode;
  /// A batch/range or special label is not an exact numbered episode.
  final bool episodeIsAmbiguous;
  final double from,to,similarity;
  final Uri? preview;
  /// Distinct submitted frames supporting the candidate, not a probability.
  final int agreement;
  String get searchTitle => romaji.isNotEmpty?romaji:title;
  List<String> get searchAliases {
    final seen=<String>{}, result=<String>[];
    for(final value in [romaji,title,nativeTitle,...synonyms]) {
      final text=_text(value);
      if(text!=null&&seen.add(text.toLowerCase()))result.add(text);
    }
    return List.unmodifiable(result);
  }
  (int,String?) get key => (anilistId,episode);
  SceneMatch withAgreement(int value)=>SceneMatch(anilistId:anilistId,title:title,
    romaji:romaji,episode:episode,from:from,to:to,similarity:similarity,
    preview:preview,agreement:value,nativeTitle:nativeTitle,synonyms:synonyms,
    episodeIsAmbiguous:episodeIsAmbiguous);
}

String? _text(Object? v,{int max=250}) {
  if(v is! String)return null;
  final s=v.trim();
  if(s.isEmpty||s.length>max||s.contains(RegExp(r'[\x00-\x1f\x7f]')))return null;
  return s;
}

String? _episode(Object? v) {
  if(v is num && v.isFinite && v>=0 && v<=100000) {
    return v==v.roundToDouble()?v.toInt().toString():v.toString();
  }
  return _text(v,max:40);
}

({String? label,bool ambiguous}) _sceneEpisode(Map<Object?,Object?> row) {
  final raw=row['episode'];
  String? label;
  if(raw is List) {
    final parts=raw.take(8).map(_episode).whereType<String>().toSet();
    label=parts.isEmpty?null:parts.join(', ');
  }else{
    label=_episode(raw);
  }
  final parsed=label==null?null:double.tryParse(label);
  final number=parsed!=null&&parsed.isFinite&&parsed>=0&&parsed<=100000?parsed:null;
  final start=row['episode_start'],end=row['episode_end'];
  final startLabel=start is num?_episode(start):null;
  final endLabel=end is num?_episode(end):null;
  if(startLabel!=null&&endLabel!=null) {
    if(start!=end)return (label:'$startLabel–$endLabel',ambiguous:true);
    if(label==null)return (label:startLabel,ambiguous:raw is List);
  }
  final conflict=(startLabel!=null&&number!=start)||(endLabel!=null&&number!=end);
  return (label:label,ambiguous:raw is List||conflict||(label!=null&&number==null));
}

Uri? scenePreviewUri(Object? value) {
  if(value is! String||value.length>2048)return null;
  final u=Uri.tryParse(value);
  if(u==null||u.scheme!='https'||u.host!='api.trace.moe'||u.port!=443||
      u.userInfo.isNotEmpty||u.hasFragment||!u.path.startsWith('/image/'))return null;
  return u;
}

/// Unknown/adult classifications are omitted before rendering previews.
List<SceneMatch> parseSceneMatches(Object? data) {
  if(data is! Map||data['result'] is! List)throw const SceneLookupFailure('providerResponse');
  final rows=data['result'] as List;
  if(rows.isEmpty&&data['error'] is String&&(data['error'] as String).trim().isNotEmpty) {
    throw const SceneLookupFailure('providerResponse');
  }
  final matches=<(int,String?),SceneMatch>{};
  for(final row in rows.take(30)) {
    if(row is! Map)continue;
    final media=row['anilist'];
    if(media is! Map||media['isAdult']!=false)continue;
    final id=media['id'],titles=media['title'];
    final score=row['similarity'],from=row['from'],to=row['to'];
    if(id is! int||id<=0||titles is! Map||
        score is! num||!score.isFinite||score<0||score>1||
        from is! num||!from.isFinite||from<0||from>86400||
        to is! num||!to.isFinite||to<from||to>86400)continue;
    final romaji=_text(titles['romaji'])??'';
    final title=_text(titles['english'])??_text(titles['romaji'])??_text(titles['native']);
    if(title==null)continue;
    final episode=_sceneEpisode(row);
    final aliases=media['synonyms'];
    final match=SceneMatch(anilistId:id,title:title,romaji:romaji,episode:episode.label,
      from:from.toDouble(),to:to.toDouble(),similarity:score.toDouble(),
      preview:scenePreviewUri(row['image']),agreement:score>=.87?1:0,
      nativeTitle:_text(titles['native'])??'',
      synonyms:List.unmodifiable(aliases is List
        ?aliases.take(20).map((value)=>_text(value)).whereType<String>():<String>[]),
      episodeIsAmbiguous:episode.ambiguous);
    final prior=matches[match.key];
    if(prior==null||match.similarity>prior.similarity)matches[match.key]=match;
  }
  return matches.values.toList()..sort((a,b)=>b.similarity.compareTo(a.similarity));
}

/// Count distinct frames, not repeated hits within one response.
List<SceneMatch> combineSceneMatches(Iterable<List<SceneMatch>> frames) {
  final best=<(int,String?),SceneMatch>{}, votes=<(int,String?),int>{};
  for(final frame in frames) {
    final supported=<(int,String?)>{};
    for(final match in frame) {
      final previous=best[match.key];
      if(previous==null||match.similarity>previous.similarity)best[match.key]=match;
      if(match.similarity>=.87)supported.add(match.key);
    }
    for(final key in supported) {votes[key]=(votes[key]??0)+1;}
  }
  final result=best.values.map((m)=>m.withAgreement(votes[m.key]??0)).toList();
  result.sort((a,b){
    final credibleA=a.similarity>=.90,credibleB=b.similarity>=.90;
    if(credibleA!=credibleB)return credibleA?-1:1;
    if(credibleA){
      final count=b.agreement.compareTo(a.agreement);
      if(count!=0)return count;
    }
    return b.similarity.compareTo(a.similarity);
  });
  return result.take(8).toList(growable:false);
}

class SceneSearchResult {
  const SceneSearchResult(this.matches,this.searchedFrames,this.requestedFrames,{this.warning});
  final List<SceneMatch> matches;
  final int searchedFrames,requestedFrames;
  final String? warning;
}

typedef SceneLookupTransport=Future<Object?> Function(Uint8List image,CancelToken token);

/// Dedicated client: no playback cookies, account tokens or image logs.
class AnimeSceneLookup {
  AnimeSceneLookup({SceneLookupTransport? transport,DateTime Function()? clock,
      HttpClientAdapter? httpClientAdapter})
    : _transport=transport,_clock=clock??DateTime.now {
    if(httpClientAdapter!=null)_dio.httpClientAdapter=httpClientAdapter;
  }
  final SceneLookupTransport? _transport;
  final DateTime Function() _clock;
  final _cache=LinkedHashMap<String,({DateTime at,List<SceneMatch> matches})>();
  final _dio=Dio(BaseOptions(connectTimeout:const Duration(seconds:12),
    sendTimeout:const Duration(seconds:20),receiveTimeout:const Duration(seconds:25),
    followRedirects:false,maxRedirects:0));
  bool _active=false,_closed=false;
  CancelToken? _activeToken;

  Future<Object?> _post(Uint8List image,CancelToken token) async {
    try {
      final response=await _dio.post<ResponseBody>(
        'https://api.trace.moe/search?anilistInfo&cutBorders=1',
        data:image,cancelToken:token,
        options:Options(contentType:'image/png',responseType:ResponseType.stream,
          headers:{Headers.contentLengthHeader:image.length},
          validateStatus:(status)=>status!=null));
      final code=response.statusCode??0;
      final stream=response.data?.stream;
      if(stream==null)throw const SceneLookupFailure('providerResponse');
      if(code!=200){
        final sub=stream.listen((_){});await sub.cancel();
        if(code==402||code==429)throw const SceneLookupFailure('quota');
        if(code==400||code==413)throw const SceneLookupFailure('invalidImage');
        throw const SceneLookupFailure('providerUnavailable');
      }
      final body=BytesBuilder(copy:false);
      await for(final chunk in stream.timeout(const Duration(seconds:25))){
        checkSceneCancellation(token);
        if(body.length+chunk.length>2*1024*1024) {
          throw const SceneLookupFailure('providerResponse');
        }
        body.add(chunk);
      }
      return jsonDecode(utf8.decode(body.takeBytes()));
    } on SceneLookupFailure {rethrow;}
    on TimeoutException {
      checkSceneCancellation(token);
      throw const SceneLookupFailure('timeout');
    }
    on DioException catch(e) {
      checkSceneCancellation(token);
      throw SceneLookupFailure(e.type==DioExceptionType.connectionTimeout||
        e.type==DioExceptionType.receiveTimeout||e.type==DioExceptionType.sendTimeout
        ?'timeout':'network');
    } catch(_) {
      checkSceneCancellation(token);
      throw const SceneLookupFailure('providerResponse');
    }
  }

  Future<SceneSearchResult> search(List<Uint8List> images,CancelToken callerToken,
      {void Function(int done,int total)? onProgress}) async {
    if(_closed)throw const SceneLookupFailure('cancelled');
    if(_active)throw const SceneLookupFailure('busy');
    checkSceneCancellation(callerToken);
    if(images.isEmpty||images.length>3||images.any((b)=>b.isEmpty||b.length>sceneUploadLimit)){
      throw const SceneLookupFailure('imageSize');
    }
    _active=true;
    // Own the request token so closing this client cannot cancel unrelated work
    // sharing the caller's token. Forward user cancellation while this run lives.
    final token=CancelToken();
    _activeToken=token;
    unawaited(callerToken.whenCancel.then((reason){
      if(identical(_activeToken,token)&&!token.isCancelled)token.cancel(reason);
    }));
    void checkActive() {
      if(_closed)throw const SceneLookupFailure('cancelled');
      checkSceneCancellation(callerToken);
      checkSceneCancellation(token);
    }
    try {
      final unique=<String,Uint8List>{};
      for(final bytes in images){unique.putIfAbsent(sha256.convert(bytes).toString(),()=>bytes);}
      final results=<List<SceneMatch>>[];
      String? warning;
      onProgress?.call(0,unique.length);
      for(final row in unique.entries){
        checkActive();
        try{
          final cached=_cache.remove(row.key);
          final List<SceneMatch> matches;
          final age=cached==null?null:_clock().difference(cached.at);
          if(cached!=null&&age!=null&&!age.isNegative&&age<const Duration(minutes:2)){
            matches=cached.matches;
            _cache[row.key]=cached;
          }else{
            final data=await (_transport??_post)(row.value,token);
            checkActive();
            matches=List.unmodifiable(parseSceneMatches(data));
            _cache[row.key]=(at:_clock(),matches:matches);
            while(_cache.length>12){_cache.remove(_cache.keys.first);}
          }
          results.add(matches);
          onProgress?.call(results.length,unique.length);
        } on SceneLookupFailure catch(e){
          checkActive();
          if(results.isEmpty)rethrow;
          warning=e.code;
          break;
        }
      }
      checkActive();
      return SceneSearchResult(combineSceneMatches(results),results.length,unique.length,warning:warning);
    }finally{
      _activeToken=null;
      _active=false;
    }
  }

  void close(){
    _closed=true;
    _activeToken?.cancel('Scene lookup closed');
    _cache.clear();
    _dio.close(force:true);
  }
}

/// Desktop-only clip import, using locally installed FFmpeg. No network
/// inputs, playlist demuxers, shells or downloading of social-media links.
class AnimeSceneClip {
  static bool get supported=>Platform.isLinux||Platform.isWindows||Platform.isMacOS;
  static const extensions=['mp4','mov','m4v','webm','mkv'];

  static Future<Uint8List> _run(String executable,List<String> args,CancelToken token,
      {required int limit,required Duration timeout}) async {
    checkSceneCancellation(token);
    final Process process;
    try{
      process=await Process.start(executable,args,runInShell:false);
    } on ProcessException {throw const SceneLookupFailure('ffmpegMissing');}
    bool active=true;
    unawaited(token.whenCancel.then((_) {if(active)process.kill();}));
    if(token.isCancelled)process.kill();
    Future<Uint8List> readOutput() async{
      final bytes=BytesBuilder(copy:false);
      await for(final chunk in process.stdout){
        if(bytes.length+chunk.length>limit){
          process.kill();throw const SceneLookupFailure('invalidClip');
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    }
    try{
      final done=await Future.wait<Object?>([readOutput(),
        process.stderr.drain<void>().then<Object?>((_)=>null),
        process.exitCode.then((code){active=false;return code;})]).timeout(timeout);
      checkSceneCancellation(token);
      if(done[2]!=0)throw const SceneLookupFailure('invalidClip');
      return done[0] as Uint8List;
    } on TimeoutException{
      checkSceneCancellation(token);
      throw const SceneLookupFailure('clipTimeout');
    }finally{
      if(active)process.kill();
      active=false;
    }
  }

  static Future<List<Uint8List>> frames(String path,CancelToken token) async{
    if(!supported)throw const SceneLookupFailure('clipUnsupported');
    final file=File(path).absolute;
    if(await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file||
        await file.length()>sceneClipLimit)throw const SceneLookupFailure('clipSize');
    final extension=p.extension(file.path).toLowerCase();
    final format=switch(extension){
      '.mp4'||'.mov'||'.m4v'=>'mov',
      '.webm'||'.mkv'=>'matroska',
      _=>null,
    };
    if(format==null)throw const SceneLookupFailure('invalidClip');
    final flags=<String>['-v','error','-protocol_whitelist','file,pipe','-f',format,
      if(format=='mov')...['-enable_drefs','0','-use_absolute_path','0']];
    final output=await _run('ffprobe',[...flags,'-show_entries','format=duration',
      '-of','default=noprint_wrappers=1:nokey=1',file.path],token,
      limit:4096,timeout:const Duration(seconds:12));
    final seconds=double.tryParse(utf8.decode(output).trim());
    if(seconds==null||!seconds.isFinite||seconds<.1||seconds>180){
      throw const SceneLookupFailure('clipDuration');
    }
    final fractions=seconds<2?[.5]:[.15,.45,.75];
    final result=<Uint8List>[];
    for(final fraction in fractions){
      checkSceneCancellation(token);
      final image=await _run('ffmpeg',['-nostdin','-hide_banner',...flags,
        '-ss',(seconds*fraction).toStringAsFixed(3),'-threads','1','-i',file.path,
        '-map','0:v:0','-frames:v','1','-an','-sn','-dn','-vf',
        'scale=960:960:force_original_aspect_ratio=decrease','-map_metadata','-1',
        '-threads','1','-c:v','png','-f','image2pipe','pipe:1'],token,
        limit:sceneUploadLimit,timeout:const Duration(seconds:18));
      if(image.isNotEmpty)result.add(await normalizeSceneImage(image));
    }
    checkSceneCancellation(token);
    if(result.isEmpty)throw const SceneLookupFailure('invalidClip');
    return result;
  }
}
