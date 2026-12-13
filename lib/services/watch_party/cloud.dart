import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cloud_config.dart';
import 'protocol.dart';

typedef PartyData = Map<String, dynamic>;
typedef PartyRequest = Future<PartyData> Function(PartyData);
typedef PartyListen = Future<void> Function(String, void Function());

/// A Realtime event is just a wake-up signal. The player only follows the
/// authorized snapshot returned by the fixed Eri endpoint.
class PartyCloud {
  PartyCloud({
    required this.invite,
    required this.token,
    required this.host,
    required this.read,
    required this.receive,
    required this.lost,
    PartyRequest? request,
    PartyListen? listen,
  }) : _request = request,
       _listen = listen;

  final PartyInvite invite;
  final String token;
  final bool host;
  final PartyFrame? Function() read;
  final void Function(PartyData) receive;
  final void Function() lost;
  final PartyRequest? _request;
  final PartyListen? _listen;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  final _time = Stopwatch()..start();
  bool _closed = false, _busy = false, _pending = false, _publish = false;
  bool _registered = false, _subscribed = false;
  WebSocket? _socket;
  Timer? _renew, _heartbeat, _coalesce, _retry;
  int _ref = 0, _rtt = 0, _lastReply = 0;
  String? _channel;

  Future<PartyData> _post(PartyData body) async {
    if (_request != null) return _request(body);
    if (!partyOnline) throw const FormatException('Missing Eri project');
    final uri = Uri.https('$partyProject.supabase.co', '/functions/v1/party');
    final request = await _client.postUrl(uri);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set('apikey', partyPublicKey);
    final encoded = utf8.encode(jsonEncode(body));
    request.contentLength = encoded.length;
    request.add(encoded);
    final response = await request.close();
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw const HttpException('Watch Party unavailable');
    }
    final raw = await response.transform(utf8.decoder).join();
    if (raw.length > 2048) throw const FormatException('Oversized snapshot');
    return jsonDecode(raw) as PartyData;
  }

  PartyData _body(String action) => {
    'action': action,
    'room': invite.room,
    'token': token,
    if (host && action != 'leave') 'frame': read()?.toMap(),
    if (host && action != 'leave') 'delay': (_rtt ~/ 2).clamp(0, 1200),
  };

  Future<void> start() => _refresh();
  void publish() => _queue(true);
  void sync() => _queue(false);
  void _queue(bool publish) {
    if (_closed) return;
    _pending = true;
    _publish |= publish;
    if (!_busy) {
      _coalesce ??= Timer(const Duration(milliseconds: 65), _refresh);
    }
  }

  Future<void> _refresh() async {
    _coalesce?.cancel();
    _coalesce = null;
    if (_closed || _busy) return;
    _busy = true;
    final action = !_registered
        ? (host ? 'host' : 'join')
        : _publish
        ? 'state'
        : 'sync';
    _pending = _publish = false;
    _renew?.cancel();
    final sent = _time.elapsedMilliseconds;
    try {
      final data = await _post(
        _body(action),
      ).timeout(const Duration(seconds: 7));
      _rtt = (_time.elapsedMilliseconds - sent).clamp(0, 3000);
      if (_closed) return;
      final status = data['status'];
      if (status == 'capacity' ||
          status == 'full' ||
          status == 'missing' ||
          status == 'end') {
        receive({'t': status});
        return;
      }
      final topic = data['topic'], count = data['n'];
      if (status != 'ok' ||
          !validKey(topic) ||
          count is! int ||
          count < 1 ||
          count > 11) {
        throw const FormatException('Invalid room');
      }
      if (!_registered) {
        _registered = true;
        _channel = 'realtime:eri:$topic';
        receive({'t': 'ready'});
        unawaited(_subscribe());
      }
      if (_closed) return;
      receive({'t': 'count', 'n': count});
      if (!host) {
        final frame = PartyFrame.parse(data['frame']);
        if (frame == null && data['frame'] != null) {
          throw const FormatException('Invalid frame');
        }
        final age = data['age'];
        if (age is! int || age < 0 || age > 90000) {
          throw const FormatException('Stale snapshot');
        }
        receive({
          't': 'state',
          'frame': frame?.toMap(),
          'elapsed': age + _rtt ~/ 2,
        });
      }
      // Heartbeats refresh the lease. If Realtime is temporarily unavailable,
      // fall back to periodic reads while retrying the subscription.
      if (!_closed) {
        _renew = Timer(Duration(seconds: _subscribed ? 20 : 4), sync);
      }
    } catch (_) {
      if (!_closed) lost();
    } finally {
      _busy = false;
      if (_closed) {
        await _finish();
      } else if (_pending) {
        _queue(false);
      }
    }
  }

  Future<void> _subscribe() async {
    if (_closed) return;
    WebSocket? socket;
    try {
      if (_listen != null) {
        await _listen(_channel!, sync);
        _subscribed = true;
        return;
      }
      final url = Uri(
        scheme: 'wss',
        host: '$partyProject.supabase.co',
        path: '/realtime/v1/websocket',
        queryParameters: {'apikey': partyPublicKey, 'vsn': '1.0.0'},
      );
      socket = await WebSocket.connect(
        url.toString(),
        customClient: _client,
        compression: CompressionOptions.compressionOff,
      );
      if (_closed) {
        await socket.close();
        return;
      }
      _socket = socket;
      _lastReply = _time.elapsedMilliseconds;
      void send(String event, String topic, PartyData payload) {
        if (socket!.readyState == WebSocket.open) {
          socket.add(
            jsonEncode({
              'event': event,
              'topic': topic,
              'payload': payload,
              'ref': '${++_ref}',
              if (event == 'phx_join') 'join_ref': '$_ref',
            }),
          );
        }
      }

      send('phx_join', _channel!, {
        'config': {
          'broadcast': {'ack': false, 'self': false},
          'presence': {'enabled': false},
          'postgres_changes': <Object>[],
          'private': true,
        },
      });
      _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
        if (_time.elapsedMilliseconds - _lastReply > 35000 || !_subscribed) {
          socket!.close().ignore();
        } else {
          send('heartbeat', 'phoenix', {});
        }
      });
      await for (final raw in socket) {
        if (_closed) break;
        if (raw is! String || raw.length > 4096) continue;
        final packet = jsonDecode(raw) as PartyData;
        final topic = packet['topic'], event = packet['event'];
        final payload = packet['payload'];
        if (event == 'phx_reply' && payload is PartyData) {
          if (payload['status'] != 'ok') break;
          _lastReply = _time.elapsedMilliseconds;
          if (topic == _channel && !_subscribed) {
            _subscribed = true;
            sync(); // Cover the gap between registration and subscription.
          }
        } else if (topic == _channel &&
            event == 'broadcast' &&
            payload is PartyData &&
            payload['event'] == 'refresh') {
          sync();
        } else if (event == 'phx_error' || event == 'phx_close') {
          break;
        }
      }
    } catch (_) {
      // Preserve a healthy REST session while the realtime service reconnects.
    } finally {
      if (_listen == null) {
        _heartbeat?.cancel();
        _subscribed = false;
        _socket = null;
        socket?.close().ignore();
        if (!_closed) {
          _retry = Timer(const Duration(seconds: 15), _subscribe);
          sync();
        }
      }
    }
  }

  bool _leave = false;
  void close({required bool leave}) {
    if (_closed) return;
    _closed = true;
    _leave = leave;
    _renew?.cancel();
    _coalesce?.cancel();
    _retry?.cancel();
    _heartbeat?.cancel();
    _socket?.close().ignore();
    if (!_busy) unawaited(_finish());
  }

  Future<void> _finish() async {
    if (_leave) {
      try {
        await _post(_body('leave')).timeout(const Duration(seconds: 3));
      } catch (_) {
        // The server also expires disconnected participants.
      }
    }
    _client.close(force: true);
  }
}
