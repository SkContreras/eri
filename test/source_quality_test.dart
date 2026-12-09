import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';

const master='''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=9000000,AVERAGE-BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="hvc1.1.6.L120.90,mp4a.40.2",FRAME-RATE=23.976,VIDEO-RANGE=PQ
high.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,AVERAGE-BANDWIDTH=1500000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",FRAME-RATE=24
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=96000,CODECS="mp4a.40.2"
audio.m3u8
''';
final uri=Uri.parse('https://example.test/path/master.m3u8');

void main(){
  test('HLS pairs variant URI with quoted codecs, average bitrate, FPS and HDR',(){
    final m=HlsSourceManifest.parse(master,uri)!;
    expect(m.variants.length,2);
    final high=m.best(SourceMode.quality)!;
    expect(high.uri.toString(),'https://example.test/path/high.m3u8');
    expect(high.quality.height,1080);
    expect(high.quality.codec,'HEVC');
    expect(high.quality.bitrate,6000000);
    expect(high.quality.fps,23.976);
    expect(high.quality.videoRange,'PQ');
    expect(high.quality.mbPerHour,2700);
    expect(m.preferredVariant(SourceMode.data)?.quality.height,720);
    expect(m.preferredVariant(SourceMode.auto),isNull);
  });
  test('external renditions, origins and audio-only variants cannot be locked',(){
    final separate=HlsSourceManifest.parse(master.replaceFirst('#EXTM3U',
      '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="English",URI="audio.m3u8"'),uri)!;
    expect(separate.preferredVariant(SourceMode.quality),isNull);
    expect(separate.best(SourceMode.quality)?.quality.height,1080);
    final cross=HlsSourceManifest.parse(master.replaceFirst('high.m3u8','https://other.test/high.m3u8'),uri)!;
    expect(cross.preferredVariant(SourceMode.quality),isNull);
    expect(cross.preferredVariant(SourceMode.data),isNotNull);
    expect(HlsSourceManifest.parse('#EXTM3U\n#EXTINF:10,\nsegment.ts',uri)?.variants,isEmpty);
  });
  test('metadata does not invent bitrate for an ambiguous decoded resolution',(){
    final m=HlsSourceManifest.parse(master.replaceFirst('1280x720','1920x1080'),uri)!;
    expect(m.qualityFor(null,1080,1920),isNull);
    expect(m.qualityFor(m.variants.first.uri,1080,1920)?.codec,'HEVC');
  });
  test('automatic, quality, stability and data scores use different evidence',(){
    const stable=SourceObservation(height:720,attempts:30,successes:30,startMs:500,playedMs:600000);
    const unstable=SourceObservation(height:1080,attempts:30,successes:8,startMs:10000,playedMs:30000,bufferMs:30000,runtimeFailures:6);
    final low=SourceScore.evaluate(stable,advertised:const StreamQuality(height:720,bandwidth:1500000));
    final high=SourceScore.evaluate(unstable,advertised:const StreamQuality(height:1080,bandwidth:6000000));
    expect(low.value(SourceMode.stability),greaterThan(high.value(SourceMode.stability)));
    expect(low.value(SourceMode.data),greaterThan(high.value(SourceMode.data)));
    expect(low.value(SourceMode.auto),greaterThan(high.value(SourceMode.auto)));
    expect(SourceScore.imageScore(1080,null),greaterThan(SourceScore.imageScore(720,null)));
    expect(SourceScore.evaluate(const SourceObservation()).image,.45);
  });
  test('actual progression counts once, pauses/seeks/cancel do not count as faults',(){
    final s=PlaybackQualitySession(extractionMs:300);
    void tick(int now,int position,{bool playing=true,bool buffering=false,bool eligible=true})=>s.tick(
      now:now,positionMs:position,playing:playing,buffering:buffering,eligible:eligible,height:1080,width:1920);
    tick(0,0);tick(1000,0,buffering:true);
    expect(s.finish(),isNull);
    tick(2000,1000);
    tick(3000,1000,buffering:true);tick(4000,1000,buffering:true);
    tick(5000,1000,playing:false);
    s.seek(5000);tick(6000,40000,buffering:true);tick(7000,40000,buffering:true);
    tick(8000,41000);
    s.fail();
    final sample=s.finish()!;
    expect(sample.success,true);expect(sample.failed,true);expect(sample.startMs,2300);
    expect(sample.bufferMs,2000);expect(sample.interruptions,1);expect(sample.playedMs,2000);
    final history=const SourceObservation().record(sample,100000);
    expect(history.attempts,1);expect(history.successes,1);expect(history.runtimeFailures,1);
    expect(history.height,1080);
    expect(SourceObservation.decode(history.toJson()).bufferRatio,.5);
    expect(history.fresh(100000+2592000001).attempts,0);
    final failure=PlaybackQualitySession()..fail();
    expect(failure.finish()?.success,false);
  });
}
