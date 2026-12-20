import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cloud_config.dart';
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

class _Broadcast implements LobbySocket {
  _Broadcast(this.socket, this.client, this.topic, this.receive, this.lost);
  final WebSocket socket;
  final HttpClient client;
  final String topic;
  final LobbyReceiver receive;
  final void Function() lost;
  final _ready = Completer<void>();
  Timer? _heartbeat;
  int _ref = 0;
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

  void _write(String event, Map<String, dynamic> payload) {
    if (_closed) return;
    try {
      socket.add(
        jsonEncode({
          'topic': event == 'heartbeat' ? 'phoenix' : topic,
          'event': event,
          'payload': payload,
          'ref': '${++_ref}',
          if (event == 'phx_join') 'join_ref': '1',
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
    _stream.cancel().ignore();
    socket.close().ignore();
    client.close(force: true);
  }
}
