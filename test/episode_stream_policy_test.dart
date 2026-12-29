import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/episode_subtitles.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:media_kit/media_kit.dart';

class _Properties extends Fake implements NativePlayer {
  final properties = <String, String>{
    'cache-speed': '1600000',
    'video-bitrate': '4100000',
    'audio-bitrate': '120000',
    'demuxer-cache-duration': '7.2',
  };
  final writes = <String>[];
  Completer<void>? pending;
  bool unsupported = false;
  int reads = 0;

  @override
  Future<String> getProperty(String name, {bool waitForInitialization = true}) async {
    reads++;
    if (pending != null) await pending!.future;
    return properties[name] ?? '';
  }

  @override
  Future<void> setProperty(String name, String value, {bool waitForInitialization = true}) async {
    writes.add(name);
    if (unsupported && name == 'sub-ass') return;
    properties[name] = value;
  }
}

class _Streams extends PlatformPlayer {
  _Streams() : super(configuration: const PlayerConfiguration());
}

class _SwitchPlayer extends Fake implements Player {
  final events = _Streams();
  Duration length = const Duration(minutes: 24);
  Duration position = Duration.zero;
  Duration advance = Duration.zero;
  final calls = <Object>[];

  @override
  PlayerStream get stream => events.stream;

  @override
  PlayerState get state => PlayerState(
    duration: length, position: position,
    videoParams: const VideoParams(w: 1280, h: 720, dw: 1280, dh: 720),
  );

  @override
  Future<void> open(Object media, {bool play = true}) async {
    calls.add(play ? 'opened playing' : 'opened paused');
  }

  @override
  Future<void> seek(Duration position) async { this.position = position; calls.add(position); }

  @override
  Future<void> play() async { position += advance; calls.add('play'); }

  @override
  Future<void> stop() async { calls.add('stop'); }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('EpisodeEndGuard', () {
    const runtime = Duration(minutes: 24);
    const cut = PlayerState(
      completed: true,
      position: Duration(minutes: 7),
      duration: runtime,
    );

    test('requires an EOF near a known end, including after a rewind', () {
      final guard = EpisodeEndGuard();
      expect(guard.reached(cut), isFalse);
      expect(guard.reached(cut.copyWith(duration: Duration.zero)), isFalse);
      expect(guard.reached(cut.copyWith(position: Duration.zero)), isFalse);
      final last = cut.copyWith(position: runtime - const Duration(seconds: 3));
      expect(guard.reached(last.copyWith(completed: false)), isFalse);
      expect(guard.reached(last), isTrue);
      expect(guard.reached(cut), isFalse);
      expect(guard.reached(cut.copyWith(position: runtime)), isTrue);
      expect(guard.reached(cut.copyWith(position: runtime * 2)), isFalse);
    });

    test('a truncated duration cannot make a cut look complete', () {
      final guard = EpisodeEndGuard()
        ..reset(const Duration(minutes: 23))
        ..observe(runtime)
        ..observe(cut.position)
        ..observe(Duration.zero);
      final shortened = cut.copyWith(duration: cut.position);
      expect(guard.expected(shortened.duration), runtime);
      expect(guard.reached(shortened), isFalse);
      expect(guard.reached(cut.copyWith(duration: Duration.zero)), isFalse);
      guard.reset(shortened.duration);
      expect(guard.reached(shortened), isTrue);
    });

    test('the final three seconds cannot cover most of a short video', () {
      final guard = EpisodeEndGuard();
      final clip = cut.copyWith(
        duration: const Duration(seconds: 4),
        position: const Duration(seconds: 1),
      );
      expect(guard.reached(clip), isFalse);
      expect(guard.reached(clip.copyWith(position: const Duration(milliseconds: 3958))), isTrue);
    });

    test('only late credits can start an automatic countdown', () {
      final guard = EpisodeEndGuard()..reset(runtime);
      final playing = cut.copyWith(completed: false, playing: true);
      expect(guard.allowCreditCountdown(playing), isFalse);
      expect(guard.allowCreditCountdown(playing.copyWith(duration: const Duration(minutes: 8))), isFalse);
      expect(guard.allowCreditCountdown(playing.copyWith(position: const Duration(minutes: 20))), isFalse);
      expect(guard.allowCreditCountdown(playing.copyWith(position: const Duration(minutes: 22))), isTrue);
      guard.reset(Duration.zero);
      expect(guard.allowCreditCountdown(playing.copyWith(duration: const Duration(minutes: 10))), isFalse);
      expect(guard.allowCreditCountdown(playing.copyWith(duration: Duration.zero)), isFalse);
    });
  });

  test('server changes seek exactly before playing, preserve pause or request rollback', () async {
    final player = _SwitchPlayer();
    addTearDown(() => player.events.dispose());
    const original = Duration(minutes: 24);
    const position = Duration(minutes: 7, seconds: 12, milliseconds: 345);
    Future<bool> change(bool resume) => reopenEpisodeStream(
      player, 'https://fixture.example/episode.m3u8', null,
      position: position, originalDuration: original, resume: resume,
      onSeek: () => player.calls.add('seek'), active: () => true,
    );
    expect(await change(true), isTrue);
    expect(player.calls, ['opened paused', 'seek', position, 'play']);
    player.calls.clear();
    player.length = original + const Duration(seconds: 2);
    expect(await change(false), isTrue);
    expect(player.calls, ['opened paused', 'seek', position]);
    player.calls.clear();
    player.length = original + const Duration(seconds: 3);
    expect(await change(true), isFalse);
    expect(player.calls, ['opened paused', 'stop']);
  });

  test('automatic recovery requires progress beyond the seek and rejects a frozen mirror', () async {
    final player = _SwitchPlayer();
    addTearDown(() => player.events.dispose());
    Future<bool> open() => reopenEpisodeStream(
      player, 'https://fixture.example/next.mp4', null,
      position: const Duration(minutes: 7), originalDuration: player.length,
      resume: true, verifyProgress: true, timeout: const Duration(milliseconds: 50),
      onSeek: () {}, active: () => true,
    );
    expect(await open(), isFalse);
    expect(player.calls.last, 'stop');
    player.advance = const Duration(milliseconds: 400);
    expect(await open(), isTrue);
    expect(player.calls.last, 'play');
  });

  test('a sustained stall is reported once and reset by progress or pause', () {
    final monitor = EpisodeStallMonitor();
    const position = Duration(seconds: 90);
    for (var i = 0; i < 15; i++) {
      expect(monitor.stalled(position), isFalse);
    }
    monitor.reset();
    expect(monitor.stalled(position), isFalse);
    for (var i = 0; i < 15; i++) {
      expect(monitor.stalled(Duration(seconds: i)), isFalse);
    }
    for (var i = 0; i < 15; i++) {
      expect(monitor.stalled(position), isFalse);
    }
    expect(monitor.stalled(position), isTrue);
    expect(monitor.stalled(position), isFalse);
  });

  test('two fast samples trim memory, a stall grows it, origin changes reset it', () async {
    final native = _Properties();
    final buffer = EpisodeBufferSession(native, SourceMode.auto);
    const playing = PlayerState(playing: true);
    await buffer.prepare('https://a.example/one');
    await buffer.sample(playing, () => true);
    expect(native.writes, isEmpty);
    await buffer.sample(playing, () => true);
    expect(native.properties['cache-secs'], '12');
    expect(native.properties['demuxer-max-bytes'], '${20 * 1024 * 1024}');
    expect(native.writes, isNot(contains('hwdec')));
    native.writes.clear();
    await buffer.sample(playing, () => true);
    expect(native.writes, isEmpty);
    await buffer.sample(playing.copyWith(buffering: true), () => true);
    expect(native.properties['cache-pause-initial'], 'yes');
    expect(native.properties['cache-pause-wait'], '1.5');
    expect(native.properties['cache-secs'], '30');
    native.writes.clear();
    await buffer.prepare('https://a.example/two?signature=123');
    expect(native.writes, isEmpty);
    await buffer.prepare('https://b.example/two');
    expect(native.properties['cache-secs'], '20');
    expect(native.properties['cache-pause-initial'], 'no');
    expect(native.properties['demuxer-max-bytes'], '${32 * 1024 * 1024}');
  });

  test('double speed, missing throughput, HLS bursts and recovery are distinguished', () {
    final bandwidth = EpisodeBandwidth();
    void sample(double? speed, double ahead, [double rate = 1]) => bandwidth.sample(
      bytesPerSecond: speed,
      bitsPerSecond: 4000000,
      ahead: ahead,
      rate: rate,
      buffering: false,
    );
    for (var i = 0; i < 4; i++) {
      sample(0, 10);
      sample(null, 0.5);
    }
    expect(bandwidth.link, EpisodeLink.unknown);
    sample(800000, 2, 2);
    sample(800000, 2, 2);
    expect(bandwidth.link, EpisodeLink.fragile);
    sample(2000000, 7);
    sample(2000000, 7);
    expect(bandwidth.link, EpisodeLink.fragile);
    sample(2000000, 7);
    expect(bandwidth.link, EpisodeLink.fast);
  });

  test('no samples overlap, write after cancellation or run on pause or completion', () async {
    final native = _Properties();
    final buffer = EpisodeBufferSession(native, SourceMode.auto);
    const state = PlayerState(playing: true);
    await buffer.sample(const PlayerState(), () => true);
    await buffer.sample(state.copyWith(completed: true), () => true);
    await buffer.sample(state, () => false);
    expect(native.reads, 0);
    native.pending = Completer<void>();
    final inFlight = buffer.sample(state, () => true);
    await buffer.sample(state, () => true);
    expect(native.reads, 1);
    buffer.cancel();
    native.pending!.complete();
    await inFlight;
    expect(native.reads, 1);
    expect(native.writes, isEmpty);
  });

  test('all cache profiles stay in memory and respect their caps', () {
    for (final mode in SourceMode.values) {
      for (final link in EpisodeLink.values) {
        final props = episodeBufferPolicy(mode, link);
        expect(props['cache-on-disk'], 'no');
        expect(
          int.parse(props['demuxer-max-bytes']!),
          lessThanOrEqualTo((mode == SourceMode.data ? 12 : 64) * 1024 * 1024),
        );
        expect(int.parse(props['cache-secs']!), inInclusiveRange(1, 45));
        expect(props, isNot(contains('hwdec')));
        if (mode == SourceMode.quality) expect(props['scale'], 'spline36');
      }
    }
  });

  test('subtitle preference ignores null matches and prioritizes a title in its language', () {
    const tracks = [
      SubtitleTrack('1', null, 'en'),
      SubtitleTrack('2', null, 'es'),
      SubtitleTrack('3', 'Carteles', 'es'),
      SubtitleTrack('4', 'Full', null),
    ];
    expect(preferredEpisodeSubtitle(tracks, title: null, language: 'es'), tracks[1]);
    expect(preferredEpisodeSubtitle(tracks, title: 'Carteles', language: 'es'), tracks[2]);
    expect(preferredEpisodeSubtitle(tracks, title: 'Missing', language: null), isNull);
    expect(preferredEpisodeSubtitle(tracks, title: null, language: null), isNull);
  });

  test('ASS and SSA rendering follows codec, then URI, with a single renderer', () async {
    final native = _Properties();
    final visible = <bool>[];
    final renderer = EpisodeSubtitleRenderer(native, visible.add);
    await renderer.prepare();
    final track = SubtitleTrack.uri('https://a.example/song.SSA?x=123');
    expect(isEpisodeSubtitle('test.SSA'), isTrue);
    expect(usesLibass(track, 'subrip'), isFalse);
    expect(usesLibass(track, null), isTrue);
    expect(native.writes, ['sub-ass']);
    await renderer.sync(track);
    expect(visible.last, isTrue);
    await renderer.sync(const SubtitleTrack('2', null, 'es', codec: 'webvtt'));
    expect(visible.last, isFalse);
    expect(native.properties['sub-visibility'], 'no');
    native.properties['current-tracks/sub/codec'] = 'ass';
    await renderer.sync(SubtitleTrack.uri('https://a.example/signed'));
    expect(visible.last, isTrue);
    await renderer.sync(SubtitleTrack.no());
    expect(visible.last, isFalse);
    // Visibility can change on every track. Reinitializing libass would
    // discard the cues on a paused frame.
    expect(native.properties['sub-ass'], 'yes');
    expect(native.writes.where((key) => key == 'sub-ass'), hasLength(1));
    await renderer.close();
  });

  test('unsupported ASS and superseded selections keep Flutter text visible', () async {
    final native = _Properties()..unsupported = true;
    final visible = <bool>[];
    final renderer = EpisodeSubtitleRenderer(native, visible.add);
    await renderer.prepare();
    const track = SubtitleTrack('1', null, 'es', codec: 'ass');
    await renderer.sync(track);
    expect(visible, [false]);
    native.unsupported = false;
    await renderer.prepare();
    expect(native.properties['sub-ass'], 'yes');
    await Future.wait([renderer.sync(track), renderer.sync(SubtitleTrack.no())]);
    expect(visible, isNot(contains(true)));
    expect(native.properties['sub-visibility'], 'no');
    await renderer.close();
  });
}
