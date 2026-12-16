import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_playback_selection.dart';
import 'package:jiruhub/models/extension.dart';

const master='''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=9000000,AVERAGE-BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="hvc1.1.6.L120.90,mp4a.40.2",FRAME-RATE=23.976,VIDEO-RANGE=PQ
high.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,AVERAGE-BANDWIDTH=1500000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2",FRAME-RATE=24
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=96000,CODECS="mp4a.40.2"
audio.m3u8
''';
final uri=Uri.parse('https://example.test/path/master.m3u8');

EpisodeDestination destination(String package,{String audio='Subtitulado',String edition='TV',int index=0}){
  final group=ExtensionEpisodeGroup(title:audio,edition:edition,
    urls:[ExtensionEpisode(name:'Episode 1',url:'/e1'),ExtensionEpisode(name:'Episode 2',url:'/e2')]);
  return EpisodeDestination(CatalogSourceDetail(package:package,version:'1',name:package,url:'/anime',
    detail:ExtensionDetail(title:'Example',episodes:[group])),0,index);
}
PreparedEpisode prepared(EpisodeDestination d,HlsSourceManifest? m)=>(
  destination:d,watch:ExtensionBangumiWatch(type:ExtensionWatchBangumiType.hls,url:uri.toString()),
  manifest:m,extractionMs:500);

void main(){
  test('capped observations continue to respond after each save and reload', () {
    SourceObservation repeat(SourceObservation previous, PlaybackQualityResult sample) {
      for (var i = 0; i < 1000; i++) {
        previous = SourceObservation.decode(previous.record(sample, i + 1).toJson());
      }
      return previous;
    }
    const good = PlaybackQualityResult(success: true);
    const failed = PlaybackQualityResult(success: false, failed: true);
    const broken = PlaybackQualityResult(success: true, failed: true);
    const stable = SourceObservation(attempts: 100, successes: 100);
    final lost = repeat(stable, failed);
    final recovered = repeat(const SourceObservation(attempts: 100), good);
    expect(lost.attempts, 100);
    expect(lost.successes, 0);
    expect(recovered.successes, 100);
    expect(recovered.reliability - lost.reliability, greaterThan(.5));
    final interruptions = repeat(stable, broken);
    expect(interruptions.runtimeFailures, 100);
    expect(repeat(interruptions, good).runtimeFailures, 0);
  });

  test('preflight slots are distinct, strict manual and edition/language filters are enforced',(){
    final a=destination('A'),duplicate=destination('A',index:1),b=destination('B'),
      c=destination('C',audio:'Latino'),d=destination('D',edition:'Blu-ray'),e=destination('E'),f=destination('F');
    final list=[a,duplicate,b,c,d,e,f];
    expect(UnifiedPlaybackSelection.candidatesFor(list,const SourcePreference()).map((d)=>d.source.package),['A','B','E']);
    expect(UnifiedPlaybackSelection.candidatesFor(list,const SourcePreference(),probes:false),[a]);
    expect(UnifiedPlaybackSelection.candidatesFor(list,const SourcePreference(mode:SourceMode.manual,package:'B')),[b]);
    expect(UnifiedPlaybackSelection.candidatesFor(list,const SourcePreference(audio:CatalogAudio.latino)),[c]);
    expect(UnifiedPlaybackSelection.candidatesFor(list,const SourcePreference(mode:SourceMode.manual,package:'missing')),isEmpty);
  });
  test('selection combines current manifest and history without overriding favorite/manual',(){
    final a=destination('A'),b=destination('B'),other=destination('dub',audio:'Latino');
    final low=HlsSourceManifest.parse('''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=1500000,RESOLUTION=1280x720,CODECS="avc1,mp4a"
low.m3u8
''',uri)!;
    final high=HlsSourceManifest.parse('''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="hvc1,mp4a"
high.m3u8
''',uri)!;
    final rows=[prepared(a,low),prepared(b,high),prepared(other,high)];
    SourceObservation history(EpisodeDestination d)=>const SourceObservation(attempts:12,successes:11,startMs:1000);
    expect(UnifiedPlaybackSelection.choose(rows,const SourcePreference(mode:SourceMode.quality),history)?.destination,b);
    expect(UnifiedPlaybackSelection.choose(rows,const SourcePreference(mode:SourceMode.data),history)?.destination,a);
    expect(UnifiedPlaybackSelection.choose(rows,const SourcePreference(mode:SourceMode.favorite,package:'A'),history)?.destination,a);
    expect(UnifiedPlaybackSelection.choose(rows,const SourcePreference(mode:SourceMode.manual,package:'A'),history)?.destination,a);
    expect(UnifiedPlaybackSelection.choose(rows,const SourcePreference(mode:SourceMode.manual,package:'missing'),history),isNull);
  });

  test('automatic selection prefers native playback within the same audio and edition', () {
    final site = destination('Web'), media = destination('Media');
    final browser = (destination: site, watch: ExtensionBangumiWatch(
      type: ExtensionWatchBangumiType.browser, url: 'https://catalogue.example/episode'),
      manifest: null, extractionMs: 1);
    SourceObservation history(EpisodeDestination d) => const SourceObservation();
    final choices = <PreparedEpisode>[browser, prepared(media, null)];
    for (final mode in [SourceMode.auto, SourceMode.quality, SourceMode.stability, SourceMode.data]) {
      expect(UnifiedPlaybackSelection.choose(choices, SourcePreference(mode: mode),
          history)?.destination, media);
    }
    for (final mode in [SourceMode.manual, SourceMode.favorite]) {
      expect(UnifiedPlaybackSelection.choose(choices, SourcePreference(mode: mode, package: 'Web'),
          history)?.destination, site);
    }
    final dubbed = destination('Dubbed', audio: 'Latino');
    expect(UnifiedPlaybackSelection.choose([browser, prepared(dubbed, null)],
        const SourcePreference(), history)?.destination, site);
    expect(UnifiedPlaybackSelection.choose([browser], const SourcePreference(), history)?.destination, site);
  });

  test('a failed first server does not discard real alternatives or send an error URI externally', () {
    final choice = (destination: destination('A'), watch: ExtensionBangumiWatch(
        type: ExtensionWatchBangumiType.hls, url: 'error://no-playable-server',
        headers: {'X-Servers': '{"broken":"file:///etc/test","B":"https://player.example/episode"}'}),
        manifest: null, extractionMs: 10);
    SourceObservation history(EpisodeDestination d) => const SourceObservation();
    expect(EpisodePlaybackOptions.serverMap(choice.watch.headers!['X-Servers']),
        {'B': 'https://player.example/episode'});
    expect(UnifiedPlaybackSelection.choose([choice], const SourcePreference(), history), choice);
    expect(UnifiedPlaybackSelection.choose([choice], const SourcePreference(), history, builtIn: false), isNull);
    choice.watch.headers = {'X-Servers': '{broken'};
    expect(UnifiedPlaybackSelection.choose([choice], const SourcePreference(), history), isNull);
    choice.watch.headers = {'X-Netu-Alts': '["https://cdn.example/episode.mp4"]'};
    expect(UnifiedPlaybackSelection.choose([choice], const SourcePreference(), history), choice);
  });

  test('alternative streams keep separate media types and never inherit private headers', () {
    final primary = ExtensionBangumiWatch(type: ExtensionWatchBangumiType.mp4,
      url: 'https://cdn.example/episode.mp4', headers: {
        'Cookie': 'private', 'Referer': 'https://catalogue.example/series', 'Authorization': 'private',
      });
    EpisodePlaybackOptions.attachAlternatives(primary, [
      {'type': 'mp4', 'url': primary.url}, null,
      {'type': 'hls', 'url': 'https://cdn.example/episode.m3u8'},
      {'type': 'hls', 'url': 'file:///etc/test'},
      {'type': 'browser', 'url': 'https://other.example/'},
      {'type': 'mp4', 'url': 'https://user:pass@cdn.example/episode.mp4'},
    ]);
    expect(primary.publicStreams.single.type, ExtensionWatchBangumiType.hls);
    expect(primary.publicStreams.single.headers, {'Referer': 'https://catalogue.example/series'});
    expect(primary.downloadAlternatives, isEmpty);
  });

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
  test('a malformed or self-referencing row cannot mask a valid rendition', () {
    final m = HlsSourceManifest.parse(master.replaceFirst('#EXTM3U',
        '#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080\nhigh.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=320x180\nmaster.m3u8'), uri)!;
    expect(m.variants.length, 2);
    expect(m.variants.first.quality.label, contains('23.976 fps'));
    expect(m.qualityFor(null, 1080, null), isNull);
    expect(m.qualityFor(null, 1080, 1440), isNull);
  });
  test('only the last advancing frame can identify the recorded variant', () {
    final m = HlsSourceManifest.parse(master, uri)!;
    final session = PlaybackQualitySession();
    for (final ms in [0, 500, 1000, 1500]) {
      session.tick(now: ms, positionMs: ms, playing: ms < 1500, buffering: false,
          eligible: true, height: 1080, width: ms == 1000 ? 1440 : 1920);
    }
    expect(session.sampledWidth, 1440);
    expect(m.qualityFor(null, session.sampledHeight, session.sampledWidth), isNull);
    final sample = session.finish(stream: m.variants.first.quality)!;
    final history = const SourceObservation().record(sample, 1500);
    expect(history.height, 1080);
    expect(history.width, 1440);
    expect(history.stream, isNull);
    expect(SourceObservation.decode({
      ...history.toJson(), 'stream': m.variants.first.quality.toJson(),
    }).stream, isNull);
    final valid = SourceObservation.decode({
      ...history.toJson(), 'width': 1920, 'stream': m.variants.first.quality.toJson(),
    });
    expect(valid.stream?.bitrate, 6000000);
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
