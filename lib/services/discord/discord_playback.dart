import 'dart:async';
import 'dart:io';

import 'package:dart_discord_presence/dart_discord_presence.dart';
import 'package:hive/hive.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/services/watch_party/guild_directory.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:media_kit/media_kit.dart';

import 'desktop_ipc.dart';
import 'discord_episode.dart';

enum DiscordLink { idle, connecting, sent, unavailable, rejected }

/// A local receipt for the last IPC write. Never keep the source media,
/// account data, error payloads or a previously disabled title here.
class DiscordActivity {
  const DiscordActivity(
    this.link, [
    this.title,
    this.state,
    this.buttons = const [],
  ]);
  final List<String> buttons;
  final DiscordLink link;
  final String? title, state;
}

/// One sender per consent period and episode. Never wait for Discord to
/// start playback. Keep just the latest pending state while IPC is busy.
class DiscordSender {
  DiscordSender(
    this.options,
    this.episode, {
    required this.es,
    this.notify,
    this.room,
    this.guild,
    DiscordRPC Function()? create,
  }) : _create = create ?? DiscordRPC.new;

  final DiscordOptions options;
  final DiscordEpisode episode;
  final PartySession? room;
  final GuildBinding? guild;
  RoomActivity? _sentRoom;
  final bool es;
  final void Function(DiscordActivity)? notify;
  StreamSubscription<DiscordErrorEvent>? _errors;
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
      _sentRoom == room?.discordActivity &&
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
        notify?.call(const DiscordActivity(DiscordLink.connecting));
        await connectDiscord(
          rpc,
          options.applicationId,
        ).timeout(const Duration(seconds: 4));
        if (_closed || !identical(_rpc, rpc)) return;
        _errors = rpc.onError.listen((_) {
          if (identical(_rpc, rpc)) {
            notify?.call(const DiscordActivity(DiscordLink.rejected));
            unawaited(close());
          }
        });
        _disconnect = rpc.onDisconnected.listen((_) {
          if (identical(_rpc, rpc)) _lost();
        });
      }
      final state = _latest!;
      if (_closed || !identical(_rpc, rpc)) return;
      final activity = room?.discordActivity;
      final presence = episode.render(options, state, es: es, room: activity);
      await rpc.setPresence(presence).timeout(const Duration(seconds: 2));
      if (_closed || !identical(_rpc, rpc)) return;
      _sent = state;
      _sentRoom = activity;
      room?.discordPlayback(
        this,
        episode.canLink(options),
        guild: options.applicationId == DiscordOptions.eriId ? guild : null,
        title: presence.details,
        episode: episode.episodeNumber,
      );
      notify?.call(
        DiscordActivity(DiscordLink.sent, presence.details, presence.state, [
          for (final button in presence.buttons ?? const <DiscordButton>[])
            button.label,
        ]),
      );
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
    notify?.call(const DiscordActivity(DiscordLink.unavailable));
    unawaited(_release(clear: false));
    _timer?.cancel();
    _timer = null;
    // Discord may have been launched after the episode started.
    _schedule(const Duration(seconds: 45));
  }

  Future<void> _release({required bool clear}) async {
    _sentRoom = null;
    room?.discordPlayback(this, false);
    final rpc = _rpc;
    _rpc = null;
    _errors?.cancel().ignore();
    _errors = null;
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
  VoidCallback? _guildChange;
  final _events = <StreamSubscription<dynamic>>[];
  DiscordSender? _sender;
  int _generation = 0, _revision = 0;
  static DiscordPlayback? _owner;
  // A previous sender must finish clearing its activity before the next
  // one publishes. Only IPC configuration waits for it, never the player.
  static Future<void> _clearing = Future.value();
  final activity = ValueNotifier(const DiscordActivity(DiscordLink.idle));
  void _retire(DiscordSender sender) {
    _clearing = Future.wait([
      _clearing,
      sender.close(),
    ]).then<void>((_) {}, onError: (Object _) {});
  }

  void attach(
    Player player,
    DiscordEpisode Function() metadata, {
    bool download = false,
    double Function()? playbackSpeed,
    bool Function()? waiting,
    Stream<void>? roomChanges,
    PartySession? room,
  }) {
    if (!supported) return;
    final previous = _owner;
    if (previous != null) unawaited(previous.close());
    _owner = this;
    final generation = ++_generation;
    Future<void> configure() async {
      if (generation != _generation) return;
      final stop = _stop();
      final revision = _revision;
      await stop;
      if (generation != _generation || revision != _revision) return;
      try {
        final options = DiscordOptions.read(
          JiruHubStorage.getSetting(SettingKey.discordPresence),
        );
        if (!options.active || (download && !options.downloads)) return;
        final es = JiruHubStorage.getSetting(SettingKey.language) == 'es';
        _listen(
          player,
          metadata(),
          options,
          es,
          playbackSpeed,
          waiting,
          roomChanges ?? room?.changes,
          download ? null : room,
        );
      } catch (_) {
        unawaited(_stop());
      }
    }

    try {
      if (!download && room != null) {
        _guildChange = () => unawaited(configure());
        JiruHubStorage.discordGuild.addListener(_guildChange!);
      }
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
    double Function()? playbackSpeed,
    bool Function()? waiting,
    Stream<void>? roomChanges,
    PartySession? room,
  ) {
    final revision = ++_revision;
    int? lastSecond;
    void publish() {
      if (revision != _revision) return;
      final state = player.state;
      if (state.completed) {
        final previous = _sender;
        _sender = null;
        if (previous != null) _retire(previous);
        activity.value = const DiscordActivity(DiscordLink.idle);
        return;
      }
      if (_sender == null && activity.value.link == DiscordLink.idle) {
        activity.value = const DiscordActivity(DiscordLink.connecting);
      }
      final sender = _sender ??= DiscordSender(
        options,
        episode,
        es: es,
        create: _create,
        room: room,
        guild: room == null ? null : JiruHubStorage.discordGuild.value,
        notify: (update) {
          if (revision == _revision && _sender != null) activity.value = update;
        },
      );
      final held = waiting?.call() == true;
      sender.update(
        PresenceTime(
          playing: state.playing && !state.buffering && !held,
          buffering: state.buffering && !held,
          waiting: held,
          seconds: episode.seconds(state.position),
          duration: episode.duration(state.duration),
          // Temporary room drift corrections do not change viewing speed.
          speed: playbackSpeed?.call() ?? state.rate,
          now: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
    }

    if (roomChanges != null) _events.add(roomChanges.listen((_) => publish()));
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
    activity.value = const DiscordActivity(DiscordLink.idle);
    if (sender != null) _retire(sender);
    final pending = [_clearing, for (final sub in _events) sub.cancel()];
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
    if (_guildChange != null) {
      JiruHubStorage.discordGuild.removeListener(_guildChange!);
      _guildChange = null;
    }
    final stop = _stop();
    return Future.wait<void>([
      stop,
      if (settings != null) settings.cancel(),
    ]).then<void>((_) {}, onError: (Object _) {});
  }
}
