import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';
import 'vault.dart';

/// One short-lived rendezvous per code. Realtime transports opaque broadcasts,
/// never user rows, credentials, the activation code or the PKCE verifier.
abstract interface class LinkChannel {
  Future<void> open(void Function(Json) receive, void Function() lost);
  Future<void> send(Json value);
  void close();
}

class TvLinkChannel implements LinkChannel {
  TvLinkChannel(this._code, this._tv);

  final String _code;
  final bool _tv;
  static const _domain = 'eri/tv-link/v1';
  static const _timeout = Duration(seconds: 10);
  final _client = HttpClient()..connectionTimeout = _timeout;
  final _cipher = AesGcm.with256bits();
  late final SecretKey _key;
  late final String _topic;
  final _pending = <String, Completer<bool>>{};
  Timer? _heartbeat;
  WebSocket? _socket;
  void Function()? _lost;
  bool _closed = false;
  int _ref = 0;

  @override
  Future<void> open(void Function(Json) receive, void Function() lost) async {
    _lost = lost;
    _topic =
        'realtime:eri-tv-${hashes.sha256.convert(ascii.encode('$_domain/topic/$_code'))}';
    _key = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: SecretKey(ascii.encode(_code)),
      info: ascii.encode('$_domain/envelope'),
    );
    if (_closed) throw const SyncFailure('cancelled');
    final url = Uri(
      scheme: 'wss',
      host: '$profileProject.supabase.co',
      path: '/realtime/v1/websocket',
      queryParameters: {'apikey': profilePublicKey, 'vsn': '1.0.0'},
    );
    final socket = await WebSocket.connect(
      url.toString(),
      customClient: _client,
      compression: CompressionOptions.compressionOff,
    ).timeout(_timeout);
    if (_closed) {
      socket.close().ignore();
      throw const SyncFailure('cancelled');
    }
    _socket = socket;
    socket.listen(
      (raw) => _read(raw, receive),
      onDone: _disconnect,
      onError: (Object _) => _disconnect(),
    );
    await _send('phx_join', {
      'config': {
        'broadcast': {'ack': true, 'self': false},
        'presence': {'enabled': false},
        'postgres_changes': <Object>[],
        'private': false,
      },
    });
    if (_closed) throw const SyncFailure('cancelled');
    _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
      _send('heartbeat', {}).catchError((Object _) => _disconnect());
    });
  }

  Future<void> _send(String event, Json payload) async {
    if (_closed || _socket?.readyState != WebSocket.open) {
      throw const SyncFailure('offline');
    }
    final ref = (++_ref).toString();
    final reply = _pending[ref] = Completer<bool>();
    final heartbeat = event == 'heartbeat';
    try {
      _socket!.add(
        jsonEncode({
          'topic': heartbeat ? 'phoenix' : _topic,
          'event': event,
          if (!heartbeat) 'join_ref': '1',
          'ref': ref,
          'payload': payload,
        }),
      );
      if (!await reply.future.timeout(_timeout, onTimeout: () => false)) {
        throw const SyncFailure('offline');
      }
    } finally {
      _pending.remove(ref);
    }
  }

  List<int> _aad(bool fromTv) =>
      ascii.encode('$_topic/${fromTv ? 'tv' : 'pc'}');

  @override
  Future<void> send(Json value) async {
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(value)),
      secretKey: _key,
      nonce: _cipher.newNonce(),
      aad: _aad(_tv),
    );
    await _send('broadcast', {
      'event': 'link',
      'type': 'broadcast',
      'payload': {'box': base64Encode(box.concatenation())},
    });
  }

  Future<void> _read(dynamic raw, void Function(Json) receive) async {
    if (_closed || raw is! String || raw.length > 4096) return;
    Json message;
    try {
      final frame = jsonDecode(raw) as Json;
      if (frame['topic'] != _topic && frame['topic'] != 'phoenix') return;
      final event = frame['event'];
      if (event == 'phx_error' || event == 'phx_close') {
        _disconnect();
        return;
      }
      if (event == 'phx_reply') {
        final ok = frame['payload']['status'] == 'ok';
        _pending.remove(frame['ref'])?.complete(ok);
        return;
      }
      if (event != 'broadcast' ||
          frame['topic'] != _topic ||
          frame['payload']['event'] != 'link') {
        return;
      }
      final data = frame['payload']['payload']['box'] as String;
      final box = SecretBox.fromConcatenation(
        base64Decode(data),
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength,
      );
      final plain = await _cipher.decrypt(
        box,
        secretKey: _key,
        aad: _aad(!_tv),
      );
      message = jsonDecode(utf8.decode(plain)) as Json;
    } catch (_) {
      // Ignore malformed frames and broadcasts from outside this pairing.
      return;
    }
    if (!_closed) receive(message);
  }

  void _disconnect() {
    if (_closed) return;
    close();
    _lost?.call();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _heartbeat?.cancel();
    for (final reply in _pending.values) {
      if (!reply.isCompleted) reply.complete(false);
    }
    _pending.clear();
    _socket?.close().ignore();
    _client.close(force: true);
  }
}
