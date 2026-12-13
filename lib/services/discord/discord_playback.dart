import 'dart:async';
import 'dart:io';

import 'package:dart_discord_presence/dart_discord_presence.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:media_kit/media_kit.dart';

import 'discord_episode.dart';

/// One sender per consent period and episode. Never wait for Discord to
/// start playback. Keep just the latest pending state while IPC is busy.
class DiscordSender {
  DiscordSender(
    this.options,
    this.episode, {
    required this.es,
    DiscordRPC Function()? create,
  }) : _create = create ?? DiscordRPC.new;

  final DiscordOptions options;
  final DiscordEpisode episode;
  final bool es;
  final DiscordRPC Function() _create;
  DiscordRPC? _rpc;
  StreamSubscription<DiscordDisconnectedEvent>? _disconnect;
  Timer? _timer;
  PresenceTime? _latest, _sent;
  bool _closed = false, _busy = false;
  final _sinceUpdate = Stopwatch();

  void update(PresenceTime value) {
    if (_closed || !options.active) return;
    _latest = value;
    if (_busy || _timer != null || _unchanged) return;
    // Coalesce initial duration/seek events and rapid play/pause/seek bursts.
    final delay = _sinceUpdate.isRunning
        ? (5000 - _sinceUpdate.elapsedMilliseconds).clamp(200, 5000).toInt()
        : 350;
    _schedule(Duration(milliseconds: delay));
  }

  bool get _unchanged =>
      _sent != null &&
      _latest != null &&
      _sent!.sameDisplay(_latest!, details: options.details);

  void _schedule(Duration delay) {
    if (_closed || _timer != null) return;
    _timer = Timer(delay, () {
      _timer = null;
      if (!_closed && !_busy && !_unchanged) {
        // The optional IPC client owns asynchronous socket listeners. Late
        // transport errors must not escape into the playback error handler.
        runZonedGuarded(() => unawaited(_send()), (_, _) => _lost());
      }
    });
  }

  Future<void> _send() async {
    _busy = true;
    try {
      final rpc = _rpc ??= _create();
      if (!rpc.isConnected) {
        await rpc
            .initialize(options.applicationId)
            .timeout(const Duration(seconds: 4));
        if (_closed || !identical(_rpc, rpc)) return;
        _disconnect = rpc.onDisconnected.listen((_) {
          if (identical(_rpc, rpc)) _lost();
        });
      }
      final state = _latest!;
      if (_closed || !identical(_rpc, rpc)) return;
      await rpc
          .setPresence(episode.render(options, state, es: es))
          .timeout(const Duration(seconds: 2));
      if (_closed || !identical(_rpc, rpc)) return;
      _sent = state;
      _sinceUpdate
        ..reset()
        ..start();
    } catch (_) {
      _lost();
    } finally {
      _busy = false;
      if (!_closed && _latest != null) update(_latest!);
    }
  }

  void _lost() {
    if (_closed) return;
    _sent = null;
    unawaited(_release(clear: false));
    _timer?.cancel();
    _timer = null;
    // Discord may have been launched after the episode started.
    _schedule(const Duration(seconds: 45));
  }

  Future<void> _release({required bool clear}) async {
    final rpc = _rpc;
    _rpc = null;
    final disconnect = _disconnect;
    _disconnect = null;
    // Detach immediately. A completed or slow event stream must never delay
    // clearing activity after the user has withdrawn consent.
    disconnect?.cancel().ignore();
    if (rpc == null) return;
    try {
      if (clear && rpc.isConnected) {
        await rpc.clearPresence().timeout(const Duration(milliseconds: 300));
      }
    } catch (_) {
      // A disappearing desktop client must not block player teardown.
    } finally {
      try {
        await rpc.dispose().timeout(const Duration(milliseconds: 400));
      } catch (_) {}
    }
  }

  Future<void> close() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    _latest = _sent = null;
    _sinceUpdate.stop();
    return _release(clear: true);
  }
}

/// Attach only to an opened, built-in episode player. No player subscriptions,
/// timers, metadata resolution or IPC when the user has not opted in.
class DiscordPlayback {
  DiscordPlayback({DiscordRPC Function()? create}) : _create = create;
  static bool get supported => Platform.isLinux || Platform.isWindows;
  final DiscordRPC Function()? _create;
  StreamSubscription<BoxEvent>? _settings;
  final _events = <StreamSubscription<dynamic>>[];
  DiscordSender? _sender;
  int _generation = 0, _revision = 0;
  static DiscordPlayback? _owner;

  void attach(
    Player player,
    DiscordEpisode Function() metadata, {
    bool download = false,
  }) {
    if (!supported) return;
    final previous = _owner;
    if (previous != null) unawaited(previous.close());
    _owner = this;
    final generation = ++_generation;
    void configure() {
      if (generation != _generation) return;
      unawaited(_stop());
      try {
        final options = DiscordOptions.read(
          JiruHubStorage.getSetting(SettingKey.discordPresence),
        );
        if (!options.active || (download && !options.downloads)) return;
        final es = JiruHubStorage.getSetting(SettingKey.language) == 'es';
        _listen(player, metadata(), options, es);
      } catch (_) {
        unawaited(_stop());
      }
    }

    try {
      _settings = JiruHubStorage.settings
          .watch(key: SettingKey.discordPresence)
          .listen(
            (_) => configure(),
            onError: (Object _) => unawaited(close()),
          );
      configure();
    } catch (_) {
      unawaited(close());
    }
  }

  void _listen(
    Player player,
    DiscordEpisode episode,
    DiscordOptions options,
    bool es,
  ) {
    final revision = ++_revision;
    int? lastSecond;
    void publish() {
      if (revision != _revision) return;
      final state = player.state;
      if (state.completed) {
        final previous = _sender;
        _sender = null;
        if (previous != null) unawaited(previous.close());
        return;
      }
      final sender = _sender ??= DiscordSender(
        options,
        episode,
        es: es,
        create: _create,
      );
      sender.update(
        PresenceTime(
          playing: state.playing && !state.buffering,
          seconds: episode.seconds(state.position),
          duration: episode.duration(state.duration),
          speed: state.rate,
          now: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
    }

    final events = player.stream;
    for (final stream in <Stream<dynamic>>[
      events.playing,
      events.buffering,
      events.completed,
      events.duration,
      events.rate,
    ]) {
      _events.add(stream.listen((_) => publish()));
    }
    if (options.details) {
      _events.add(
        events.position.listen((position) {
          if (lastSecond == position.inSeconds) return;
          lastSecond = position.inSeconds;
          publish();
        }),
      );
    }
    publish();
  }

  Future<void> _stop() {
    ++_revision;
    final sender = _sender;
    _sender = null;
    final pending = [
      if (sender != null) sender.close(),
      for (final sub in _events) sub.cancel(),
    ];
    _events.clear();
    return Future.wait<void>(
      pending,
    ).then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> close() {
    ++_generation;
    if (identical(_owner, this)) _owner = null;
    final settings = _settings;
    _settings = null;
    final stop = _stop();
    return Future.wait<void>([
      stop,
      if (settings != null) settings.cancel(),
    ]).then<void>((_) {}, onError: (Object _) {});
  }
}
