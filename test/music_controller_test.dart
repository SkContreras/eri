import 'dart:async';
import 'dart:typed_data';

import 'package:jiruhub/services/media/music_playback.dart' show MusicFrameSampler, MusicVolume;

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/profiles/profile_activity.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';

class ControlledMusicPlayer implements MusicPlaybackBackend {
  final playingEvents = StreamController<bool>.broadcast(sync: true);
  final completedEvents = StreamController<bool>.broadcast(sync: true);
  final positionEvents = StreamController<Duration>.broadcast(sync: true);
  final durationEvents = StreamController<Duration>.broadcast(sync: true);
  final errorEvents = StreamController<String>.broadcast(sync: true);
  final calls = <String>[];
  Completer<void>? opening;
  Completer<void>? disposing;
  bool failOpen = false;
  bool failStop = false;
  bool failDispose = false;

  @override
  Stream<bool> get playing => playingEvents.stream;
  @override
  Stream<bool> get completed => completedEvents.stream;
  @override
  Stream<Duration> get position => positionEvents.stream;
  @override
  Stream<Duration> get duration => durationEvents.stream;
  @override
  Stream<String> get errors => errorEvents.stream;
  @override
  Future<void> open(String url) async {
    calls.add('open:$url');
    await opening?.future;
    if (failOpen) throw StateError('open');
  }

  @override
  Future<void> play() async {
    calls.add('play');
    playingEvents.add(true);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    playingEvents.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    calls.add('seek:${position.inSeconds}');
    positionEvents.add(position);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    if (failStop) throw StateError('stop');
  }

  @override
  Future<void> dispose() async {
    calls.add('dispose');
    await disposing?.future;
    if (failDispose) throw StateError('dispose');
    await Future.wait([
      playingEvents.close(),
      completedEvents.close(),
      positionEvents.close(),
      durationEvents.close(),
      errorEvents.close(),
    ]);
  }
}

AnimeTheme song(
  String id, {
  int anime = 1,
  String? audio = 'https://a.animethemes.moe/Example-OP1.ogg',
}) => AnimeTheme(
  id: id,
  aniListId: anime,
  slug: 'OP$id',
  title: 'Song $id',
  audioUrl: audio,
);

Future<void> settle() => Future<void>.delayed(Duration.zero);

class _SamplingBackend extends ControlledMusicPlayer implements MusicFrameSampler {
  final sample = Completer<Uint8List?>();
  @override
  Future<Uint8List?> sampleFrame() => sample.future;
}

class _AdjustablePlayer extends ControlledMusicPlayer implements MusicVolume {
  final volume = <double>[];

  @override
  Future<void> setVolume(double percent) async {
    volume.add(percent);
  }
}

void main() {
  test('position ticks do not invalidate the track and queue', () async {
    final isolation = PlaybackIsolation();
    final backend = ControlledMusicPlayer();
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      createPlayer: () => backend,
    )..setQueue([song('1')]);
    addTearDown(() async {
      await music.close();
      music.dispose();
      isolation.dispose();
    });
    await music.play(0);
    backend.durationEvents.add(const Duration(seconds: 90));
    var updates = 0;
    var ticks = 0;
    music.addListener(() => updates++);
    music.positionChanges.addListener(() => ticks++);
    for (var tick = 1; tick <= 120; tick++) {
      backend.positionEvents.add(Duration(milliseconds: tick * 50));
    }
    backend.positionEvents.add(const Duration(seconds: 6));
    backend.durationEvents.add(const Duration(seconds: 90));
    expect(music.position, const Duration(seconds: 6));
    expect(ticks, 120);
    expect(updates, 0);
    await music.pause();
    expect(updates, greaterThan(0));
  });

  test('only an actively playing theme reaches the profile, never the queue or progress stream', () async {
    final feed = PlaybackFeed();
    final isolation = PlaybackIsolation();
    final players = <ControlledMusicPlayer>[];
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      activity: feed,
      createPlayer: () {
        final p = ControlledMusicPlayer();
        players.add(p);
        return p;
      },
    )..setQueue([song('1'), song('2')]);
    expect(feed.value, isNull);
    await music.play(0);
    final first = feed.value!;
    expect(first.id, 1);
    players.first.positionEvents.add(const Duration(seconds: 7));
    expect(feed.value, same(first));
    await music.pause();
    expect(feed.value, isNull);
    await music.play(1);
    expect(feed.value?.id, 2);
    players.last.completedEvents.add(true);
    expect(feed.value, isNull);
    await music.play(0);
    expect(feed.value?.title, 'Song 1');
    music.setEnabled(false);
    expect(feed.value, isNull);
    await music.close();
    music.dispose();
    isolation.dispose();
    feed.dispose();
  });

  test('the library extends a completed queue only with new native tracks', () async {
    final gate = PlaybackIsolation();
    final players = <ControlledMusicPlayer>[];
    final sources = <MusicSource>[];
    const web = AnimeTheme(
      id: 'web', aniListId: 3, slug: 'OP', title: 'Web',
      youtubeResourceUrl: 'https://youtu.be/abcdefghijk',
    );
    final music = MusicController(
      isolation: gate,
      enabled: true,
      allowYouTube: true,
      createSource: (source) {
        sources.add(source);
        final player = ControlledMusicPlayer();
        players.add(player);
        return player;
      },
    )..setQueue([song('1'), web]);
    music.relatedAtEnd = (current) => [current, web, song('1'), song('2')];
    await music.play(0);
    players.first.completedEvents.add(true);
    await settle();
    expect(music.current?.id, '1');
    expect(music.queue, hasLength(2));
    music.setAutoAdvance(true);
    await music.play(0);
    players.first.completedEvents.add(true);
    await settle();
    expect(music.current?.id, '2');
    expect(music.queue.map((e) => e.id), ['1', 'web', '2']);
    players.last.completedEvents.add(true);
    await settle();
    expect(sources, [MusicSource.audio, MusicSource.audio]);
    expect(music.queue, hasLength(3));
    await music.close();
    music.dispose();
    gate.dispose();
  });

  test('volume survives mute, backend changes and invalid input', () async {
    final gate = PlaybackIsolation();
    final players = <_AdjustablePlayer>[];
    final music = MusicController(
      isolation: gate,
      enabled: true,
      createPlayer: () {
        final player = _AdjustablePlayer();
        players.add(player);
        return player;
      },
    )..setQueue([song('1'), song('2')]);
    await music.setVolume(35);
    await music.play(0);
    expect(players.first.volume.last, 35);
    await music.toggleMute();
    expect(players.first.volume.last, 0);
    await music.next();
    expect(players.last.volume.last, 0);
    await music.toggleMute();
    await music.setVolume(double.nan);
    expect(players.last.volume.last, 35);
    await music.setVolume(130);
    expect(players.last.volume.last, 100);
    await music.setVolume(-1);
    expect(music.muted, isTrue);
    await music.toggleMute();
    expect(players.last.volume.last, greaterThan(0));
    await music.close();
    music.dispose();
    gate.dispose();
  });

  test('a repeat tap during native initialization opens the track only once', () async {
    final isolation = PlaybackIsolation();
    final backend = ControlledMusicPlayer();
    final gate = Completer<void>();
    final factoryStarted = Completer<void>();
    var created = 0;
    final music = MusicController(
      enabled: true, isolation: isolation,
      createPlayer: () async {
        created++;
        if (!factoryStarted.isCompleted) factoryStarted.complete();
        await gate.future;
        return backend;
      },
    )..setQueue([song('1')]);
    final first = music.play(0);
    await factoryStarted.future;
    final second = music.play(0);
    gate.complete();
    await Future.wait([first, second]);
    expect(created, 1);
    expect(backend.calls.where((call) => call.startsWith('open:')), hasLength(1));
    expect(music.playing, isTrue);
    await music.close();
    music.dispose();
    isolation.dispose();
  });

  test('late video pixels cannot tint a new track or a paused player', () async {
    final first = _SamplingBackend(), next = _SamplingBackend();
    final backends = [first, next].iterator;
    final player = MusicController(
      enabled: true, preferVideo: true, isolation: PlaybackIsolation(),
      createSource: (source) {
        expect(source, MusicSource.video);
        backends.moveNext();
        return backends.current;
      },
    );
    addTearDown(player.close);
    player.setQueue([
      for (final id in ['1', '2'])
        AnimeTheme(id: id, aniListId: 1, slug: 'OP$id', title: 'Song $id',
            videoUrl: 'https://v.animethemes.moe/Example-OP$id.webm'),
    ]);
    await player.play(0);
    final pending = player.sampleFrame();
    await player.play(1);
    first.sample.complete(Uint8List(16));
    expect(await pending, isNull);
    next.sample.complete(Uint8List(32));
    expect(await player.sampleFrame(), hasLength(32));
    await player.pause();
    expect(await player.sampleFrame(), isNull);
  });

  test(
    'metadata and disabled permission never allocate native audio',
    () async {
      final isolation = PlaybackIsolation();
      var created = 0;
      final music = MusicController(
        isolation: isolation,
        createPlayer: () {
          created++;
          return ControlledMusicPlayer();
        },
      );
      music.setQueue([song('1')]);
      await settle();
      expect(created, 0);
      await music.play(0);
      expect(created, 0);
      expect(music.issue, MusicPlaybackIssue.disabled);
      music.setEnabled(true);
      await settle();
      expect(created, 0);
      await music.close();
      music.dispose();
      isolation.dispose();
    },
  );

  test(
    'video library opens the verified clip and can switch to YouTube or audio',
    () async {
      final gate = PlaybackIsolation();
      final sources = <MusicSource>[];
      final players = <ControlledMusicPlayer>[];
      final music =
          MusicController(
            isolation: gate,
            enabled: true,
            preferVideo: true,
            allowYouTube: true,
            createSource: (source) {
              sources.add(source);
              final player = ControlledMusicPlayer();
              players.add(player);
              return player;
            },
          )..setQueue(const [
            AnimeTheme(
              id: '101',
              aniListId: 10,
              slug: 'OP1',
              title: 'Theme',
              videoUrl: 'https://v.animethemes.moe/Test-OP1.webm',
              audioUrl: 'https://a.animethemes.moe/Test-OP1.ogg',
              youtubeResourceUrl: 'https://youtu.be/abcdefghijk',
            ),
          ]);

      await music.play(0);
      expect(music.source, MusicSource.video);
      expect(
        players[0].calls,
        contains('open:https://v.animethemes.moe/Test-OP1.webm'),
      );
      await music.play(0, via: MusicSource.youtube);
      expect(players[0].calls, contains('dispose'));
      expect(
        players[1].calls,
        contains('open:https://www.youtube.com/watch?v=abcdefghijk'),
      );
      players[1].durationEvents.add(const Duration(seconds: 90));
      players[1].completedEvents.add(true);
      expect(music.canSeek, isFalse);
      await music.toggle();
      expect(sources, [
        MusicSource.video,
        MusicSource.youtube,
        MusicSource.youtube,
      ]);
      await music.play(0, via: MusicSource.audio);
      expect(sources.last, MusicSource.audio);
      expect(
        players.last.calls,
        contains('open:https://a.animethemes.moe/Test-OP1.ogg'),
      );
      await music.close();
      music.dispose();
      gate.dispose();
    },
  );

  test('autoplay advances and repeat keeps the current entry', () async {
    final gate = PlaybackIsolation();
    final players = <ControlledMusicPlayer>[];
    final music = MusicController(
      isolation: gate,
      enabled: true,
      createPlayer: () {
        final player = ControlledMusicPlayer();
        players.add(player);
        return player;
      },
    )..setQueue([song('1'), song('2')]);
    music.setAutoAdvance(true);
    await music.play(0);
    players.first.completedEvents.add(true);
    await settle();
    expect(music.current?.id, '2');
    music.setRepeat(true);
    players.last.completedEvents.add(true);
    await settle();
    expect(music.current?.id, '2');
    expect(players.last.calls.where((call) => call == 'play'), hasLength(2));
    await music.close();
    music.dispose();
    gate.dispose();
  });

  test('a preview or episode prevents player creation', () async {
    final isolation = PlaybackIsolation();
    var created = 0;
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      createPlayer: () {
        created++;
        return ControlledMusicPlayer();
      },
    )..setQueue([song('1')]);
    final preview = isolation.tryAcquirePreview()!;
    await music.play(0);
    expect(created, 0);
    expect(music.issue, MusicPlaybackIssue.busy);
    preview.release();
    final episode = isolation.reserveEpisode();
    await episode.ready;
    await music.play(0);
    expect(created, 0);
    expect(music.issue, MusicPlaybackIssue.busy);
    episode.release();
    await music.play(0);
    expect(created, 1);
    expect(music.issue, isNull);
    await music.close();
    music.dispose();
    isolation.dispose();
  });

  test('unsafe and unavailable audio never reaches media kit', () async {
    final isolation = PlaybackIsolation();
    var created = 0;
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      createPlayer: () {
        created++;
        return ControlledMusicPlayer();
      },
    );
    for (final url in [
      null,
      'http://a.animethemes.moe/song.ogg',
      'https://animethemes.moe.evil.example/song.ogg',
      'https://user:pass@a.animethemes.moe/song.ogg',
      'https://www.youtube.com/watch?v=12345678901',
      'file:///tmp/audio.ogg',
    ]) {
      music.setQueue([song('1', audio: url)]);
      await music.play(0);
      expect(music.issue, MusicPlaybackIssue.unavailable);
    }
    expect(created, 0);
    expect(isolation.previewReserved, isFalse);
    await music.close();
    music.dispose();
    isolation.dispose();
  });

  test(
    'pause, seek, replay and explicit queue navigation work without autoplay',
    () async {
      final isolation = PlaybackIsolation();
      final players = <ControlledMusicPlayer>[];
      final music = MusicController(
        enabled: true,
        isolation: isolation,
        createPlayer: () {
          expect(isolation.previewReserved, isTrue);
          final player = ControlledMusicPlayer();
          players.add(player);
          return player;
        },
      )..setQueue([song('1'), song('2', audio: null), song('3')]);
      expect(players, isEmpty);
      await music.play(0);
      final first = players.single;
      expect(first.calls, [
        'open:https://a.animethemes.moe/Example-OP1.ogg',
        'play',
      ]);
      expect(music.playing, isTrue);
      first.durationEvents.add(const Duration(seconds: 90));
      first.positionEvents.add(const Duration(seconds: 20));
      expect(music.position.inSeconds, 20);
      await music.pause();
      expect(music.state, MusicPlaybackState.paused);
      await music.seek(const Duration(seconds: 500));
      expect(music.position.inSeconds, 90);
      expect(first.calls.last, 'seek:90');
      first.completedEvents.add(true);
      await settle();
      expect(players, hasLength(1));
      expect(music.state, MusicPlaybackState.paused);
      await music.play(0);
      expect(first.calls.sublist(first.calls.length - 2), ['seek:0', 'play']);
      expect(players, hasLength(1));
      await music.next();
      expect(music.current?.id, '3');
      expect(players, hasLength(2));
      expect(first.calls.sublist(first.calls.length - 2), ['stop', 'dispose']);
      expect(music.canNext, isFalse);
      expect(music.canPrevious, isTrue);
      await music.previous();
      expect(music.current?.id, '1');
      expect(players, hasLength(3));
      await music.close();
      music.dispose();
      isolation.dispose();
    },
  );

  test('episode readiness waits until real audio disposal completes', () async {
    final isolation = PlaybackIsolation();
    final player = ControlledMusicPlayer()..disposing = Completer<void>();
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      createPlayer: () => player,
    )..setQueue([song('1')]);
    await music.play(0);
    final episode = isolation.reserveEpisode();
    var ready = false;
    unawaited(episode.ready.then((_) => ready = true));
    await settle();
    expect(music.state, MusicPlaybackState.idle);
    expect(player.calls, containsAllInOrder(['stop', 'dispose']));
    expect(ready, isFalse);
    expect(isolation.previewReserved, isTrue);
    player.positionEvents.add(const Duration(seconds: 80));
    expect(music.position, Duration.zero);
    player.disposing!.complete();
    await episode.ready;
    expect(ready, isTrue);
    expect(isolation.previewReserved, isFalse);
    expect(isolation.tryAcquirePreview(), isNull);
    episode.release();
    await music.close();
    music.dispose();
    isolation.dispose();
  });

  test(
    'reservation during async creation disposes stale player before handoff',
    () async {
      final isolation = PlaybackIsolation();
      final creating = Completer<MusicPlaybackBackend>();
      final player = ControlledMusicPlayer()..disposing = Completer<void>();
      final music = MusicController(
        enabled: true,
        isolation: isolation,
        createPlayer: () => creating.future,
      )..setQueue([song('1')]);
      final starting = music.play(0);
      await settle();
      expect(isolation.previewReserved, isTrue);
      final episode = isolation.reserveEpisode();
      var ready = false;
      unawaited(episode.ready.then((_) => ready = true));
      creating.complete(player);
      await settle();
      expect(player.calls, ['stop', 'dispose']);
      expect(ready, isFalse);
      player.disposing!.complete();
      await starting;
      await episode.ready;
      expect(ready, isTrue);
      expect(player.calls, isNot(contains('play')));
      episode.release();
      await music.close();
      music.dispose();
      isolation.dispose();
    },
  );

  test(
    'revoking and immediately re-enabling cannot revive a pending open',
    () async {
      final isolation = PlaybackIsolation();
      final player = ControlledMusicPlayer()..opening = Completer<void>();
      final music = MusicController(
        enabled: true,
        isolation: isolation,
        createPlayer: () => player,
      )..setQueue([song('1')]);
      final starting = music.play(0);
      await settle();
      expect(player.calls, hasLength(1));
      music.setEnabled(false);
      music.setEnabled(true);
      music.setQueue([song('2')]);
      player.opening!.complete();
      await starting;
      await settle();
      expect(player.calls, isNot(contains('play')));
      expect(player.calls, containsAllInOrder(['stop', 'dispose']));
      expect(isolation.previewReserved, isFalse);
      expect(music.current, isNull);
      await music.close();
      music.dispose();
      isolation.dispose();
    },
  );

  test(
    'season or NSFW filtering stops removed theme and never starts replacement',
    () async {
      final isolation = PlaybackIsolation();
      final player = ControlledMusicPlayer();
      var created = 0;
      final music = MusicController(
        enabled: true,
        isolation: isolation,
        createPlayer: () {
          created++;
          return player;
        },
      )..setQueue([song('1')]);
      await music.play(0);
      music.setQueue([song('1')]);
      await settle();
      expect(music.playing, isTrue);
      expect(player.calls, isNot(contains('stop')));
      music.setQueue([song('1', anime: 2)]);
      await settle();
      expect(created, 1);
      expect(music.current, isNull);
      expect(music.playing, isFalse);
      expect(player.calls, containsAllInOrder(['stop', 'dispose']));
      expect(isolation.previewReserved, isFalse);
      await music.close();
      music.dispose();
      isolation.dispose();
    },
  );

  test('native error reports failure and releases resources', () async {
    final isolation = PlaybackIsolation();
    final player = ControlledMusicPlayer()..failStop = true;
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      createPlayer: () => player,
    )..setQueue([song('1')]);
    await music.play(0);
    player.errorEvents.add('native failure with a private raw URL');
    await settle();
    expect(music.issue, MusicPlaybackIssue.failed);
    expect(music.playing, isFalse);
    expect(player.calls, containsAllInOrder(['stop', 'dispose']));
    expect(isolation.previewReserved, isFalse);
    await music.close();
    music.dispose();
    isolation.dispose();
  });

  test(
    'disposing a page during open prevents play and waits for cleanup',
    () async {
      final isolation = PlaybackIsolation();
      final player = ControlledMusicPlayer()..opening = Completer<void>();
      final music = MusicController(
        enabled: true,
        isolation: isolation,
        createPlayer: () => player,
      )..setQueue([song('1')]);
      final starting = music.play(0);
      await settle();
      music.dispose();
      var closed = false;
      unawaited(music.close().then((_) => closed = true));
      await settle();
      expect(closed, isFalse);
      player.opening!.complete();
      await starting;
      await music.close();
      expect(closed, isTrue);
      expect(player.calls, isNot(contains('play')));
      expect(player.calls, containsAllInOrder(['stop', 'dispose']));
      expect(isolation.previewReserved, isFalse);
      isolation.dispose();
    },
  );

  test('failed disposal does not authorize a second native player', () async {
    final isolation = PlaybackIsolation();
    final player = ControlledMusicPlayer()..failDispose = true;
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      createPlayer: () => player,
    )..setQueue([song('1')]);
    await music.play(0);
    await music.stop();
    expect(music.issue, MusicPlaybackIssue.failed);
    expect(isolation.previewReserved, isTrue);
    expect(isolation.tryAcquirePreview(), isNull);
    await expectLater(music.close(), throwsStateError);
    music.dispose();
    isolation.dispose();
  });
}
