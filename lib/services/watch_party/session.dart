import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cloud.dart';
import 'destination.dart';
import 'protocol.dart';
import 'guild_directory.dart';
import 'lobby_socket.dart';
import 'room_link.dart';
import 'room_lobby.dart';
import 'relay.dart';
import 'tempo.dart';

enum PartyPhase {
  idle,
  connecting,
  hosting,
  waiting,
  synced,
  mismatch,
  reconnecting,
  ended,
  unavailable,
  full,
  capacity,
  failed,
}

/// All media access remains in the local player. Only a key already present in
/// the local playlist may be selected by an incoming playback event.
class PartyPlayer {
  const PartyPlayer({
    required this.read,
    required this.select,
    required this.seek,
    required this.play,
    required this.pause,
    required this.rate,
    this.temporaryRate,
    this.completed,
  });
  final PartyFrame? Function() read;
  final bool Function(String) select;
  final Future<void> Function(int) seek;
  final Future<void> Function() play, pause;
  final Future<void> Function(double) rate;
  final void Function(double?)? temporaryRate;
  final bool Function()? completed;
}

class PartySession {
  PartySession(
    this.player, {
    this.cloudRequest,
    this.cloudListen,
    this.lobbyConnect,
    this.location,
    this.browse,
    this.prepared,
    this.detailPrepared,
  });

  /// Standalone players can still use the original protocol. The desktop
  /// shell supplies these callbacks and owns the room across player routes.
  final PartyDestination? Function()? location;
  final Future<void> Function(PartyDestination?)? browse;
  final bool Function()? prepared;
  final bool Function(PartyDestination)? detailPrepared;
  bool get navigates => browse != null;
  PartyDestination? _destination;
  PartyDestination? get destination => _destination;
  String? _revision, _receipt;
  Map<String, String>? _trip;
  bool _holding = false, _opening = false;
  int? _waiting;
  bool get holding => _holding;
  bool _waitingForPlayback = false;
  bool get waitingForPlayback => following && _waitingForPlayback;
  int get waitingFor => _waiting ?? (_people - 1).clamp(0, 10);
  bool get preparing => _opening;
  Timer? _checkReady, _afterSeek;
  int _seekAttempts = 0;
  int? _pausedTarget;
  bool _resumeAfterWait = false;
  void _resetSeeks() {
    _pausedTarget = null;
    _seekAttempts = 0;
  }

  void _holdForGuest() {
    if (_holding || following || !navigates || _destination?.watching != true) {
      return;
    }
    _resumeAfterWait = player.read()?.playing == true;
    _holding = true;
    if (_resumeAfterWait) player.pause().ignore();
    _events.add(null);
    if (online) {
      _cloud?.publish();
    } else {
      _sample();
    }
  }

  void _withdraw() {
    _set(PartyPhase.waiting);
    if (_receipt == null) return;
    _receipt = null;
    if (online) {
      _cloud?.sync();
    } else {
      _send({'t': 'pending', 'pending': _revision});
    }
  }

  void _clearNavigation() {
    _resetSeeks();
    _destination = null;
    _revision = _receipt = null;
    _trip = null;
    _waitingForPlayback = false;
    _holding = _opening = false;
    _waiting = null;
    _checkReady?.cancel();
  }

  PartyData _navigationFields() => {
    'v': 2,
    if (!following && _trip != null) 'trip': _trip,
    if (following && _receipt != null) 'ready': _receipt,
    if (following && _receipt == null && _revision != null)
      'pending': _revision,
  };
  PartyFrame? _read() {
    final frame = player.read();
    if (!navigates || following) return frame;
    if (_destination?.episode != frame?.episode && _destination != null) {
      return null;
    }
    if (frame != null && (_holding || prepared?.call() == false)) {
      return PartyFrame(
        frame.episode,
        frame.position,
        frame.duration,
        false,
        frame.rate,
      );
    }
    return frame;
  }

  Future<void> move(PartyDestination target, {bool autoplay = false}) async {
    if (_invite == null ||
        !active ||
        following ||
        !navigates ||
        target.sameEpisode(_destination)) {
      return;
    }
    _afterSeek?.cancel();
    final id = _revision = newPartyKey();
    _destination = target;
    _resumeAfterWait = autoplay;
    _holding = target.watching
        ? autoplay
        : !target.home && detailPrepared != null;
    _waiting = null;
    _trip = null;
    if (_holding && player.read()?.playing == true) player.pause().ignore();
    _events.add(null);
    final trip = await target.seal(_invite!.room, id);
    if (_revision != id || _disposed || !active || following) return;
    _trip = trip;
    if (_connected) {
      if (online) {
        _cloud!.publish();
      } else {
        _sample();
      }
    }
  }

  void _releaseIfReady() {
    final target = _destination;
    if (!_holding ||
        !_connected ||
        following ||
        _waiting != 0 ||
        _trip == null ||
        target == null) {
      return;
    }
    if (!target.watching) {
      if (detailPrepared?.call(target) == false) return;
      _holding = false;
      _events.add(null);
      return;
    }
    if (target.episode != player.read()?.episode) return;
    final finished = player.completed?.call() == true;
    if (!finished && prepared?.call() == false) return;
    _holding = false;
    _events.add(null);
    if (!_resumeAfterWait || finished) return;
    final current = _revision;
    player.play().then((_) {
      if (_connected && current == _revision && !following) changed();
    }).ignore();
  }

  // Browsing, retries and readiness share the same local WebSocket. Keep
  // space for an immediate withdrawal and leave during a burst of changes.
  final _guestClock = Stopwatch()..start();
  final _guestMessages = <int>[];
  Timer? _deferredReady, _deferredProbe;
  Duration? _guestDelay() {
    if (online || !following) return null;
    final now = _guestClock.elapsedMilliseconds;
    const windowMs = 1050;
    _guestMessages.removeWhere((t) => now - t >= windowMs);
    if (_guestMessages.length < PartyRelay.guestMessagesPerSecond - 2) {
      return null;
    }
    return Duration(milliseconds: windowMs - (now - _guestMessages.first));
  }

  void _confirm() {
    if (!_connected ||
        !following ||
        _opening ||
        _revision == null ||
        _receipt == _revision ||
        _destination == null) {
      return;
    }
    final delay = _guestDelay();
    if (delay != null) {
      _deferredReady ??= Timer(delay, () {
        _deferredReady = null;
        // A queued receipt cannot outlive a selection or a decoder stall.
        if (_destination?.watching == true) {
          confirmPlayback();
        } else {
          confirmDetail();
        }
      });
      return;
    }
    _receipt = _revision;
    if (online) {
      _cloud?.sync();
    } else {
      _send({'t': 'ready', 'ready': _receipt});
    }
  }

  void _navigation(Map<String, dynamic> m) {
    if (!navigates || !active) return;
    final trip = m['trip'];
    if (trip is! Map || !PartyDestination.validEnvelope(trip)) return;
    final id = trip['id'] as String;
    if (!following) {
      if (id != _revision || m['waiting'] is! int) return;
      final waiting = m['waiting'] as int;
      if (waiting < 0 || waiting > 10) return;
      if (_waiting != waiting) {
        _waiting = waiting;
        _events.add(null);
      }
      if (waiting > 0) _holdForGuest();
      _releaseIfReady();
      return;
    }
    if (id != _revision) _waitingForPlayback = true;
    if (m['waiting'] is int) {
      final waiting = (m['waiting'] as int) > 0;
      if (_waitingForPlayback != waiting) {
        _waitingForPlayback = waiting;
        _events.add(null);
      }
    }
    // A probe on an existing socket does not invalidate its receipt.
    if (id == _revision) return;
    _deferredReady?.cancel();
    _deferredReady = null;
    _resetSeeks();
    _opening = true;
    _revision = id;
    _destination = null;
    _receipt = null;
    _latest = null;
    _haveSample = false;
    _checkReady?.cancel();
    _tempo?.clear();
    _set(PartyPhase.waiting);
    _events.add(null);
    unawaited(_follow(id, trip));
  }

  Future<void> _follow(String id, Map<dynamic, dynamic> trip) async {
    bool current() => active && following && _revision == id;
    try {
      final target = await PartyDestination.open(_invite!.room, trip);
      if (!current()) return;
      if (target == null) throw const FormatException();
      _destination = target;
      if (player.read()?.playing == true) await player.pause();
      if (!current()) return;
      await browse!(target);
      if (!current()) return;
      _opening = false;
      if (!target.watching) {
        confirmDetail();
      } else if (_haveSample) {
        _apply();
      }
      _events.add(null);
    } catch (_) {
      if (current()) {
        _opening = false;
        _set(PartyPhase.mismatch);
      }
    }
  }

  // A route change alone does not prove that the destination was loaded.
  // A delayed detail response can only acknowledge its matching page.
  void confirmDetail() {
    final target = _destination;
    if (target == null || target.watching || _opening || !_connected) return;
    if (!following) {
      _releaseIfReady();
    } else if (target.home || detailPrepared?.call(target) != false) {
      _confirm();
    }
  }

  // Matching releases can differ in duration by a few seconds. Calling
  // play() on a guest already at EOF makes mpv restart the old episode.
  // Keep its receipt while the host finishes, but still follow a rewind.
  bool _finishedTogether(PartyFrame remote, PartyFrame local) {
    if (player.completed?.call() != true || !remote.matches(local)) return false;
    final target = remote.target(_age.elapsedMilliseconds + _delay);
    final end = local.duration < remote.duration ? local.duration : remote.duration;
    return target >= end - (remote.playing ? 450 : 120);
  }

  void confirmPlayback() {
    if (!navigates ||
        _destination?.watching != true ||
        !following ||
        !_connected ||
        _opening) {
      return;
    }
    final local = player.read(), remote = _latest;
    if (local == null ||
        remote == null ||
        !remote.matches(local) ||
        local.episode != _destination?.episode) {
      _withdraw();
      return;
    }
    final finished = _finishedTogether(remote, local);
    if (!finished && prepared?.call() == false) {
      _withdraw();
      return;
    }
    _checkReady?.cancel();
    if (!finished && remote.correction(local, _age.elapsedMilliseconds + _delay) != null) {
      _withdraw();
      if (!remote.playing && _seekAttempts >= 3) {
        _set(PartyPhase.mismatch);
        return;
      }
      _checkReady = Timer(const Duration(milliseconds: 240), () {
        if (_connected && following && _haveSample) _apply();
      });
      return;
    }
    _resetSeeks();
    _confirm();
    _set(_receipt == _revision ? PartyPhase.synced : PartyPhase.waiting);
  }

  final PartyRequest? cloudRequest;
  final PartyListen? cloudListen;
  final LobbyConnect? lobbyConnect;
  Object? _discordPublisher;
  GuildBinding? _guild;
  String? _title;
  int? _episode;
  String? get guildLabel => _guild?.label;
  GuildRoom? _listing() {
    final activity = discordActivity;
    final title = _title;
    if (activity == null ||
        title == null ||
        _admissionCode == null ||
        _guild == null) {
      return null;
    }
    return (
      link: activity.link,
      title: title,
      episode: _episode,
      people: activity.people,
    );
  }

  bool get sharingPlayback => _discordPublisher != null;
  bool get spaceAvailable => people > 0 && people < 11;
  String? get _admissionCode =>
      sharingPlayback &&
          online &&
          spaceAvailable &&
          phase == PartyPhase.hosting &&
          !_disposed
      ? invitation
      : null;

  late final lobby = RoomLobby(
    connect: lobbyConnect,
    invitation: () => _admissionCode,
    directory: () =>
        _guild == null ? null : (server: _guild!, current: _listing),
    changed: () {
      if (!_disposed) _events.add(null);
    },
  );

  RoomActivity? get discordActivity {
    final link = lobby.link;
    return link == null ? null : (link: link, people: people);
  }

  /// Only the current player can revoke its advertising lease. Visibility
  /// belongs to this room and returns to hidden whenever the host leaves.
  void discordPlayback(
    Object publisher,
    bool visible, {
    GuildBinding? guild,
    String? title,
    int? episode,
  }) {
    if (_disposed || (!visible && !identical(publisher, _discordPublisher))) {
      return;
    }
    if (visible &&
        identical(publisher, _discordPublisher) &&
        identical(guild, _guild) &&
        title == _title &&
        episode == _episode) {
      return;
    }
    final rotate = visible && sharingPlayback && !identical(guild, _guild);
    _discordPublisher = visible ? publisher : null;
    _guild = visible ? guild : null;
    _title = visible ? title : null;
    _episode = visible ? episode : null;
    if (rotate) {
      lobby.republish();
    } else {
      lobby.refresh();
    }
    if (active) _events.add(null);
  }

  PartyCloud? _cloud;
  String? _cloudToken;
  bool get online => _invite?.online ?? false;
  ({String room, String member})? get medalProof =>
      online && people >= 2 && (phase == PartyPhase.synced || phase == PartyPhase.hosting)
          ? _cloud?.medalProof : null;
  bool get realtimeConnected => _cloud?.live ?? false;
  bool get recovering => _cloud?.recovering ?? false;
  bool get localNetwork => _invite?.endpoint.scheme == 'ws';
  int get attempt => _failures;
  bool _liveSample = false;
  bool _wasConnected = false;
  late final PartyTempo? _tempo = player.temporaryRate == null
      ? null
      : PartyTempo(player.temporaryRate!);
  final PartyPlayer player;
  final _events = StreamController<void>.broadcast();
  Stream<void> get changes => _events.stream;
  PartyPhase _phase = PartyPhase.idle;
  PartyPhase get phase => _phase;
  PartyBadge? badge;
  List<PartyBadge?> _badges = const [];
  List<PartyBadge?> get badges => _badges;
  int _people = 0;
  int get people => _people;
  bool get active =>
      !_disposed && (_invite != null || _phase == PartyPhase.connecting);
  bool get following => active && _owner == null;
  bool matchesInvitation(String code) =>
      active &&
      _invite?.code == PartyInvite.parse(code)?.code &&
      _invite != null;
  String? get joinedRoom =>
      _connected && following && online ? _invite?.room : null;
  String? get invitation => _owner != null && _connected ? _invite?.code : null;
  bool get canStart =>
      !_disposed && !active && (navigates || player.read() != null);

  WebSocket? _socket;
  PartyRelay? _relay;
  PartyInvite? _invite;
  String? _owner;
  int _version = 0, _failures = 0, _delay = 0;
  bool _connected = false, _disposed = false;
  Timer? _pulse, _timeout, _publish, _retry;
  final _roundTrip = Stopwatch();
  final _age = Stopwatch();
  PartyFrame? _latest;
  bool _haveSample = false, _applying = false, _pending = false;

  void _set(PartyPhase next) {
    if (_disposed || _phase == next) return;
    _phase = next;
    lobby.refresh();
    _events.add(null);
  }

  /// List interfaces only on explicit request. Never bind all interfaces.
  static Future<List<InternetAddress>> networks() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    return interfaces
        .expand((i) => i.addresses)
        .where((ip) => !ip.isLoopback && localAddress(ip))
        .toSet()
        .toList();
  }

  Future<void> hostOnline() async {
    if (!canStart) return;
    final key = _owner = newPartyKey();
    _invite = PartyInvite.internet(partyDigest(key));
    _set(PartyPhase.connecting);
    if (location?.call() case final destination?) await move(destination);
    if (_owner == key) await _connect();
  }

  Future<void> host({InternetAddress? address, Uri? relay}) async {
    if (!canStart) return;
    final version = ++_version;
    final key = _owner = newPartyKey();
    _set(PartyPhase.connecting);
    try {
      if (relay == null) {
        if (address == null || !localAddress(address)) {
          throw const FormatException();
        }
        final server = await PartyRelay.bind(
          address,
          localOwner: key,
          limit: 1,
        );
        if (version != _version) {
          await server.close();
          return;
        }
        _relay = server;
        relay = Uri(
          scheme: 'ws',
          host: address.address,
          port: server.port,
          path: '/party',
        );
      }
      if (PartyInvite.server(relay.toString()) != relay) {
        throw const FormatException();
      }
      _invite = PartyInvite(relay, partyDigest(key));
      if (location?.call() case final destination?) await move(destination);
      if (version == _version) await _connect();
    } catch (_) {
      if (version == _version) await leave(PartyPhase.failed);
    }
  }

  void Function(String)? _onJoined;

  Future<void> join(String code, {void Function(String)? onJoined}) async {
    if (!canStart) return;
    final invite = PartyInvite.parse(code);
    if (invite == null) {
      _set(PartyPhase.failed);
      return;
    }
    _invite = invite;
    _onJoined = invite.online ? onJoined : null;
    _set(PartyPhase.connecting);
    await _connect();
  }

  Future<void> _connect() async {
    final invite = _invite;
    if (invite == null || _disposed) return;
    final version = ++_version;
    void lost() => _lost(version);
    _timeout = Timer(const Duration(seconds: 8), lost);
    if (invite.online) {
      final cloud = _cloud = PartyCloud(
        invite: invite,
        badge: badge,
        token: _cloudToken ??= _owner ?? newPartyKey(),
        host: !following,
        resumeHost: _wasConnected && !following,
        read: _read,
        navigation: navigates ? _navigationFields : null,
        lost: lost,
        request: cloudRequest,
        listen: cloudListen,
        receive: (packet) {
          if (version == _version) _receive(packet);
        },
      );
      await cloud.start();
      return;
    }
    try {
      final socket = await WebSocket.connect(
        invite.endpoint.toString(),
        compression: CompressionOptions.compressionOff,
      );
      if (version != _version) {
        socket.close().ignore();
        return;
      }
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 10);
      socket.listen(
        (data) {
          if (version != _version) return;
          final m = readPartyMessage(data);
          if (m == null) {
            lost();
            return;
          }
          _receive(m);
        },
        onDone: lost,
        onError: (Object _) => lost(),
        cancelOnError: true,
      );
      _send({
        't': following ? 'join' : 'host',
        'key': _owner ?? invite.room,
        'badge': badge?.encode(),
        if (navigates) 'v': 2,
      });
    } catch (_) {
      lost();
    }
  }

  void _send(Map<String, Object?> message) {
    final s = _socket;
    if (s == null || s.readyState != WebSocket.open) return;
    try {
      s.add(jsonEncode(message));
      if (following) _guestMessages.add(_guestClock.elapsedMilliseconds);
    } catch (_) {
      _lost(_version);
    }
  }

  void _receive(Map<String, dynamic> m) {
    switch (m['t']) {
      case 'transport':
        _events.add(null);
      case 'ready':
        if (_connected) return;
        _timeout?.cancel();
        _connected = true;
        _wasConnected = true;
        _failures = 0;
        _set(following ? PartyPhase.waiting : PartyPhase.hosting);
        // The initial HTTP attempt can fail. Consume the invitation only
        // after a confirmed join, once, even if a retry made it through.
        final arrived = joinedRoom;
        final onJoined = _onJoined;
        _onJoined = null;
        if (arrived != null) onJoined?.call(arrived);
        if (following && !online) _probe();
        if (!following && !online && navigates) _sample();
        if (following && !online && _receipt != null) {
          _send({'t': 'ready', 'ready': _receipt});
        }
      case 'navigation':
        _navigation(m);
      case 'count':
        final n = m['n'];
        if (n is int && n > 0 && n <= 11) {
          final entries = m['badges'];
          if (entries is List && entries.length == n) {
            final incoming = entries
                .map(PartyBadge.parse)
                .toList(growable: false);
            if (n == _people &&
                incoming.indexed.every(
                  (e) =>
                      e.$1 < _badges.length &&
                      e.$2?.name == _badges[e.$1]?.name &&
                      e.$2?.color == _badges[e.$1]?.color,
                )) {
              return;
            }
            _badges = List.unmodifiable(incoming);
          } else if (n == _people) {
            return;
          } else {
            _badges = const [];
          }
          if (online && _people > 0 && n > _people && !following) {
            _waiting = null;
            _holdForGuest();
          }
          _people = n;
          lobby.refresh();
          _events.add(null);
        }
      case 'sync':
        if (_connected && !following && m['id'] is int) _sample(m['id'] as int);
      case 'state':
        if (!_connected || !following) return;
        if (m['trip'] != null) _navigation(m);
        if (m['revision'] != null && m['revision'] != _revision && navigates) {
          _cloud?.sync();
          return;
        }
        final frame = PartyFrame.parse(m['frame']);
        if (frame == null && m['frame'] != null) return;
        if (online) {
          _liveSample = m['live'] == true;
          _delay = m['elapsed'] as int;
          _pulse?.cancel();
          if (frame?.playing == true) {
            _pulse = Timer.periodic(const Duration(seconds: 3), (_) {
              if (_connected && following && _haveSample) _apply();
            });
          }
        }
        final answered = m['reply'] == true && _roundTrip.isRunning;
        if (answered) {
          _roundTrip.stop();
          _delay = (_roundTrip.elapsedMilliseconds ~/ 2).clamp(0, 1500).toInt();
          _timeout?.cancel();
        }
        // A play broadcast can arrive just after a paused probe. Switch the
        // cadence immediately, without deferring it on every position update.
        if (!online &&
            !_roundTrip.isRunning &&
            (answered || !_haveSample || _latest?.playing != frame?.playing)) {
          _pulse?.cancel();
          _pulse = Timer(
            Duration(
              seconds: frame == null
                  ? 1
                  : frame.playing
                  ? 3
                  : 10,
            ),
            _probe,
          );
        }
        if (_waitingForPlayback && frame?.playing == true) {
          _waitingForPlayback = false;
          _events.add(null);
        }
        _latest = frame;
        _haveSample = true;
        _age
          ..reset()
          ..start();
        _apply();
      case 'end':
        unawaited(leave(PartyPhase.ended));
      case 'capacity':
        unawaited(leave(PartyPhase.capacity));
      case 'full':
        unawaited(leave(PartyPhase.full));
      case 'missing':
        if (_phase == PartyPhase.reconnecting && !online) {
          _lost(_version);
        } else {
          unawaited(leave(PartyPhase.unavailable));
        }
      case 'retry':
        _lost(_version);
    }
  }

  void _probe() {
    if (!_connected || !following || _roundTrip.isRunning) return;
    _pulse?.cancel();
    if (_deferredProbe != null) return;
    final delay = _guestDelay();
    if (delay != null) {
      _deferredProbe = Timer(delay, () {
        _deferredProbe = null;
        _probe();
      });
      return;
    }
    final version = _version;
    _roundTrip
      ..reset()
      ..start();
    _timeout = Timer(const Duration(seconds: 7), () => _lost(version));
    _send({'t': 'sync'});
  }

  void _sample([int? id]) {
    _send({
      't': 'state',
      'frame': _read()?.toMap(),
      if (navigates && _trip != null) 'trip': _trip,
      if (id != null) 'id': id,
    });
  }

  /// Native seek() acknowledges a command before the new position is
  /// necessarily visible. In particular a paused decoder might then emit
  /// no other events until the next heartbeat. Only publish the last seek
  /// in a burst once the clock catches up, with a bounded keyframe fallback.
  void hostSeeked(int targetMs) {
    _afterSeek?.cancel();
    if (!_connected || following) return;
    final before = player.read();
    if (before == null) return;
    final target = targetMs.clamp(0, before.duration);
    final revision = _revision;
    const delays = [32, 48, 80, 120, 240, 480, 800];
    var step = 0;
    void confirm() {
      _afterSeek = null;
      if (!_connected || following || revision != _revision) return;
      final frame = player.read();
      if (frame == null || frame.episode != before.episode) return;
      if ((frame.position - target).abs() <= 120 || step == delays.length) {
        changed();
      } else {
        _afterSeek = Timer(Duration(milliseconds: delays[step++]), confirm);
      }
    }

    confirm();
  }

  /// Called only for discrete state changes, never for position ticks.
  void changed() {
    if (!_connected) return;
    if (!following) _releaseIfReady();
    if (following) {
      if (_haveSample) _apply();
    } else if (_cloud != null) {
      _cloud!.publish();
    } else if (_people > 1 && _publish == null) {
      _publish = Timer(const Duration(milliseconds: 85), () {
        _publish = null;
        if (_connected && !following && _people > 1) _sample();
      });
    }
  }

  void resync() {
    if (!_connected || !following) return;
    _resetSeeks();
    if (_cloud != null) {
      _cloud!.sync(force: true);
    } else {
      _probe();
    }
  }

  // Serialise player commands. A burst during an asynchronous seek replaces
  // the pending sample instead of queuing now obsolete seeks.
  void _apply() {
    if (_opening) return;
    _pending = true;
    if (!_applying) unawaited(_drain());
  }

  Future<void> _drain() async {
    _applying = true;
    try {
      while (_pending && _connected && following) {
        _pending = false;
        final version = _version;
        final remote = _latest;
        final revision = _revision;
        bool current() =>
            version == _version &&
            revision == _revision &&
            !_opening &&
            !_pending &&
            following &&
            _connected;
        try {
          // Home and detail pages have no decoder. A probe with an empty
          // frame must not revoke the acknowledgment for a loaded page.
          if (_destination?.watching == false) {
            confirmDetail();
            continue;
          }
          final local = player.read();
          if (_revision != null &&
              remote != null &&
              remote.episode != _destination?.episode) {
            continue;
          }
          if (!_liveSample ||
              remote == null ||
              !remote.playing ||
              local == null ||
              !local.playing ||
              !remote.matches(local)) {
            _tempo?.clear();
          }
          if (local == null) {
            _withdraw();
            continue;
          }
          if (remote == null || !remote.matches(local)) {
            _withdraw();
            if (local.playing) await player.pause();
            if (!current()) continue;
            if (remote == null) {
              _set(PartyPhase.waiting);
              continue;
            }
            if (local.episode != remote.episode &&
                player.select(remote.episode)) {
              _set(PartyPhase.waiting);
              continue;
            }
            _set(PartyPhase.mismatch);
            continue;
          }
          if (_finishedTogether(remote, local)) {
            if (navigates) confirmPlayback();
            continue;
          }
          if (!remote.playing && local.playing) await player.pause();
          if (!current()) continue;
          if ((remote.rate - (_tempo?.base ?? local.rate)).abs() > .01) {
            _tempo?.clear();
            await player.rate(remote.rate);
          }
          if (!current()) continue;
          final now = player.read();
          if (now == null || !remote.matches(now)) continue;
          final seek = remote.correction(
            now,
            _age.elapsedMilliseconds + _delay,
          );
          if (seek != null) {
            if (!remote.playing && navigates) {
              if (_pausedTarget != seek) {
                _resetSeeks();
                _pausedTarget = seek;
              }
              if (_seekAttempts >= 3) {
                _withdraw();
                _set(PartyPhase.mismatch);
                continue;
              }
              _seekAttempts++;
            } else {
              _resetSeeks();
            }
            _tempo?.clear();
            await player.seek(seek);
          } else if (_liveSample && remote.playing && now.playing) {
            _tempo?.adjust(
              remote.target(_age.elapsedMilliseconds + _delay) - now.position,
              remote.rate,
            );
          }
          if (!current()) continue;
          final next = player.read();
          if (next == null || !remote.matches(next)) continue;
          if (remote.playing && !next.playing && !_finishedTogether(remote, next)) {
            await player.play();
            // Measure once the decoder actually starts. Seeking for network-sized
            // errors can take longer than the whole offset, especially on HTTP.
            if (current() && _liveSample && _tempo != null) {
              final started = player.read();
              if (started != null &&
                  started.playing &&
                  remote.matches(started)) {
                _tempo.adjust(
                  remote.target(_age.elapsedMilliseconds + _delay) -
                      started.position,
                  remote.rate,
                );
              }
            }
          }
          if (current()) {
            if (navigates && _destination?.watching == true) {
              confirmPlayback();
            } else {
              _set(PartyPhase.synced);
            }
          }
        } catch (_) {
          if (current()) _set(PartyPhase.waiting);
        }
      }
    } finally {
      _applying = false;
    }
  }

  void _detach({bool leaving = false}) {
    // The decoder may stall during backoff. Rejoin as pending until a fresh
    // host snapshot confirms the current episode and local readiness.
    if (following && _destination?.watching == true) {
      _receipt = null;
      _waitingForPlayback = true;
    }
    _deferredReady?.cancel();
    _deferredProbe?.cancel();
    _deferredReady = _deferredProbe = null;
    _guestMessages.clear();
    _tempo?.clear();
    _checkReady?.cancel();
    _afterSeek?.cancel();
    _waiting = null;
    _cloud?.close(leave: leaving);
    _cloud = null;
    ++_version;
    _connected = false;
    _timeout?.cancel();
    _retry?.cancel();
    _publish?.cancel();
    _publish = null;
    _pulse?.cancel();
    _roundTrip.stop();
    _age.stop();
    _pending = false;
    _haveSample = false;
    _latest = null;
    _delay = 0;
    _liveSample = false;
    _people = 0;
    lobby.refresh();
    _badges = const [];
    _socket?.close().ignore();
    _socket = null;
  }

  void _lost(int version) {
    if (version != _version || _invite == null) return;
    final shouldPause = following && _connected;
    _detach();
    if (shouldPause) player.pause().ignore();
    if (++_failures > (online && _wasConnected ? 7 : 5)) {
      unawaited(leave(PartyPhase.failed));
      return;
    }
    if (_phase == PartyPhase.reconnecting) {
      _events.add(null);
    } else {
      _set(PartyPhase.reconnecting);
    }
    _retry = Timer(Duration(seconds: 1 << (_failures - 1).clamp(0, 3)), () {
      if (_phase == PartyPhase.reconnecting && !_disposed) {
        unawaited(_connect());
        _events.add(null);
      }
    });
  }

  // Only shorten a scheduled backoff. Never start a second connection
  // while an existing attempt is still awaiting a response.
  bool get canRetry =>
      _phase == PartyPhase.reconnecting && _retry?.isActive == true;
  void retryNow() {
    if (!canRetry) return;
    _retry!.cancel();
    unawaited(_connect());
    _events.add(null);
  }

  Future<void> leave([PartyPhase result = PartyPhase.idle]) async {
    lobby.close();
    final returnHome =
        following &&
        navigates &&
        _wasConnected &&
        (result == PartyPhase.ended || result == PartyPhase.unavailable);
    if (_connected && !online) _send({'t': 'leave'});
    // During backoff the transport has been detached but the lease is live.
    PartyCloud? closing = result == PartyPhase.idle ? _cloud : null;
    if (result == PartyPhase.idle &&
        closing == null &&
        online &&
        _wasConnected &&
        _cloudToken != null) {
      closing = PartyCloud(
        invite: _invite!,
        token: _cloudToken!,
        host: !following,
        navigation: navigates ? _navigationFields : null,
        read: _read,
        receive: (_) {},
        lost: () {},
        request: cloudRequest,
      );
      closing.close(leave: true);
    }
    _detach(leaving: result == PartyPhase.idle);
    _clearNavigation();
    _cloudToken = null;
    _onJoined = null;
    badge = null;
    _wasConnected = false;
    _failures = 0;
    _owner = null;
    _invite = null;
    final relay = _relay;
    _relay = null;
    _set(result);
    if (returnHome) browse!(null).ignore();
    if (relay != null) await relay.close();
    if (closing != null) {
      // Give the final lease write a chance to arrive before desktop shutdown.
      await closing.done.timeout(const Duration(seconds: 3), onTimeout: () {});
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await leave();
    await _events.close();
  }
}
