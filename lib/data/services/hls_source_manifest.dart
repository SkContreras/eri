import 'package:jiruhub/data/services/source_quality.dart';

class HlsSourceVariant {
  const HlsSourceVariant(this.uri,this.quality,this.independent);
  final Uri uri;
  final StreamQuality quality;
  /// Only safe to select directly if the master has no external renditions,
  /// session keys, variable definitions or steering. Same-origin is required
  /// unless the parser's caller validates each cross-origin transfer itself.
  final bool independent;
}
class HlsSourceManifest {
  HlsSourceManifest(this.master,List<HlsSourceVariant> variants):variants=List.unmodifiable(variants);
  final Uri master;
  final List<HlsSourceVariant> variants;
  static const maxBytes=256*1024,maxVariants=64;
  static Map<String,String>? _attributes(String raw){
    final values=<String,String>{};
    var i=0;
    while(i<raw.length){
      final match=RegExp(r'[A-Z0-9-]+=').matchAsPrefix(raw,i);
      if(match==null)return null;
      final key=match.group(0)!.substring(0,match.group(0)!.length-1);
      i=match.end;
      String value;
      if(i<raw.length&&raw[i]=='"'){
        final end=raw.indexOf('"',i+1);
        if(end<0)return null;
        value=raw.substring(i+1,end);i=end+1;
      }else{
        final end=raw.indexOf(',',i);
        value=raw.substring(i,end<0?raw.length:end).trim();
        i=end<0?raw.length:end;
      }
      if(values.containsKey(key)||value.isEmpty)return null;
      values[key]=value;
      if(i==raw.length)break;
      if(raw[i]!=',')return null;
      i++;
      while(i<raw.length&&raw[i]==' '){i++;}
      if(i==raw.length)return null;
    }
    return values;
  }
  static bool httpUri(Uri uri)=>const {'http','https'}.contains(uri.scheme)&&uri.host.isNotEmpty&&uri.userInfo.isEmpty;
  static bool sameOrigin(Uri a,Uri b)=>a.scheme==b.scheme&&a.host==b.host&&a.port==b.port;
  static HlsSourceManifest? parse(String raw,Uri master,{bool allowCrossOriginVariants=false}){
    if(raw.length>maxBytes||!httpUri(master))return null;
    final lines=raw.replaceFirst('\uFEFF','').split('\n').map((l)=>l.trim()).toList();
    if(lines.isEmpty||lines.first!='#EXTM3U')return null;
    final variants=<HlsSourceVariant>[];
    final external=lines.any((l)=>l.startsWith('#EXT-X-MEDIA:')||l.startsWith('#EXT-X-SESSION-KEY:')||
      l.startsWith('#EXT-X-DEFINE:')||l.startsWith('#EXT-X-CONTENT-STEERING:'));
    Map<String,String>? pending;
    final seen=<Uri>{};
    for(final line in lines.skip(1)){
      if(line.startsWith('#EXT-X-STREAM-INF:')){
        pending=_attributes(line.substring('#EXT-X-STREAM-INF:'.length));
        continue;
      }
      if(line.isEmpty||line.startsWith('#'))continue;
      final a=pending;pending=null;
      if(a==null)continue;
      Uri uri;
      try{uri=master.resolve(line);}catch(_){continue;}
      if(!httpUri(uri)||!seen.add(uri))continue;
      final resolution=RegExp(r'^(\d{1,5})x(\d{1,5})$',caseSensitive:false).firstMatch(a['RESOLUTION']??'');
      final width=StreamQuality.boundedInt(int.tryParse(resolution?.group(1)??''),7680),
        height=StreamQuality.boundedInt(int.tryParse(resolution?.group(2)??''),4320);
      final bandwidth=StreamQuality.boundedInt(int.tryParse(a['BANDWIDTH']??''),200000000);
      if(bandwidth==null)continue; // BANDWIDTH is mandatory in a master variant.
      final avg=StreamQuality.boundedInt(int.tryParse(a['AVERAGE-BANDWIDTH']??''),bandwidth);
      final codecs=a['CODECS'],range=a['VIDEO-RANGE'];
      final hasAudio=a.containsKey('AUDIO')||RegExp(r'(?:mp4a|ac-3|ec-3|opus|flac)',caseSensitive:false).hasMatch(codecs??'');
      final q=StreamQuality(width:width,height:height,bandwidth:bandwidth,averageBandwidth:avg,
        fps:StreamQuality.boundedDouble(double.tryParse(a['FRAME-RATE']??''),240),
        codec:StreamQuality.codecFamily(codecs),videoRange:const {'SDR','PQ','HLG'}.contains(range)?range:null,
        hasAudio:hasAudio?true:null,hasSubtitles:a.containsKey('SUBTITLES')?true:null);
      // Audio-only variants must never win the low-data video mode.
      if(height==null&&width==null&&q.codec==null)continue;
      final safe=!external&&(allowCrossOriginVariants||sameOrigin(master,uri))&&!a.containsKey('AUDIO')&&!a.containsKey('VIDEO')&&
        !a.containsKey('SUBTITLES')&&(a['CLOSED-CAPTIONS']==null||a['CLOSED-CAPTIONS']=='NONE')&&
        !line.contains(r'{$');
      variants.add(HlsSourceVariant(uri,q,safe));
      if(variants.length>=maxVariants)break;
    }
    return HlsSourceManifest(master,variants);
  }

  HlsSourceVariant? best(SourceMode mode,{bool independentOnly=false}){
    final eligible=variants.where((v)=>!independentOnly||v.independent).toList();
    if(eligible.isEmpty)return null;
    eligible.sort((a,b){
      if(mode==SourceMode.data){
        return (a.quality.bitrate??200000001).compareTo(b.quality.bitrate??200000001);
      }
      return SourceScore.imageScore(b.quality.height,b.quality)
        .compareTo(SourceScore.imageScore(a.quality.height,a.quality));
    });
    return eligible.first;
  }
  HlsSourceVariant? preferredVariant(SourceMode mode){
    if(mode!=SourceMode.quality&&mode!=SourceMode.data)return null;
    final chosen=best(mode);
    // Do not silently choose a different cut/audio or different CDN just to
    // enforce a profile. Keep adaptive master when direct selection is unsafe.
    return chosen?.independent==true?chosen:null;
  }
  StreamQuality? qualityFor(Uri? selected,int? height,int? width){
    if(height==null)return null;
    final matches=variants.where((v)=>v.quality.height==height&&
      (width==null||v.quality.width==width)&&(selected==null||v.uri==selected)).toList();
    // Equal-resolution variants can have different codec/bitrate. Without
    // knowing which one was decoded, those values remain unknown.
    return matches.length==1?matches.single.quality:null;
  }
}
