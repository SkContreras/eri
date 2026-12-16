import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/episode_web_session.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final page = Uri.parse('https://site.example/player?token=private');
  test('direct, web, explicit browser, unavailable web and reviewed segments', () {
    final p = EpisodeEngines('test');
    EpisodeEngine route(bool direct, {bool segmented = false, EpisodeEngine? last}) =>
        p.choose(direct: direct, webPage: true, segmented: segmented, desktop: true, last: last);
    expect(route(true), EpisodeEngine.native);
    expect(route(false), EpisodeEngine.web);
    expect(route(true, last: EpisodeEngine.web), EpisodeEngine.native);
    p.preferred = EpisodeEngine.browser;
    expect(route(true), EpisodeEngine.browser);
    expect(route(true, segmented: true), EpisodeEngine.native);
    p.preferred = EpisodeEngine.web;
    expect(route(true), EpisodeEngine.web);
    p.sessions = EpisodeSessionMode.disabled;
    expect(route(true), EpisodeEngine.native);
    expect(route(false), EpisodeEngine.native);
    p.preferred = EpisodeEngine.native;
    expect(route(true, last: EpisodeEngine.web), EpisodeEngine.native);
  });

  test('only documents on HTTPS sites are eligible', () {
    expect(episodePage(page.toString()), page);
    expect(episodePage('https://video.example')?.path, '/');
    for (final unsafe in ['file:///tmp/episode','javascript:play()', 'http://site.example/',
        'https://user:pass@site.example/', 'https://127.0.0.1/', 'https://[::1]/',
        'https://video.local/', 'https://site.example:8090/','https://site.example/movie.mp4',
        'https://site.example/index.m3u8?token=1', 'https://localhost/']) {
      expect(episodePage(unsafe), isNull, reason: unsafe);
    }
  });

  test('web details are same-origin and only AnimeYT receives the explicit search', () {
    const site = 'https://animeyt.cc';
    expect(extensionDocument(site)?.toString(), '$site/tv/');
    expect(extensionDocument(site, query: '  A & B #2  ')?.queryParameters, {'s': 'A & B #2'});
    expect(extensionDocument(site, detail: '/tv/river/'), Uri.parse('$site/tv/river/'));
    expect(extensionDocument(site, detail: '$site/tv/river/'), Uri.parse('$site/tv/river/'));
    expect(extensionDocument('https://other.example/home', query: 'private')?.toString(),
        'https://other.example/home');
    for (final bad in ['//outside.example', 'https://animeyt.cc.evil.example/', '$site:444/tv/',
        'https://name@animeyt.cc/', r'/\outside.example', 'http://animeyt.cc/', '/a.mp4', 'file:///a']) {
      expect(extensionDocument(site, detail: bad), isNull, reason: bad);
    }
  });

  test('bounded buffer respects economy and quality without overriding the decoder', () {
    final data = episodeBufferPolicy(SourceMode.data);
    final high = episodeBufferPolicy(SourceMode.quality);
    expect(int.parse(data['demuxer-max-bytes']!), lessThan(int.parse(high['demuxer-max-bytes']!)));
    expect(high['scale'], 'spline36');
    for (final mode in SourceMode.values) {
      final p = episodeBufferPolicy(mode);
      expect(p['cache-on-disk'], 'no');
      expect(p.containsKey('hwdec'), isFalse);
      expect(int.parse(p['demuxer-max-bytes']!), lessThanOrEqualTo(64 * 1024 * 1024));
    }
  });

  test('history is isolated, bounded and contains no raw source or episode URL', () async {
    final temp = await Directory.systemTemp.createTemp('eri-engines-');
    Hive.init(temp.path);
    try {
      JiruHubStorage.settings = await Hive.openBox<dynamic>('settings');
      final prefs = EpisodeEngines.load('a', 'https://site.example');
      final other = EpisodeEngines.load('b', 'https://site.example');
      expect(other.key, isNot(prefs.key));
      expect(prefs.sessions, EpisodeSessionMode.temporary);
      for (int i = 0; i < 20; i++) {
        await prefs.learned(page, 'server-$i', EpisodeEngine.web);
      }
      expect(prefs.recent(page, 'server-0'), isNull);
      expect(prefs.recent(page, 'server-19'), EpisodeEngine.web);
      expect(other.recent(page, 'server-19'), isNull);
      final data = jsonEncode(JiruHubStorage.settings.values.toList());
      expect(data, isNot(contains('private')));
      expect(data, isNot(contains('site.example')));
      expect(data, isNot(contains('server-19')));
      prefs.remember = false;
      await prefs.save();
      prefs.remember = true;
      expect(prefs.recent(page, 'server-19'), isNull);
    } finally {
      await Hive.close();
      await temp.delete(recursive: true);
    }
  });

  test('defensive media samples reject missing or impossible values', () {
    expect(WebVideoSample.parse('[1920,1080,500,3000,1,0]')?.resolution, '1920×1080');
    for (final value in ['[]','{}','null','[0,0,0,0,1,0]','[1,2,9000,100,1,0]',
        '[1920,1080,-5,10000,0,0]', '[1920,1080,10,10000,0,3]','not-json']) {
      expect(WebVideoSample.parse(value), isNull);
    }
  });

  testWidgets('HTTP failure, stalled iframe, stale server replies and actual recovery', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = EpisodeWebSession.channel;
    final log = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async { log.add(call); return true; });
    final web = EpisodeWebSession()..setAutomatic(false);
    try {
      await web.open(page, '/fake', EpisodeSessionMode.temporary);
      final id = (log.first.arguments as Map)['id'];
      Future<void> fire(String kind, String data) async {
        await messenger.handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(MethodCall('event', {'id':id, 'kind':kind, 'data':data})), null);
        await tester.pump();
      }
      await fire('ready', '403');
      expect(web.denied, isTrue);
      await fire('sample', '[7,4,1,3,160,90,500,5000,1,0]');
      expect(web.sample, isNull);
      expect(log.any((e) => e.method == 'sample'), isFalse);
      await fire('navigation', '');
      await fire('ready', '200');
      await fire('sample', '[7,1,0,0]');
      expect(web.playback, WebPlayback.openPlayer);
      await fire('sample', '[7,3,2,1]'); // current server missing from the mask
      expect(web.servers, isEmpty);
      for (var i = 0; i < 4; i++) {
        await fire('sample', '[7,4,1,3,160,90,0,5000,1,0]');
      }
      expect(web.playback, WebPlayback.stalled);
      expect(web.confirmed, isFalse);
      expect(web.alternative, WebServer.omega);
      final count = log.length;
      await tester.pump(const Duration(seconds: 30));
      await web.selectServer(WebServer.mega);
      expect(log.length, count);
      await web.selectServer(WebServer.omega);
      await fire('sample', '[7,3,1,3]');
      expect(web.requested, WebServer.omega);
      await fire('sample', '[7,4,2,3,160,90,100,5000,1,0]');
      expect(web.confirmed, isFalse);
      await fire('sample', '[7,4,2,3,160,90,900,5000,1,0]');
      expect(web.confirmed, isTrue);
      expect(web.playback, WebPlayback.playing);
      expect(web.observations[WebServer.byse], WebPlayback.stalled);
      await fire('sample', '[7,4,2,3,160,90,900,5000,0,0]');
      expect(web.playback, WebPlayback.paused);
      await fire('navigation', '');
      expect(web.observations, isEmpty);
      expect(web.confirmed, isFalse);
    } finally {
      await web.stop();
      web.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  testWidgets('web surface ignores stale callbacks, retries once and stops sampling', (tester) async {
    final log = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = EpisodeWebSession.channel;
    messenger.setMockMethodCallHandler(channel, (call) async { log.add(call); return true; });
    var learned = 0;
    final session = EpisodeWebSession(onPlayback: () => learned++);
    Future<void> fire(String id, String kind, [String? data]) async {
      await messenger.handlePlatformMessage(channel.name,
        channel.codec.encodeMethodCall(MethodCall('event', {'id':id, 'kind':kind,'data':data})), null);
      await tester.pump();
    }
    try {
      await session.open(page, '/fake', EpisodeSessionMode.temporary);
      final id = (log.first.arguments as Map)['id'] as String;
      expect((log.first.arguments as Map)['mode'], 'temporary');
      await fire(id, 'failed');
      await tester.pump(const Duration(seconds: 1));
      final opens = log.where((e) => e.method == 'open');
      expect(opens.length, 2);
      final next = (opens.last.arguments as Map)['id'] as String;
      await fire(id, 'ready');
      expect(session.state, EpisodeWebState.loading);
      await fire(next, 'ready');
      await fire(next, 'sample', '[160,90,100,5000,1,0]');
      expect(learned, 0);
      await fire(next, 'sample', '[160,90,1100,5000,1,0]');
      expect(learned, 1);
      session.visible(false);
      await tester.pump();
      final hiddenCount = log.length;
      await tester.pump(const Duration(seconds: 30));
      expect(log.length, hiddenCount);
      session.visible(true);
      await fire(next, 'failed');
      expect(session.state, EpisodeWebState.failed);
      await tester.pump(const Duration(seconds: 30));
      expect(opens.length, 2);
      await session.stop();
      expect(session.sample, isNull);
      expect(log.last.method, 'close');
    } finally {
      session.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
}
