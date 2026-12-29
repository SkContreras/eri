import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'protocol.dart';
import 'destination.dart';

/// In-memory rendezvous for both the embedded LAN listener and a standalone
/// relay behind TLS. Guests only request fresh samples. Never forward raw data.
class PartyRelay {
  static const guestMessagesPerSecond = 8;
  PartyRelay._(this._server, this._localOwner, this.limit) {
    _server.listen(_handle, onError: (Object _) {});
  }

  static Future<PartyRelay> bind(
    InternetAddress address, {
    int port = 0,
    String? localOwner,
    int limit = 32,
  }) async =>
      PartyRelay._(await HttpServer.bind(address, port), localOwner, limit);
  final HttpServer _server;
  final String? _localOwner;
  final int limit;
  final _rooms = <String, _Room>{};
  final _peers = <_Peer>{};
  bool _closed = false;
  int _nextId = 0;
  int get port => _server.port;
  int get roomCount => _rooms.length;
  int get clientCount => _peers.length;

  Future<void> _handle(HttpRequest request) async {
    try {
      if (_closed ||
          _peers.length >= limit * 12 ||
          request.uri.path != '/party' ||
          request.uri.hasQuery ||
          request.headers.value('origin') != null ||
          !WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(
        request,
        compression: CompressionOptions.compressionOff,
      );
      if (_closed) {
        socket.close().ignore();
        return;
      }
      socket.pingInterval = const Duration(seconds: 10);
      final peer = _Peer(socket, ++_nextId);
      _peers.add(peer);
      peer.deadline = Timer(const Duration(seconds: 6), () => _remove(peer));
      socket.listen(
        (data) {
          if (!_peers.contains(peer)) return;
          final message = readPartyMessage(data);
          if (message == null || !peer.accept() || !_route(peer, message)) {
            _remove(peer);
          }
        },
        onDone: () => _remove(peer),
        onError: (Object _) => _remove(peer),
      );
    } catch (_) {
      // A partial handshake must not take down other rooms.
      request.response.close().ignore();
    }
  }

  bool _route(_Peer peer, Map<String, dynamic> m) {
    final kind = m['t'];
    final current = peer.room;
    if (current == null) {
      final key = m['key'];
      if (key is! String || !validKey(key)) return false;
      if (kind == 'host') {
        final id = partyDigest(key);
        if ((_localOwner != null && key != _localOwner) ||
            _rooms.containsKey(id) ||
            _rooms.length >= limit) {
          return false;
        }
        peer.room = _rooms[id] = _Room(id, peer, m['v'] == 2);
      } else if (kind == 'join') {
        final room = _rooms[key];
        if (room == null) {
          peer.send({'t': 'missing'});
          return false;
        }
        if (room.navigation && m['v'] != 2) {
          peer.send({'t': 'missing'});
          return false;
        }
        if (room.guests.length >= 10) {
          peer.send({'t': 'full'});
          return false;
        }
        peer.room = room;
        room.guests[peer.id] = peer;
      } else {
        return false;
      }
      peer.badge = PartyBadge.parse(m['badge']);
      peer.deadline?.cancel();
      peer.send({'t': 'ready'});
      peer.room!.count();
      return true;
    }
    if (kind == 'leave') {
      _remove(peer, explicit: true);
      return true;
    }
    if (current.host != peer) {
      if (kind == 'pending' && validKey(m['pending'])) {
        if (peer.ready == m['pending'] && current.trip?['id'] == peer.ready) {
          peer.ready = null;
          current.receipts();
        }
        return true;
      }
      if (kind == 'ready' && validKey(m['ready'])) {
        if (m['ready'] == current.trip?['id'] && peer.ready != m['ready']) {
          peer.ready = m['ready'] as String;
          current.receipts();
        }
        return true;
      }
      if (kind != 'sync') return false;
      current.host.send({'t': 'sync', 'id': peer.id});
      return true;
    }
    if (kind != 'state') return false;
    final frame = PartyFrame.parse(m['frame']);
    if (frame == null && m['frame'] != null) return false;
    final trip = m['trip'];
    if (trip != null) {
      if (!PartyDestination.validEnvelope(trip)) return false;
      if (current.trip?['id'] != (trip as Map)['id']) {
        current.trip = Map<String, dynamic>.from(trip);
        current.receipts();
      }
    }
    final target = m['id'];
    final packet = {
      't': 'state',
      'frame': frame?.toMap(),
      'reply': target != null,
      if (current.trip != null) 'trip': current.trip,
    };
    if (target == null) {
      for (final guest in current.guests.values) {
        guest.send(packet);
      }
    } else if (target is int) {
      current.guests[target]?.send(packet);
    } else {
      return false;
    }
    return true;
  }

  void _remove(_Peer peer, {bool explicit = false}) {
    if (!_peers.remove(peer)) return;
    peer.deadline?.cancel();
    final room = peer.room;
    if (room != null && peer == room.host) {
      _rooms.remove(room.id);
      for (final guest in room.guests.values.toList()) {
        guest.room = null;
        guest.send({'t': explicit ? 'end' : 'retry'});
        _remove(guest);
      }
      room.guests.clear();
    } else if (room != null) {
      room.guests.remove(peer.id);
      room.count();
    }
    peer.socket.close().ignore();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final peer in _peers.toList()) {
      _remove(peer, explicit: true);
    }
    await _server.close(force: true);
  }
}

class _Room {
  _Room(this.id, this.host, this.navigation);
  final bool navigation;
  final String id;
  final _Peer host;
  final guests = <int, _Peer>{};
  Map<String, dynamic>? trip;
  void receipts() {
    if (trip == null) return;
    final update = {
      't': 'navigation',
      'trip': trip,
      'waiting': guests.values.where((v) => v.ready != trip!['id']).length,
    };
    host.send(update);
    // A paused host won't emit a play edge when the last guest is ready.
    // Send the same revision-bound count to guests on readiness changes.
    for (final guest in guests.values) {
      guest.send(update);
    }
  }

  void count() {
    receipts();
    final event = {
      't': 'count',
      'n': guests.length + 1,
      'badges': [
        host.badge?.encode(),
        for (final guest in guests.values) guest.badge?.encode(),
      ],
    };
    host.send(event);
    for (final guest in guests.values) {
      guest.send(event);
    }
  }
}

class _Peer {
  _Peer(this.socket, this.id);
  final WebSocket socket;
  final int id;
  PartyBadge? badge;
  String? ready;
  _Room? room;
  Timer? deadline;
  int _messages = 0;
  final _window = Stopwatch()..start();
  bool accept() {
    if (_window.elapsedMilliseconds >= 1000) {
      _window.reset();
      _messages = 0;
    }
    return ++_messages <=
        (room?.host == this ? 64 : PartyRelay.guestMessagesPerSecond);
  }

  void send(Map<String, Object?> data) {
    if (socket.readyState == WebSocket.open) socket.add(jsonEncode(data));
  }
}
