import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'cloud_config.dart';
import 'protocol.dart';

typedef PartyData = Map<String, dynamic>;
typedef PartyRequest = Future<PartyData> Function(PartyData);
typedef PartyListen = Future<void> Function(String, void Function());

/// The host publishes directly on the private Realtime channel. A slower
/// HTTP lease provides membership and snapshots on join and during outages.
class PartyCloud {
  PartyCloud({
    required this.invite,
    required this.token,
    required this.host,
    this.resumeHost = false,
    this.badge,
    this.navigation,
    required this.read,
    required this.receive,
    required this.lost,
    PartyRequest? request,
    PartyListen? listen,
    this.openSocket,
  }) : _request = request,
       _listen = listen;

  final PartyInvite invite;
  final String token;
  // Match the identifiers of the party relay without disclosing the invite
  // or the participant credential to the achievements service.
  late final medalProof = (
    room: sha256.convert(utf8.encode(invite.room)).toString(),
    member: sha256.convert(utf8.encode(token)).toString(),
  );
  final PartyBadge? badge;
  final PartyData Function()? navigation;
  String? _tripId;
  bool _awaiting = false;
  final bool host, resumeHost;
  final PartyFrame? Function() read;
  final void Function(PartyData) receive;
  final void Function() lost;
  final PartyRequest? _request;
  final PartyListen? _listen;
  final Future<WebSocket> Function()? openSocket;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  final _time = Stopwatch()..start();
  bool _closed = false, _busy = false, _pending = false, _publish = false;
  bool _registered = false, _subscribed = false;
  WebSocket? _socket;
  Timer? _renew, _heartbeat, _coalesce, _retry;
  int _ref = 0, _rtt = 0, _lastReply = 0;
  String? _channel;
  Timer? _liveSend, _repeat, _snapshotGuard, _settle;
  int _socketFailures = 0, _memberRevision = 0, _liveRevision = 0;
  int _readinessRevision = 0;
  int _lastSent = -1000;
  bool? _sentPlaying;
  bool _retryHttp = false, _forceSnapshot = false;
  bool get recovering => _retryHttp || _socketFailures > 0;
  void _notifyTransport() {
    if (!_closed) receive({'t': 'transport'});
  }

  // Leave room for a failed renewal and reconnect before the 70s lease ends.
  void _scheduleRenewal() {
    _renew?.cancel();
    if (!_closed) {
      _renew = Timer(
        Duration(
          seconds: _awaiting
              ? 2
              : _subscribed
              ? 30
              : 4,
        ),
        sync,
      );
    }
  }

  int _lastLive = -60000, _lastPing = 0, _socketDelay = 60;
  bool _joining = false;
  int _people = 0;
  bool _hasRoster = false;
  bool get live =>
      !_closed && _subscribed && _socket?.readyState == WebSocket.open;
  bool get _recent => live && _time.elapsedMilliseconds - _lastLive < 25000;
  String get _publisher {
    final digest = sha256.convert(utf8.encode(token));
    return sha256.convert(utf8.encode('eri-live:$digest')).toString();
  }

  void _broadcast(String event, PartyData payload) {
    if (!host || !live) return;
    try {
      _socket!.add(
        jsonEncode({
          'topic': _channel,
          'event': 'broadcast',
          'ref': '${++_ref}',
          'payload': {'event': event, 'type': 'broadcast', 'payload': payload},
        }),
      );
    } catch (_) {
      _socket?.close().ignore();
    }
  }

  void _sendFrame() {
    _liveSend?.cancel();
    _liveSend = null;
    if (host && live && !_closed) {
      final state = read();
      // Sample the actual decoder position once both players have started.
      // This is one extra broadcast per resume, without an API write.
      if (state?.playing == true && _sentPlaying != true) {
        _settle?.cancel();
        _settle = Timer(const Duration(milliseconds: 800), () {
          if (_people > 1 && live) _sendFrame();
        });
      } else if (state?.playing != true) {
        _settle?.cancel();
      }
      _sentPlaying = state?.playing;
      _lastSent = _time.elapsedMilliseconds;
      final trip = navigation?.call()['trip'];
      _broadcast('frame', {
        'frame': state?.toMap(),
        'rtt': _socketDelay,
        if (trip is Map) 'revision': trip['id'],
      });
    }
  }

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
    if (raw.length > 6144) throw const FormatException('Oversized snapshot');
    return jsonDecode(raw) as PartyData;
  }

  PartyData _body(String action) => {
    'action': action,
    'room': invite.room,
    'token': token,
    'badge': badge?.encode(),
    if (navigation != null && action != 'leave') ...navigation!(),
    if (navigation != null && action == 'leave') 'v': 2,
    if (host && action != 'leave') 'frame': read()?.toMap(),
    if (host && action != 'leave') 'delay': (_rtt ~/ 2).clamp(0, 1200),
  };

  Future<void> start() => _refresh();
  void publish() {
    if (_closed) return;
    if (live) {
      // Play and pause go out on the next event loop turn. While scrubbing,
      // sample only the newest position, at most once per 65 ms.
      final edge = _sentPlaying != read()?.playing;
      if (edge) {
        _liveSend?.cancel();
        _liveSend = null;
      }
      final gap = _time.elapsedMilliseconds - _lastSent;
      final wait = edge ? 0 : (65 - gap).clamp(0, 65);
      _liveSend ??= Timer(Duration(milliseconds: wait), _sendFrame);
    }
    // The HTTP snapshot supports guests without a working WebSocket. It must
    // never delay a pause or a seek on the live channel.
    _queue(true);
  }

  void sync({bool force = false}) {
    _forceSnapshot |= force;
    _queue(false);
  }

  void _queue(bool publish) {
    if (_closed) return;
    _pending = true;
    _publish |= publish;
    if (!_busy && _snapshotGuard == null) {
      _coalesce ??= Timer(const Duration(milliseconds: 65), _refresh);
    }
  }

  Future<void> _refresh() async {
    _coalesce?.cancel();
    _coalesce = null;
    if (_closed || _busy) return;
    _busy = true;
    final action = !_registered || _joining
        ? (host ? (resumeHost ? 'sync' : 'host') : 'join')
        : _publish
        ? 'state'
        : 'sync';
    if (_subscribed && action == 'state') {
      // One leading write and a trailing snapshot. WebSocket controls are
      // independent of this timer, as are joins and the final leave.
      _snapshotGuard = Timer(const Duration(milliseconds: 750), () {
        _snapshotGuard = null;
        if (_pending) _queue(false);
      });
    }
    final membersAtSend = _memberRevision;
    final readinessAtSend = _readinessRevision;
    final liveAtSend = _liveRevision;
    final force = _forceSnapshot;
    _forceSnapshot = false;
    _joining = false;
    _pending = _publish = false;
    _renew?.cancel();
    final sent = _time.elapsedMilliseconds;
    try {
      // A live frame is already broadcast. A quiet snapshot serves guests
      // on HTTPS without broadcasting a second 'refresh' to the whole room.
      final data = await _post(
        _body(action == 'state' && live ? 'sync' : action),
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
          topic is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(topic) ||
          count is! int ||
          count < 1 ||
          count > 11) {
        throw const FormatException('Invalid room');
      }
      _hasRoster = data['badges'] is List;
      if (!_registered) {
        _registered = true;
        _channel = 'realtime:eri-live:$topic';
        receive({'t': 'ready'});
        unawaited(_subscribe());
      }
      if (_closed) return;
      // A slow HTTPS reply must not replace a newer Realtime update.
      if (_memberRevision == membersAtSend) {
        _people = count;
        receive({'t': 'count', 'n': count, 'badges': data['badges']});
      }
      final trip = data['trip'];
      final moved = trip is Map && trip['id'] != _tripId;
      if (navigation != null &&
          trip is Map &&
          (!host ||
              (_memberRevision == membersAtSend &&
                  _readinessRevision == readinessAtSend))) {
        _tripId = trip['id'] as String?;
        _awaiting =
            host && data['waiting'] is int && (data['waiting'] as int) > 0;
        receive({'t': 'navigation', 'trip': trip, 'waiting': data['waiting']});
      }
      if (!host &&
          (moved || liveAtSend == _liveRevision && (force || !_recent))) {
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
          if (trip is Map) 'revision': trip['id'],
        });
      }
      // Heartbeats refresh the lease. If Realtime is temporarily unavailable,
      // fall back to periodic reads while retrying the subscription.
      if (_retryHttp) {
        _retryHttp = false;
        _notifyTransport();
      }
      _scheduleRenewal();
    } catch (_) {
      // A transient failure of the snapshot service need not pause a working
      // realtime stream. Retry once, keeping the original participant token.
      if (!_closed && _registered && live && !_retryHttp) {
        _retryHttp = true;
        _publish |= action == 'state';
        _joining |= action == 'join';
        _forceSnapshot |= force;
        _notifyTransport();
        _renew = Timer(const Duration(seconds: 1), sync);
      } else if (!_closed) {
        lost();
      }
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
        if (!_closed) {
          _subscribed = true;
          _scheduleRenewal();
        }
        return;
      }
      final url = Uri(
        scheme: 'wss',
        host: '$partyProject.supabase.co',
        path: '/realtime/v1/websocket',
        queryParameters: {'apikey': partyPublicKey, 'vsn': '1.0.0'},
      );
      socket =
          await (openSocket?.call() ??
              WebSocket.connect(
                url.toString(),
                customClient: _client,
                headers: host ? {'x-eri-publisher': _publisher} : null,
                compression: CompressionOptions.compressionOff,
              ));
      if (_closed) {
        await socket.close();
        return;
      }
      _socket = socket;
      _lastReply = _time.elapsedMilliseconds;
      void send(String event, String topic, PartyData payload) {
        if (socket!.readyState == WebSocket.open) {
          if (event == 'heartbeat') _lastPing = _time.elapsedMilliseconds;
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
          'broadcast': {'ack': true, 'self': false},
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
      await for (final raw in socket.timeout(const Duration(seconds: 35))) {
        if (_closed) break;
        if (raw is! String || raw.length > 4096) continue;
        final packet = jsonDecode(raw) as PartyData;
        final topic = packet['topic'], event = packet['event'];
        final payload = packet['payload'];
        if (event == 'phx_reply' && payload is PartyData) {
          if (payload['status'] != 'ok') break;
          _lastReply = _time.elapsedMilliseconds;
          if (topic == 'phoenix') {
            _socketDelay = (_lastReply - _lastPing).clamp(0, 400);
          }
          if (topic == _channel && !_subscribed) {
            _subscribed = true;
            _socketFailures = 0;
            _notifyTransport();
            if (!_busy && !_retryHttp) _scheduleRenewal();
            send('heartbeat', 'phoenix', {});
            if (host) {
              _sendFrame();
              _repeat = Timer.periodic(const Duration(seconds: 10), (_) {
                if (_people > 1) _sendFrame();
              });
            } else {
              // One idempotent registration after subscribing closes the race
              // where the first host snapshot arrived before we were listening.
              _joining = true;
              sync();
            }
          }
        } else if (topic == _channel &&
            event == 'broadcast' &&
            payload is PartyData) {
          final body = payload['payload'];
          switch (payload['event']) {
            case 'end':
              receive({'t': 'end'});
            case 'members':
              if (body is PartyData && body['n'] is int) {
                _memberRevision++;
                _people = body['n'] as int;
                receive({'t': 'count', 'n': _people});
                // Retrieve aliases via the authenticated room endpoint only.
                if (_hasRoster || host && navigation != null) sync();
              }
              if (host) _sendFrame();
            case 'trip':
              if (!host && navigation != null) {
                _forceSnapshot = true;
                sync();
              }
            case 'seats':
              if (host && navigation != null) {
                // A withdrawal does not change membership. A snapshot already
                // in flight may still report zero pending guests.
                _readinessRevision++;
                sync();
              }
            case 'refresh':
              // A host on HTTPS fallback still signals a snapshot. Do not
              // ignore its changes just because a previous live frame is fresh.
              if (!host) {
                _forceSnapshot = true;
                sync();
              }
            case 'frame':
              if (host || body is! PartyData || !body.containsKey('frame')) {
                continue;
              }
              final frame = PartyFrame.parse(body['frame']);
              if (frame == null && body['frame'] != null) continue;
              if (navigation != null &&
                  body['revision'] != null &&
                  body['revision'] != _tripId) {
                _forceSnapshot = true;
                sync();
                continue;
              }
              _liveRevision++;
              _forceSnapshot = false;
              _lastLive = _time.elapsedMilliseconds;
              final peerRtt = body['rtt'];
              final uplink = peerRtt is int && peerRtt >= 0 && peerRtt <= 400
                  ? peerRtt
                  : _socketDelay;
              receive({
                't': 'state',
                'frame': frame?.toMap(),
                'elapsed': (uplink + _socketDelay) ~/ 2,
                'live': true,
                if (body['revision'] != null) 'revision': body['revision'],
              });
          }
        } else if (event == 'phx_error' || event == 'phx_close') {
          break;
        }
      }
    } catch (_) {
      // Preserve a healthy REST session while the realtime service reconnects.
    } finally {
      if (_listen == null) {
        _heartbeat?.cancel();
        _repeat?.cancel();
        _settle?.cancel();
        _sentPlaying = null;
        _lastLive = -60000;
        _subscribed = false;
        _socket = null;
        socket?.close().ignore();
        if (!_closed) {
          final seconds = (1 << _socketFailures.clamp(0, 4)).clamp(1, 15);
          _socketFailures++;
          _notifyTransport();
          _retry = Timer(Duration(seconds: seconds), _subscribe);
          sync();
        }
      }
    }
  }

  bool _leave = false;
  final _done = Completer<void>();
  Future<void> get done => _done.future;

  void close({required bool leave}) {
    if (_closed) return;
    if (leave && host) _broadcast('end', {});
    _closed = true;
    _repeat?.cancel();
    _liveSend?.cancel();
    _leave = leave;
    _renew?.cancel();
    _coalesce?.cancel();
    _snapshotGuard?.cancel();
    _settle?.cancel();
    _retry?.cancel();
    _heartbeat?.cancel();
    _socket?.close().ignore();
    unawaited(_finish());
  }

  bool _finishing = false;
  Future<void> _finish() async {
    if (_finishing) return;
    _finishing = true;
    if (_leave) {
      try {
        await _post(_body('leave')).timeout(const Duration(milliseconds: 2700));
      } catch (_) {
        // The server also expires disconnected participants.
      }
    }
    _client.close(force: true);
    if (!_done.isCompleted) _done.complete();
  }
}
