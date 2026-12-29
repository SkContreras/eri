import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'guild_directory.dart';
import 'lobby_socket.dart';
import 'protocol.dart';
import 'room_link.dart';

final _exchange = X25519();
final _cipher = AesGcm.with256bits();
final _derive = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

String _encode(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');
List<int> _decode(String encoded) =>
    base64Url.decode(base64Url.normalize(encoded));

/// Fresh keys per publication and per visitor. A broadcast listener can see
/// the ephemeral public keys but cannot read a nickname or a bearer invite.
/// Bind each exchange to both peers, the selected mode and message direction.
Future<SecretKey> _shared(
  KeyPair local,
  String remote,
  RoomLink link,
  String guest,
) async {
  final peer = SimplePublicKey(_decode(remote), type: KeyPairType.x25519);
  final shared = await _exchange.sharedSecretKey(
    keyPair: local,
    remotePublicKey: peer,
  );
  try {
    if ((await shared.extractBytes()).every((b) => b == 0)) {
      throw const FormatException('Invalid public key');
    }
    return await _derive.deriveKey(
      secretKey: shared,
      nonce: ascii.encode('eri-room-lobby-v1'),
      info: ascii.encode('${link.code}/$guest'),
    );
  } finally {
    shared.destroy();
  }
}

Future<String> _seal(SecretKey key, String event, String value) async {
  final box = await _cipher.encrypt(
    utf8.encode(jsonEncode([_now(), value])),
    secretKey: key,
    aad: ascii.encode(event),
  );
  return _encode(box.concatenation());
}

Future<String?> _open(SecretKey key, String event, String box) async {
  if (box.length > 512 || box.length < 40) return null;
  try {
    final data = await _cipher.decrypt(
      SecretBox.fromConcatenation(_decode(box), nonceLength: 12, macLength: 16),
      secretKey: key,
      aad: ascii.encode(event),
    );
    final tuple = jsonDecode(utf8.decode(data));
    if (tuple is List &&
        tuple.length == 2 &&
        tuple[0] is int &&
        tuple[1] is String &&
        (_now() - (tuple[0] as int)).abs() <= 90) {
      return tuple[1] as String;
    }
  } catch (_) {
    /* An unauthenticated packet has no effect. */
  }
  return null;
}

enum Admission { accepted, declined, unavailable, expired, cancelled }

class LobbyResult {
  const LobbyResult(this.status, [this.invite]);
  final Admission status;
  final String? invite;
}

class RoomRequest {
  RoomRequest._(this.name, this._peer, this._secret);
  final String name, _peer;
  final SecretKey _secret;
  String _response = 'wait';
  final _sinceRequest = Stopwatch()..start();
  Timer? _timer;
  void _dispose() {
    _timer?.cancel();
    _secret.destroy();
  }
}

String? guestName(String input) {
  final name = input.trim();
  return name.isNotEmpty &&
          name.runes.length <= 24 &&
          !RegExp(
            r'[:/\\@\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069]',
          ).hasMatch(name) &&
          !name.startsWith('ERI')
      ? name
      : null;
}

/// Host-side admission. Each mode change invalidates every previous link.
/// There is no listener while playback is private, offline or the room is full.
class RoomLobby {
  RoomLobby({
    required this.invitation,
    required this.changed,
    LobbyConnect? connect,
    this.directory,
    this.requestTimeout = const Duration(seconds: 55),
  }) : _connect = connect ?? LobbySocket.connect;

  final String? Function() invitation;
  final void Function() changed;
  final LobbyConnect _connect;
  final Duration requestTimeout;
  final GuildIndex? Function()? directory;
  GuildStatus _status = GuildStatus.offline;
  GuildStatus get directoryStatus =>
      link == null ? GuildStatus.offline : _status;
  RoomVisibility _mode = RoomVisibility.hidden;
  RoomVisibility get mode => _mode;
  RoomLink? _link;
  RoomLink? get link => invitation() == null ? null : _link;
  LobbySocket? _socket;
  KeyPair? _host;
  int _generation = 0;
  bool _connecting = false, _failed = false;
  bool get connecting => _connecting;
  bool get failed => _failed;
  final _requests = <String, RoomRequest>{};
  final _working = <String>{};
  int _window = 0, _attempts = 0, _packets = 0;
  List<RoomRequest> get pending => _requests.values
      .where((item) => item._response == 'wait')
      .toList(growable: false);

  void select(RoomVisibility mode) {
    if (_mode == mode && !_failed) return;
    _stop();
    _mode = mode;
    refresh();
    changed();
  }

  void refresh() {
    if (_mode == RoomVisibility.hidden || invitation() == null) {
      if (_link != null || _connecting || _failed) {
        _stop();
        changed();
      }
      return;
    }
    if (_link != null || _connecting || _failed) return;
    _connecting = true;
    unawaited(_start(++_generation));
  }

  Future<void> _start(int generation) async {
    try {
      final keys = await _exchange.newKeyPair();
      if (_generation != generation) {
        keys.destroy();
        return;
      }
      _host = keys;
      final public = await keys.extractPublicKey();
      if (_generation != generation) return;
      final handle = RoomLink.forHost(_mode, public.bytes);
      final socket = await _connect(handle, (event, peer, box) {
        if (_generation == generation && event == 'ask') {
          unawaited(_ask(peer, box));
        }
      }, () => _lost(generation));
      if (_generation != generation) {
        socket.close();
        return;
      }
      _socket = socket;
      _link = handle;
      _connecting = false;
      refresh();
      final index = directory?.call();
      if (index != null && link != null && socket is DirectorySocket) {
        (socket as DirectorySocket).listenForRooms(
          GuildDirectory(
            index.server,
            () => generation == _generation && link != null
                ? index.current()
                : null,
            (status) {
              if (generation != _generation ||
                  link == null ||
                  status == _status) {
                return;
              }
              _status = status;
              changed();
            },
          ),
        );
      }
      changed();
    } catch (_) {
      _lost(generation);
    }
  }

  void _lost(int generation) {
    if (_generation != generation) return;
    _stop();
    _failed = true;
    changed();
  }

  Future<void> _ask(String peer, String envelope) async {
    final current = link, host = _host, generation = _generation;
    if (current == null ||
        host == null ||
        !RoomLink.validKey(peer) ||
        current.key == peer ||
        _working.contains(peer) ||
        _working.length >= 4) {
      return;
    }
    final existing = _requests[peer];
    if (_now() - _window >= 10) {
      _window = _now();
      _attempts = _packets = 0;
    }
    // Bound key exchanges and resident state even if a public URL is reposted.
    if (++_packets > 80 ||
        (existing == null && (++_attempts > 16 || _requests.length >= 48))) {
      return;
    }
    _working.add(peer);
    SecretKey? owned;
    try {
      final secret =
          existing?._secret ??
          (owned = await _shared(host, peer, current, peer));
      final value = await _open(secret, 'ask', envelope);
      if (_generation != generation || link == null || value == null) return;
      if (existing != null) {
        if (_requests[peer] != existing) return;
        if (value == 'cancel') {
          if (existing._response == 'wait') _decide(existing, 'deny');
          return;
        }
        // Real clients resend every four seconds. Always honor cancellation.
        if (value == 'join:${existing.name}' &&
            existing._sinceRequest.elapsedMilliseconds >= 750) {
          existing._sinceRequest.reset();
          await _reply(existing);
        }
        return;
      }
      if (!value.startsWith('join:')) return;
      final name = guestName(value.substring(5));
      if (name == null) return;
      final request = RoomRequest._(name, peer, secret);
      owned = null;
      _requests[peer] = request;
      if (!current.approval || pending.length > 6) {
        _decide(request, current.approval ? 'busy' : 'admit');
      } else {
        request._timer = Timer(
          requestTimeout,
          () => _decide(request, 'expired'),
        );
        changed();
        await _reply(request);
      }
    } catch (_) {
      // Ignore invalid public keys and packets racing a room change.
    } finally {
      owned?.destroy();
      if (_generation == generation) _working.remove(peer);
    }
  }

  void respond(RoomRequest request, {required bool allow}) =>
      _decide(request, allow ? 'admit' : 'deny');

  void _decide(RoomRequest request, String decision) {
    if (!identical(_requests[request._peer], request) ||
        request._response != 'wait') {
      return;
    }
    request._response = decision;
    request._timer?.cancel();
    // Keep a bounded, short-lived decision to handle retries without prompting twice.
    request._timer = Timer(const Duration(minutes: 3), () {
      _requests.remove(request._peer);
      request._dispose();
    });
    changed();
    unawaited(_reply(request));
  }

  Future<void> _reply(RoomRequest request) async {
    final generation = _generation;
    final code = invitation();
    if (code == null || PartyInvite.parse(code)?.online != true) return;
    final state = request._response;
    try {
      final payload = await _seal(
        request._secret,
        'reply',
        state == 'admit' ? code : state,
      );
      if (_generation != generation ||
          request._response != state ||
          invitation() != code ||
          _requests[request._peer] != request) {
        return;
      }
      _socket?.send('reply', request._peer, payload);
    } catch (_) {
      /* A revoked request cannot be answered. */
    }
  }

  void republish() {
    _stop();
    refresh();
    changed();
  }

  void _stop() {
    ++_generation;
    _status = GuildStatus.offline;
    _link = null;
    _connecting = _failed = false;
    _socket?.close();
    _socket = null;
    _host?.destroy();
    _host = null;
    for (final request in _requests.values) {
      request._dispose();
    }
    _requests.clear();
    _working.clear();
    _attempts = _packets = 0;
  }

  void close() {
    _stop();
    _mode = RoomVisibility.hidden;
  }
}

/// One user-confirmed attempt. An old response is not valid for a new attempt.
class RoomVisitor {
  RoomVisitor(
    this.link, {
    LobbyConnect? connect,
    this.onWaiting,
    this.firstReply = const Duration(seconds: 14),
    this.timeout = const Duration(seconds: 65),
    this.retry = const Duration(seconds: 4),
  }) : _connect = connect ?? LobbySocket.connect;
  final LobbyConnect _connect;
  final RoomLink link;
  final Duration firstReply, timeout, retry;
  final void Function()? onWaiting;
  final _result = Completer<LobbyResult>();
  LobbySocket? _socket;
  SecretKey? _key;
  String? _peer;
  Timer? _timer, _retry, _deadline;
  bool _started = false, _waiting = false;

  Future<LobbyResult> enter([String name = 'Guest']) {
    if (!_started && !_result.isCompleted) {
      _started = true;
      final guest = link.approval ? guestName(name) : 'Guest';
      if (guest == null) {
        _finish(Admission.cancelled);
      } else {
        _timer = Timer(firstReply, () => _finish(Admission.unavailable));
        unawaited(_start(guest));
      }
    }
    return _result.future;
  }

  Future<void> _start(String name) async {
    try {
      final pair = await _exchange.newKeyPair();
      late final String peer;
      late final SecretKey secret;
      try {
        peer = _encode((await pair.extractPublicKey()).bytes);
        secret = await _shared(pair, link.key, link, peer);
      } finally {
        pair.destroy();
      }
      if (_result.isCompleted) {
        secret.destroy();
        return;
      }
      _peer = peer;
      _key = secret;
      final socket = await _connect(link, (event, key, box) {
        if (event == 'reply' && key == peer && !_result.isCompleted) {
          unawaited(_reply(secret, box));
        }
      }, () => _finish(Admission.unavailable));
      if (_result.isCompleted) {
        socket.close();
        return;
      }
      _socket = socket;
      final envelope = await _seal(secret, 'ask', 'join:$name');
      if (_result.isCompleted) return;
      socket.send('ask', peer, envelope);
      if (!_result.isCompleted) {
        _retry = Timer.periodic(retry, (_) {
          if (!_result.isCompleted) socket.send('ask', peer, envelope);
        });
      }
    } catch (_) {
      _finish(Admission.unavailable);
    }
  }

  Future<void> _reply(SecretKey key, String envelope) async {
    final value = await _open(key, 'reply', envelope);
    if (_result.isCompleted || value == null) return;
    if (value == 'wait') {
      if (!link.approval) return;
      // A hidden or disconnected room should stop the wait promptly. Replies
      // extend the silence timer but can never extend the overall deadline.
      _timer?.cancel();
      _timer = Timer(firstReply, () => _finish(Admission.unavailable));
      if (!_waiting) {
        _waiting = true;
        _deadline = Timer(timeout, () => _finish(Admission.expired));
        onWaiting?.call();
      }
      return;
    }
    if (value == 'deny') return _finish(Admission.declined);
    if (value == 'expired') return _finish(Admission.expired);
    if (value == 'busy') return _finish(Admission.unavailable);
    final invite = PartyInvite.parse(value);
    if (invite?.online == true && invite!.code == value) {
      _finish(Admission.accepted, value);
    }
  }

  void cancel() => _finish(Admission.cancelled);
  void _finish(Admission status, [String? invite]) {
    if (_result.isCompleted) return;
    _result.complete(LobbyResult(status, invite));
    _timer?.cancel();
    _retry?.cancel();
    _deadline?.cancel();
    final secret = _key, socket = _socket, peer = _peer;
    _key = null;
    _socket = null;
    if (secret != null &&
        socket != null &&
        peer != null &&
        (status == Admission.cancelled || status == Admission.expired)) {
      _seal(
        secret,
        'ask',
        'cancel',
      ).then((box) => socket.send('ask', peer, box)).whenComplete(() {
        secret.destroy();
        socket.close();
      }).ignore();
    } else {
      socket?.close();
      secret?.destroy();
    }
  }
}
