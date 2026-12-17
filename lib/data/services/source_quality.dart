import 'dart:math' as math;

enum SourceMode { auto, quality, stability, data, favorite, manual }

/// Manifest metadata is an advertised capability, not a decoded-frame or
/// perceptual-quality measurement. BANDWIDTH is aggregate video/audio bitrate.
class StreamQuality {
  const StreamQuality({this.width,this.height,this.bandwidth,this.averageBandwidth,
    this.fps,this.codec,this.videoRange,this.hasAudio,this.hasSubtitles});
  final int? width,height,bandwidth,averageBandwidth;
  final double? fps;
  final String? codec,videoRange;
  final bool? hasAudio,hasSubtitles;
  int? get bitrate=>averageBandwidth??bandwidth;
  double? get mbPerHour=>bitrate==null?null:bitrate!*3600/8/1000000;
  static int? boundedInt(Object? v,int max)=>v is int&&v>0&&v<=max?v:null;
  static double? boundedDouble(Object? v,double max)=>v is num&&v.isFinite&&v>0&&v<=max?v.toDouble():null;
  static String? codecFamily(String? value){
    if(value==null)return null;
    for(final token in value.toLowerCase().split(',')){
      final name=token.trim().split('.').first;
      if(const {'avc1','avc3','h264'}.contains(name))return 'H.264';
      if(const {'hev1','hvc1','hevc','h265','dvh1','dvhe'}.contains(name))return 'HEVC';
      if(const {'av01','av1'}.contains(name))return 'AV1';
      if(const {'vp09','vp9'}.contains(name))return 'VP9';
      if(const {'vp08','vp8'}.contains(name))return 'VP8';
    }
    return null;
  }
  static StreamQuality? decode(Object? raw){
    if(raw is! Map<Object?,Object?>)return null;
    final c=raw['codec'],range=raw['range'],audio=raw['audio'],subs=raw['subs'];
    return StreamQuality(width:boundedInt(raw['width'],7680),height:boundedInt(raw['height'],4320),
      bandwidth:boundedInt(raw['bandwidth'],200000000),averageBandwidth:boundedInt(raw['average'],200000000),
      fps:boundedDouble(raw['fps'],240),codec:c is String&&const {'H.264','HEVC','AV1','VP9','VP8'}.contains(c)?c:null,
      videoRange:range is String&&const {'SDR','PQ','HLG'}.contains(range)?range:null,
      hasAudio:audio is bool?audio:null,hasSubtitles:subs is bool?subs:null);
  }
  Map<String,Object?> toJson()=>{'width':width,'height':height,'bandwidth':bandwidth,
    'average':averageBandwidth,'fps':fps,'codec':codec,'range':videoRange,'audio':hasAudio,'subs':hasSubtitles};
  bool matches(int? w, int? h) =>
      w != null && w > 0 && h != null && h > 0 && width == w && height == h;

  static String formatFps(double fps) =>
      '${fps.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '')} fps';

  static String formatRate(int bits) {
    if (bits < 1000) return '$bits b/s';
    return bits < 1000000
        ? '${(bits / 1000).toStringAsFixed(1)} kb/s'
        : '${(bits / 1000000).toStringAsFixed(2)} Mb/s';
  }

  String get label=>[
    if(height!=null)'${height}p',
    if(bitrate!=null)formatRate(bitrate!),
    if(codec!=null)codec!,
    if(fps!=null)formatFps(fps!),
    if(videoRange!=null&&videoRange!='SDR')videoRange!,
  ].join(' · ');
}

class SourceObservation {
  const SourceObservation({this.height,this.width,this.attempts=0,num successes=0,this.startMs,
    this.updatedAt=0,this.qualityAt=0,this.stream,this.playedMs=0,this.bufferMs=0,
    this.interruptions=0,num runtimeFailures=0,
    this.frames=0,this.dropped=0,this.failureStreak=0})
      : _starts = successes, _failures = runtimeFailures;
  final int? height,width,startMs;
  final int attempts,updatedAt,qualityAt,playedMs,bufferMs,interruptions;
  // Keep fractional weights through persistence. Rounding each 99/100
  // update pins both good and bad sources near 50% indefinitely.
  final num _starts, _failures;
  int get successes => _starts.round();
  int get runtimeFailures => _failures.round();
  final StreamQuality? stream;
  final int frames, dropped, failureStreak;
  double get reliability {
    final opening=(_starts+2)/(attempts+4);
    // No playback samples must not be interpreted as perfect stability.
    final ratio=playedMs+bufferMs==0 ? .5:1-bufferMs/(playedMs+bufferMs);
    final survival=(_starts-_failures+2)/(_starts+4);
    // Ignore tiny startup samples and engines without a dropped-frame count.
    final loss=frames<120?0.0:(dropped/frames).clamp(0.0,.25);
    return (.55*opening+.30*ratio+.15*survival-loss).clamp(0.0,1.0).toDouble();
  }
  double? get bufferRatio=>playedMs+bufferMs==0?null:bufferMs/(playedMs+bufferMs);
  SourceObservation fresh(int now,{int maxAgeMs=2592000000}){
    if(updatedAt<=0||now<updatedAt||now-updatedAt>maxAgeMs)return const SourceObservation();
    final measuredAt=qualityAt>0?qualityAt:updatedAt;
    if(now-measuredAt<=maxAgeMs&&now>=measuredAt)return this;
    return SourceObservation(attempts:attempts,successes:_starts,startMs:startMs,updatedAt:updatedAt,
      playedMs:playedMs,bufferMs:bufferMs,interruptions:interruptions,runtimeFailures:_failures,
      frames:frames,dropped:dropped,failureStreak:failureStreak);
  }
  static SourceObservation decode(Object? raw){
    if(raw is! Map<Object?,Object?>)return const SourceObservation();
    int counter(String key,int cap){final v=raw[key];return v is int?v.clamp(0,cap).toInt():0;}
    num weight(String key, num cap) {
      final value = raw['${key}Weight'] ?? raw[key];
      return value is num && value.isFinite ? value.clamp(0, cap) : 0;
    }
    final attempts=counter('attempts',1000),successes=weight('successes',attempts),at=counter('at',9999999999999);
    final frames=counter('frames',100000000);
    final height = StreamQuality.boundedInt(raw['height'], 4320);
    final width = StreamQuality.boundedInt(raw['width'], 7680);
    final stream = StreamQuality.decode(raw['stream']);
    return SourceObservation(height:height,width:width,attempts:attempts,successes:successes,
      startMs:StreamQuality.boundedInt(raw['startMs'],120000),updatedAt:at,qualityAt:counter('qualityAt',9999999999999),
      stream:stream?.matches(width, height)==true?stream:null,playedMs:counter('playedMs',360000000),
      bufferMs:counter('bufferMs',360000000),interruptions:counter('interruptions',100000),
      runtimeFailures:weight('runtimeFailures',successes),frames:frames,
      dropped:counter('dropped',frames),failureStreak:counter('failureStreak',10));
  }
  Map<String,Object?> toJson()=>{'height':height,'width':width,'attempts':attempts,'successes':successes,
    'startMs':startMs,'at':updatedAt,'qualityAt':qualityAt,'stream':stream?.toJson(),
    'playedMs':playedMs,'bufferMs':bufferMs,'interruptions':interruptions,'runtimeFailures':runtimeFailures,
    'frames':frames,'dropped':dropped,'failureStreak':failureStreak,
    if (_starts != successes) 'successesWeight': _starts,
    if (_failures != runtimeFailures) 'runtimeFailuresWeight': _failures,
  };
  SourceObservation record(PlaybackQualityResult sample,int now){
    final retain=attempts>=100?99:attempts;
    num weight(num n) => attempts > retain ? n * retain / attempts : n;
    int decay(int n) => weight(n).round();
    final h=sample.success?StreamQuality.boundedInt(sample.height,4320):null;
    final w=sample.success?StreamQuality.boundedInt(sample.width,7680):null;
    final latency=sample.success?StreamQuality.boundedInt(sample.startMs,120000):null;
    final measuredAt=qualityAt>0?qualityAt:height!=null?updatedAt:0;
    return SourceObservation(height:h??height,width:h!=null?w:width,
      qualityAt:h!=null?now:measuredAt,
      // Only keep declared variant details when the actual dimensions match.
      stream:h!=null?(sample.stream?.matches(w, h)==true?sample.stream:null):stream,
      attempts:retain+1,successes:weight(_starts)+(sample.success?1:0),
      startMs:latency==null?startMs:startMs==null?latency:((startMs!*3+latency)/4).round(),
      updatedAt:now,playedMs:(decay(playedMs)+sample.playedMs).clamp(0,360000000).toInt(),
      bufferMs:(decay(bufferMs)+sample.bufferMs).clamp(0,360000000).toInt(),
      interruptions:(decay(interruptions)+sample.interruptions).clamp(0,100000).toInt(),
      frames:(decay(frames)+sample.frames).clamp(0,100000000).toInt(),
      dropped:(decay(dropped)+sample.dropped).clamp(0,100000000).toInt(),
      failureStreak:sample.failed?math.min(10,failureStreak+1):0,
      runtimeFailures:weight(_failures)+(sample.success&&sample.failed?1:0));
  }
}

class PlaybackQualityResult {
  const PlaybackQualityResult({required this.success,this.failed=false,this.height,this.width,this.startMs,
    this.stream,this.playedMs=0,this.bufferMs=0,this.interruptions=0,this.frames=0,this.dropped=0});
  final bool success,failed;
  final int? height,width,startMs;
  final StreamQuality? stream;
  final int playedMs,bufferMs,interruptions,frames,dropped;
}

/// One actual playback attempt. Opening a URL is not a success: the video
/// must advance. A user pause, seek, abandoned startup or app suspension
/// is not a network failure. All timing is monotonic and caller-supplied.
class PlaybackQualitySession {
  PlaybackQualitySession({this.extractionMs=0});
  final int extractionMs;
  int? _lastTick,_lastPosition,_startMs,_height,_width;
  // Last advancing frame, even if mpv has already cleared its video state.
  int? get sampledWidth => _width;
  int? get sampledHeight => _height;
  int _played=0,_buffer=0,_interruptions=0,_ignoreUntil=0;
  bool _buffering=false,_failed=false;
  void seek(int now){_ignoreUntil=now+3000;_lastPosition=null;_buffering=false;}
  void fail(){_failed=true;}
  void tick({required int now,required int positionMs,required bool playing,required bool buffering,
    required bool eligible,int? height,int? width,double speed=1}){
    final elapsed=_lastTick==null?0:now-_lastTick!,prior=_lastPosition;
    _lastTick=now;_lastPosition=positionMs;
    if(!eligible||now<_ignoreUntil||elapsed<=0||elapsed>2500||!playing){
      _buffering=false;return;
    }
    if(buffering){
      if(_startMs!=null){
        _buffer+=elapsed;
        if(!_buffering)_interruptions++;
        _buffering=true;
      }
      return;
    }
    _buffering=false;
    final delta=prior==null?0:positionMs-prior;
    if(delta<=0||delta>elapsed*math.max(1.0,speed)+2000||height==null||height<=0||height>4320)return;
    _startMs??=math.max(1,now+extractionMs);
    _played+=elapsed;
    _height=height;_width=width;
  }
  PlaybackQualityResult? finish({StreamQuality? stream}){
    if(_startMs==null&&!_failed)return null;
    return PlaybackQualityResult(success:_startMs!=null,failed:_failed,height:_height,width:_width,
      startMs:_startMs,playedMs:_played,bufferMs:_buffer,interruptions:_interruptions,stream:stream);
  }
}

/// Scores are heuristic decision aids, not PSNR/VMAF or a promise of quality.
class SourceScore {
  const SourceScore({required this.image,required this.stability,required this.speed,
    required this.coverage,required this.audio,required this.economy});
  final double image,stability,speed,coverage,audio,economy;
  double value(SourceMode mode)=>switch(mode){
    SourceMode.quality=>.85*image+.10*stability+.03*speed+.02*audio,
    SourceMode.stability=>.15*image+.65*stability+.15*speed+.05*coverage,
    SourceMode.data=>.65*economy+.25*stability+.10*speed,
    _=>.40*image+.25*stability+.15*speed+.10*coverage+.10*audio,
  };
  static double imageScore(int? height,StreamQuality? stream){
    final h=height??stream?.height;
    if(h==null)return .45;
    final resolution=(math.log(1+h/240)/math.log(10)).clamp(0.0,1.0).toDouble();
    final bitrate=stream?.bitrate,w=stream?.width;
    var density=.5;
    // Codec factors are deliberately modest; compression settings and the
    // original master determine actual fidelity, which we cannot infer.
    if(bitrate!=null&&w!=null&&stream?.height==h){
      final factor=switch(stream?.codec){'AV1'=>1.35,'HEVC'=>1.25,'VP9'=>1.20,_=>1.0};
      density=(bitrate*factor/(w*h*(stream?.fps??24))/.12).clamp(0.0,1.0).toDouble();
    }
    final fps=stream?.fps;
    final motion=fps==null ? .75:(fps/30).clamp(0.0,1.0).toDouble();
    return .78*resolution+.17*density+.05*motion;
  }
  factory SourceScore.evaluate(SourceObservation history,{StreamQuality? advertised,
      int? extractionMs,double coverage=.5,bool knownAudio=false}){
    // Current per-episode metadata supersedes a provider-wide historical image.
    final stream=advertised??history.stream;
    final height=advertised?.height??history.height;
    final audio=knownAudio||stream?.hasAudio==true||stream?.hasSubtitles==true ? .85:.5;
    final bits=stream?.bitrate;
    final economy=bits!=null?1/(1+bits/2500000):height!=null
      ?(1-height/2160).clamp(.15,.85).toDouble():.45;
    final latency=history.startMs??extractionMs;
    return SourceScore(image:imageScore(height,stream),stability:history.reliability,
      speed:latency==null ? .5:1/(1+latency/3000),
      coverage:coverage.isFinite?coverage.clamp(0.0,1.0).toDouble():.5,
      audio:audio,economy:economy);
  }
}
