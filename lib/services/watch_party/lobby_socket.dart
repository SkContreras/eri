import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cloud_config.dart';
import 'guild_directory.dart';
import 'protocol.dart';
import 'room_link.dart';

typedef LobbyReceiver = void Function(String event, String peer, String box);
typedef LobbyConnect =
    Future<LobbySocket> Function(
      RoomLink link,
      LobbyReceiver receive,
      void Function() lost,
    );

/// A transient Supabase broadcast carries only public keys and sealed envelopes.
/// This connection is independent of the private synchronization channel.
abstract interface class LobbySocket {
  void send(String event, String peer, String box);
  void close();
  static Future<LobbySocket> connect(
    RoomLink link,
    LobbyReceiver receive,
    void Function() lost,
  ) async {
    if (!partyOnline) throw StateError('Internet rooms are disabled');
    final url = Uri(
      scheme: 'wss',
      host: '$partyProject.supabase.co',
      path: '/realtime/v1/websocket',
      queryParameters: {'apikey': partyPublicKey, 'vsn': '1.0.0'},
    );
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final socket = await WebSocket.connect(
        url.toString(),
        customClient: client,
        compression: CompressionOptions.compressionOff,
      ).timeout(const Duration(seconds: 8));
      final channel = _Broadcast(
        socket,
        client,
        'realtime:eri-lobby-v1-${partyDigest(link.code)}',
        receive,
        lost,
      );
      await channel.join();
      return channel;
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }
}

/// Optional second topic on the same socket. Guests and hidden rooms
/// never join it. A directory outage must not interrupt admissions.
abstract interface class DirectorySocket {
  void listenForRooms(GuildDirectory directory);
}

class _Broadcast implements LobbySocket, DirectorySocket {
  _Broadcast(this.socket, this.client, this.topic, this.receive, this.lost);
  final WebSocket socket;
  final HttpClient client;
  final String topic;
  final LobbyReceiver receive;
  final void Function() lost;
  final _ready = Completer<void>();
  Timer? _heartbeat;
  int _ref = 0;
  GuildDirectory? _directory;
  String? _guildTopic, _guildJoin;
  Timer? _guildTimer;
  bool _listed = false;
  bool _closed = false, _awaitingReply = false;
  late final StreamSubscription<dynamic> _stream;

  Future<void> join() async {
    _stream = socket.listen(
      _message,
      onDone: _fail,
      onError: (Object _) => _fail(),
    );
    _write('phx_join', {
      'config': {
        'broadcast': {'ack': false, 'self': false},
        'presence': {'enabled': false},
        'postgres_changes': <Object>[],
        'private': false,
      },
    });
    try {
      await _ready.future.timeout(const Duration(seconds: 7));
      if (_closed) throw StateError('Lobby closed');
      _heartbeat = Timer.periodic(const Duration(seconds: 18), (_) {
        if (_awaitingReply) return _fail();
        _awaitingReply = true;
        _write('heartbeat', const {});
      });
    } catch (_) {
      close();
      rethrow;
    }
  }

  @override
  void listenForRooms(GuildDirectory directory) {
    if (_closed || _directory != null) return;
    _directory = directory;
    _guildTopic = directory.server.topic;
    _guildJoin = '${_ref + 1}';
    directory.changed(GuildStatus.connecting);
    _guildTimer = Timer(const Duration(seconds: 6), _guildFailed);
    _write('phx_join', {
      'config': {
        'broadcast': {'ack': false, 'self': false},
        'presence': {'enabled': false},
        'postgres_changes': <Object>[],
        'private': false,
      },
    }, guild: true);
  }

  void _guildFailed() {
    _guildTimer?.cancel();
    _listed = false;
    if (!_closed) _directory?.changed(GuildStatus.unavailable);
  }

  void _guildMessage(Map<Object?, Object?> message) {
    final event = message['event'], payload = message['payload'];
    if (event == 'phx_error' || event == 'phx_close') return _guildFailed();
    if (payload is! Map) return;
    if (event == 'phx_reply' && message['ref'] == _guildJoin) {
      if (payload['status'] != 'ok') return _guildFailed();
      _guildTimer?.cancel();
      _listed = true;
      _directory?.changed(GuildStatus.listed);
    } else if (_listed &&
        event == 'broadcast' &&
        payload['event'] == 'discover') {
      final response = _directory?.answer(payload['payload']);
      if (response == null || _closed) return;
      _write('broadcast', {
        'type': 'broadcast',
        'event': 'room',
        'payload': response,
      }, guild: true);
    }
  }

  void _write(
    String event,
    Map<String, dynamic> payload, {
    bool guild = false,
  }) {
    if (_closed) return;
    try {
      socket.add(
        jsonEncode({
          'topic': event == 'heartbeat'
              ? 'phoenix'
              : guild
              ? _guildTopic
              : topic,
          'event': event,
          'payload': payload,
          'ref': '${++_ref}',
          if (guild || event == 'phx_join')
            'join_ref': guild ? _guildJoin : '1',
        }),
      );
    } catch (_) {
      _fail();
    }
  }

  void _message(dynamic raw) {
    if (_closed || raw is! String || raw.length > 2048) return;
    try {
      final message = jsonDecode(raw);
      if (message is! Map) return;
      final event = message['event'], payload = message['payload'];
      if (message['topic'] == 'phoenix' && event == 'phx_reply') {
        _awaitingReply = false;
        return;
      }
      if (_directory != null && message['topic'] == _guildTopic) {
        return _guildMessage(message);
      }
      if (message['topic'] != topic) return;
      if (event == 'phx_error' || event == 'phx_close') return _fail();
      if (payload is! Map) return;
      if (event == 'phx_reply' &&
          !_ready.isCompleted &&
          message['ref'] == '1') {
        if (payload['status'] != 'ok') return _fail();
        _ready.complete();
      } else if (_ready.isCompleted && event == 'broadcast') {
        final kind = payload['event'], envelope = payload['payload'];
        if ((kind != 'ask' && kind != 'reply') || envelope is! Map) return;
        final peer = envelope['key'], box = envelope['box'];
        if (peer is String &&
            RoomLink.validKey(peer) &&
            box is String &&
            box.length >= 40 &&
            box.length <= 512) {
          receive(kind as String, peer, box);
        }
      }
    } on FormatException {
      /* Ignore malformed broadcasts. */
    }
  }

  @override
  void send(String event, String peer, String box) => _write('broadcast', {
    'event': event,
    'type': 'broadcast',
    'payload': {'key': peer, 'box': box},
  });
  void _fail() {
    if (_closed) return;
    final joined = _ready.isCompleted;
    close();
    if (joined) lost();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    if (!_ready.isCompleted) {
      _ready.completeError(StateError('Room access unavailable'));
    }
    _heartbeat?.cancel();
    _guildTimer?.cancel();
    _directory = null;
    _stream.cancel().ignore();
    socket.close().ignore();
    client.close(force: true);
  }
}
