import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/episode_hls_adaptation.dart';
import 'package:media_kit/media_kit.dart';

const _masterText = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080
high.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=854x480
low.m3u8
''';

HlsSourceManifest _parse([String text = _masterText]) =>
    HlsSourceManifest.parse(text, Uri.parse('https://example.org/master.m3u8'))!;

class _Native extends Fake implements NativePlayer {
  final properties = <String, String>{
    'vid': '3',
    'aid': '6',
    'track-list/count': '5',
    'video-bitrate': '3800000',
    'audio-bitrate': '150000',
    'cache-speed': '180000',
    'demuxer-cache-duration': '3.5',
  };
  final writes = <String>[];
  Completer<void>? waiting;
  bool rejectAudio = false;

  _Native() {
    // Track order, video IDs and audio IDs are independent of playlist order.
    for (final (i, type, id, peak) in [
      (0, 'audio', 6, 4000000),
      (1, 'video', 2, 1000000),
      (2, 'sub', 1, 0),
      (3, 'audio', 9, 1000000),
      (4, 'video', 3, 4000000),
    ]) {
      properties.addAll({
        'track-list/$i/id': '$id',
        'track-list/$i/type': type,
        'track-list/$i/hls-bitrate': '$peak',
        'track-list/$i/codec': type == 'video' ? 'h264' : 'aac',
      });
    }
  }

  @override
  Future<String> getProperty(String property, {bool waitForInitialization = true}) async {
    if (property == 'seeking' && waiting != null) await waiting!.future;
    return properties[property] ?? '';
  }

  @override
  Future<void> setProperty(String key, String value, {bool waitForInitialization = true}) async {
    writes.add('$key=$value');
    if (rejectAudio && key.endsWith('/aid') && value == '9') return;
    properties[key.replaceFirst('file-local-options/', '')] = value;
  }
}

void main() {
  group('HLS link measurements', () {
    late HlsBandwidthPolicy policy;
    setUp(() => policy = HlsBandwidthPolicy(stability: false));
    int? tick({
      double? bytes = 350000,
      double? seconds = 4,
      double rate = 1,
      int current = 4000000,
      bool buffering = false,
      double elapsed = 1,
    }) => policy.choose(
      rates: const [1000000, 2000000, 4000000],
      current: current,
      bytesPerSecond: bytes,
      ahead: seconds,
      rate: rate,
      buffering: buffering,
      mediaBitrate: current.toDouble(),
      elapsedSeconds: elapsed,
    );

    test('uses a safety margin and skips unsustainable levels at double speed', () {
      expect(tick(), isNull);
      expect(tick(seconds: 3), 2000000);
      policy.reset();
      expect(tick(rate: 2, seconds: 8), isNull);
      expect(tick(rate: 2, seconds: 7), 1000000);
    });
    test('ignores a full cache, an isolated slow sample, or a growing buffer', () {
      for (var i = 0; i < 16; i++) {
        expect(tick(bytes: 0, seconds: 12), isNull);
        expect(tick(bytes: null, seconds: null), isNull);
      }
      expect(tick(), isNull);
      expect(tick(seconds: 5), isNull);
      expect(tick(bytes: 900000, seconds: 5), isNull);
    });
    test('downgrades after a confirmed stall without speed, or a draining reserve', () {
      expect(tick(buffering: true, bytes: null, seconds: null), isNull);
      expect(tick(buffering: true, bytes: null, seconds: null), 1000000);
      policy.reset();
      expect(tick(bytes: 0, seconds: 3.1), isNull);
      expect(tick(bytes: 0, seconds: 2.1), 1000000);
    });
    test('switches immediately on crossing the critical reserve', () {
      expect(tick(bytes: 800000, seconds: 6.5), isNull);
      expect(tick(seconds: 5.9), 2000000);
      policy = HlsBandwidthPolicy(stability: true);
      expect(tick(bytes: 850000, seconds: 8.3), isNull);
      expect(tick(bytes: 0, seconds: 7.7), 1000000);
    });

    test('never upgrades below the effective reserve, even on sustained fast input', () {
      for (final stability in [false, true]) {
        policy = HlsBandwidthPolicy(stability: stability);
        final reserve = stability ? 20.0 : 15.0;
        for (var i = 0; i < 35; i++) {
          expect(
            tick(bytes: 2000000, current: 1000000, rate: 2, seconds: reserve * 2 - .1),
            isNull,
          );
        }
        expect(tick(bytes: 2000000, current: 1000000, rate: 2, seconds: reserve * 2), 2000000);
      }
    });

    test('a brief speed peak cannot erase sustained poor throughput', () {
      for (var i = 0; i < 10; i++) {
        expect(tick(bytes: 120000, current: 1000000, seconds: 18), isNull);
      }
      for (var i = 0; i < 3; i++) {
        expect(tick(bytes: 340000, current: 1000000, seconds: 18), isNull);
      }
    });

    test('stale readings and time in the background do not qualify as refills', () {
      for (var i = 0; i < 12; i++) {
        expect(tick(bytes: 0, current: 1000000, seconds: i == 3 ? 20 : 10), isNull);
      }
      expect(tick(bytes: 0, current: 1000000, seconds: 20, elapsed: 9), isNull);
    });

    test('requires headroom, waits longer in stability and upgrades only one step', () {
      for (final stability in [false, true]) {
        policy = HlsBandwidthPolicy(stability: stability);
        for (var i = 1; i < (stability ? 20 : 12); i++) {
          expect(tick(bytes: 1600000, current: 1000000, seconds: stability ? 20 : 15), isNull);
        }
        expect(tick(bytes: 1600000, current: 1000000, seconds: stability ? 20 : 15), 2000000);
      }
    });
    test('old fast samples cannot force a switch during an idle cache or a rate change', () {
      for (var i = 0; i < 11; i++) {
        expect(tick(bytes: 1200000, current: 1000000, seconds: 16), isNull);
      }
      expect(tick(bytes: 0, current: 1000000, seconds: 15), isNull);
      expect(tick(bytes: 1200000, current: 1000000, seconds: 32, rate: 2), isNull);
    });
    test('counts distinct refills when full cache speed reads zero', () {
      for (var i = 0; i < 12; i++) {
        expect(tick(bytes: 0, current: 1000000, seconds: i == 4 ? 21 : 11), isNull);
      }
      expect(tick(bytes: 0, current: 1000000, seconds: 21), 2000000);
    });
  });

  group('native HLS auto tracks', () {
    late _Native native;
    late EpisodeBufferSession session;
    late HlsSourceManifest master;
    const playing = PlayerState(
      playing: true,
      position: Duration(seconds: 12),
      duration: Duration(minutes: 22),
    );
    Future<void> tick([PlayerState state = playing]) =>
        session.sample(state, () => true, autoHls: master);
    setUp(() {
      native = _Native();
      session = EpisodeBufferSession(native, SourceMode.auto, manageCache: false);
      master = _parse();
    });

    test('switches a matched audio/video pair, scoped to the current file only', () async {
      await tick();
      expect(native.writes, ['file-local-options/cache-secs=25']);
      await tick();
      expect(native.writes, containsAll(['file-local-options/vid=2', 'file-local-options/aid=9']));
      expect(native.writes.every((e) => e.startsWith('file-local-options/')), isTrue);
      for (var i = 13; i <= 17; i++) {
        await tick(playing.copyWith(position: Duration(seconds: i)));
      }
      expect(native.properties['vid'], '2');
      expect(native.properties['aid'], '9');
    });

    test('skips native seeking and never changes a track selected outside Auto', () async {
      native.properties['seeking'] = 'yes';
      await tick();
      native.writes.clear();
      await tick();
      await tick();
      expect(native.writes, isEmpty);
      native.properties['seeking'] = 'no';
      native.properties['aid'] = '9';
      await tick();
      expect(native.writes, isEmpty);
    });

    test('restores both tracks on a partial native rejection without retrying', () async {
      native.rejectAudio = true;
      for (var i = 0; i < 8; i++) {
        await tick();
      }
      expect(native.properties['vid'], '3');
      expect(native.properties['aid'], '6');
      expect(native.writes.where((e) => e.endsWith('/vid=2')), hasLength(1));
    });

    test('buffering with forward progress does not roll back a working downshift', () async {
      await tick();
      await tick();
      expect(native.properties['vid'], '2');
      for (final ms in [0, 83, 625, 625, 625, 1200]) {
        await tick(
          playing.copyWith(
            position: playing.position + Duration(milliseconds: ms),
            buffering: true,
          ),
        );
      }
      await tick(playing.copyWith(position: const Duration(seconds: 14)));
      expect(native.properties['vid'], '2');
      expect(native.properties['aid'], '9');
      expect(native.writes, isNot(contains('file-local-options/vid=3')));
    });

    test('a player that continuously tops up a full cache gets distinct refill cycles', () async {
      for (final manage in [true, false]) {
        native = _Native();
        session = EpisodeBufferSession(native, SourceMode.auto, manageCache: manage);
        await tick();
        await tick();
        expect(native.properties['vid'], '2');
        native.properties.addAll({'demuxer-cache-duration': '25', 'cache-speed': '120000'});
        var second = 13;
        Future<void> sample() => tick(playing.copyWith(position: Duration(seconds: second++)));
        for (var cycle = 0; cycle < 2; cycle++) {
          for (var i = 0; i < 3; i++) {
            await sample();
          }
          expect(native.properties['cache-secs'], '15');
          for (var ahead = 24; ahead >= 16; ahead--) {
            native.properties['demuxer-cache-duration'] = '$ahead';
            await sample();
          }
          expect(native.properties['cache-secs'], '25');
          expect(native.properties['vid'], '2');
          native.properties['demuxer-cache-duration'] = '25';
        }
        await sample();
        expect(native.properties['vid'], '3');
        expect(native.properties['aid'], '6');
        expect(native.properties['cache-secs'], '25');
      }
    });

    test('a refilling native downshift gets time to restart its clock', () async {
      await tick();
      await tick();
      final pausedClock = playing.copyWith(buffering: true);
      for (final reserve in ['0', '0', '0.117']) {
        native.properties['demuxer-cache-duration'] = reserve;
        await tick(pausedClock);
      }
      expect(native.properties['vid'], '2');
      expect(native.properties['aid'], '9');
      native.properties['demuxer-cache-duration'] = '2.602';
      await tick(playing.copyWith(position: const Duration(seconds: 13)));
      expect(native.writes, isNot(contains('file-local-options/vid=3')));
    });

    test('refilling cannot postpone recovery from a frozen decoder indefinitely', () async {
      await tick();
      await tick();
      for (var i = 0; i < 5; i++) {
        native.properties['demuxer-cache-duration'] = '$i';
        await tick(playing.copyWith(buffering: true));
        expect(native.properties['vid'], i < 4 ? '2' : '3');
      }
      expect(native.properties['aid'], '6');
      expect(native.writes.where((e) => e.endsWith('/vid=3')), hasLength(1));
    });

    test('restores a selected but frozen variant before server failover', () async {
      for (var i = 0; i < 8; i++) {
        await tick();
      }
      expect(native.properties['vid'], '3');
      expect(native.properties['aid'], '6');
      expect(native.writes.where((e) => e.endsWith('/vid=2')), hasLength(1));
    });

    test('skips unsafe masters, duplicate bandwidths, and single variants', () {
      for (final text in [
        _masterText.replaceFirst('low.m3u8', 'https://cdn.example.org/low.m3u8'),
        _masterText.replaceFirst('1000000', '4000000'),
        _masterText.replaceFirst(
          '#EXTM3U',
          '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="en",NAME="English"',
        ),
        _masterText.substring(0, _masterText.lastIndexOf('#EXT-X-STREAM-INF')),
      ]) {
        expect(EpisodeHlsAdaptation.create(native, _parse(text), SourceMode.auto), isNull);
      }
    });

    test(
      'retains sufficient read-ahead at maximum quality, speed changes and episode boundaries',
      () async {
        session = EpisodeBufferSession(native, SourceMode.auto);
        native.properties.addAll({'demuxer-cache-duration': '20', 'cache-speed': '3000000'});
        await tick();
        await tick();
        expect(native.properties['cache-secs'], '25');
        expect(native.properties['demuxer-max-bytes'], isNot('${20 * 1024 * 1024}'));
        await tick(playing.copyWith(rate: 2));
        expect(native.properties['cache-secs'], '50');
        await session.prepare('https://another.example/single.mp4');
        expect(native.properties['cache-secs'], '20');
      },
    );

    test('pairs audio by program and keeps the active codec for shared bandwidths', () async {
      for (final (codec, tag) in [('hevc', 'hvc1'), ('av1', 'av01')]) {
        native = _Native();
        session = EpisodeBufferSession(native, SourceMode.auto, manageCache: false);
        master = _parse(
          "${_masterText.replaceAll('BANDWIDTH=', 'CODECS="$tag,mp4a.40.2",BANDWIDTH=')}"
          '#EXT-X-STREAM-INF:CODECS="avc1,mp4a.40.2",BANDWIDTH=1000000,RESOLUTION=640x360\nother.m3u8',
        );
        native.properties.addAll({
          'track-list/count': '7',
          'track-list/1/codec': codec,
          'track-list/4/codec': codec,
          'track-list/1/program-id': '4',
          'track-list/3/program-id': '4',
          'track-list/5/id': '7',
          'track-list/5/codec': 'h264',
          'track-list/5/type': 'video',
          'track-list/6/id': '8',
          'track-list/6/codec': 'aac',
          'track-list/6/type': 'audio',
          for (final i in [5, 6]) ...{
            'track-list/$i/hls-bitrate': '1000000',
            'track-list/$i/program-id': '7',
          },
        });
        await tick();
        await tick();
        expect(native.properties['vid'], '2');
        expect(native.properties['aid'], '9');
      }
    });

    test('does not cross audio languages, HDR ranges or unpaired programs', () async {
      for (final field in ['lang', 'program-id', 'range']) {
        native = _Native();
        session = EpisodeBufferSession(native, SourceMode.auto, manageCache: false);
        if (field == 'range') {
          master = _parse(_masterText.replaceFirst('BANDWIDTH=', 'VIDEO-RANGE=PQ,BANDWIDTH='));
        } else {
          native.properties['track-list/3/$field'] = field == 'lang' ? 'es' : '21';
        }
        await tick();
        await tick();
        expect(native.writes, isEmpty);
      }
    });

    test('leaves incompatible pairs and missing track metadata to mpv', () async {
      for (final property in ['track-list/1/codec', 'track-list/3/hls-bitrate']) {
        native = _Native();
        native.properties[property] = 'unknown';
        session = EpisodeBufferSession(native, SourceMode.auto, manageCache: false);
        for (var i = 0; i < 4; i++) {
          await tick();
        }
        expect(native.writes, isEmpty);
      }
    });

    test('does not switch manual tracks, paused, completed, live or exhausted video', () async {
      for (final state in [
        playing.copyWith(playing: false),
        playing.copyWith(completed: true),
        playing.copyWith(duration: Duration.zero),
        playing.copyWith(duration: const Duration(seconds: 17)),
        playing.copyWith(track: Track(audio: AudioTrack.no())),
      ]) {
        for (var i = 0; i < 3; i++) {
          await tick(state);
        }
      }
      for (var i = 0; i < 3; i++) {
        await session.sample(playing, () => true);
      }
      expect(native.writes, isEmpty);
    });

    test('seek resets the streak and changing episode cancels a pending selection', () async {
      await tick();
      session.resetSamples();
      native.writes.clear();
      await tick();
      expect(native.writes, isEmpty);
      native.waiting = Completer<void>();
      final future = tick();
      await Future<void>.delayed(Duration.zero);
      await session.prepare('https://example.org/next.m3u8');
      native.waiting!.complete();
      await future;
      expect(native.writes, isEmpty);
    });
  });
}
