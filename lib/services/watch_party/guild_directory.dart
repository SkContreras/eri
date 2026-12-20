import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'cloud_config.dart';
import 'room_link.dart';

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// A personal /eri sala link, valid for ten minutes. A ticket is not a
/// room invitation, account connection, or durable publishing credential.
class GuildTicket {
  const GuildTicket._(this.ticket, this.suffix);
  final String ticket, suffix;
  static final _ticket = RegExp(
    r'^ERIG1\.(\d{4})\.[1-9]\d{9}\.[\w-]{43}\.[\w-]{43}$',
  );

  static GuildTicket? parse(String value) {
    if (value.length != 109) return null;
    final match = _ticket.firstMatch(value);
    return match == null ? null : GuildTicket._(value, match[1]!);
  }

  Future<GuildBinding> redeem(String name) async {
    final uri = Uri.parse('$partySite/api/discord-room');
    if (uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw StateError('Invalid Eri site');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    Future<GuildBinding> exchange() async {
      final request = await client.postUrl(uri);
      request.followRedirects = false;
      request.headers.contentType = ContentType.text;
      request.contentLength = ticket.length;
      request.add(ascii.encode(ticket));
      final response = await request.close();
      if (response.statusCode == 403) {
        throw const FormatException('Expired link');
      }
      if (response.statusCode != 200) throw StateError('Directory unavailable');
      final bytes = <int>[];
      await for (final part in response) {
        if (bytes.length + part.length > 512) {
          throw StateError('Invalid response');
        }
        bytes.addAll(part);
      }
      return accept(jsonDecode(utf8.decode(bytes)), name);
    }

    try {
      return await exchange().timeout(const Duration(seconds: 8));
    } finally {
      client.close(force: true);
    }
  }

  GuildBinding accept(Object? reply, String name) {
    if (reply is Map && reply['suffix'] == suffix && reply['key'] is String) {
      final result = GuildBinding.read(
        jsonEncode([suffix, reply['key'], name.trim()]),
      );
      if (result != null) return result;
    }
    throw const FormatException('Invalid server link');
  }
}

/// Stored only in the profile's OS keyring. No raw guild or Discord user ID.
class GuildBinding {
  GuildBinding._(this.suffix, this._key, this.name);
  final String suffix, _key, name;
  String get label => name.isEmpty ? '•$suffix' : '$name · •$suffix';
  String get credential => jsonEncode([suffix, _key, name]);
  static bool validName(String name) =>
      name.runes.length <= 40 &&
      !RegExp(
        r'[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2066-\u2069]|://|ERI(?:[DG]?1|2)\.',
        caseSensitive: false,
      ).hasMatch(name);

  static GuildBinding? read(String raw) {
    if (raw.isEmpty || raw.length > 400) return null;
    try {
      final parts = jsonDecode(raw);
      if (parts case [String suffix, String key, String name]
          when RegExp(r'^\d{4}$').hasMatch(suffix) &&
              RoomLink.validKey(key) &&
              validName(name)) {
        return GuildBinding._(suffix, key, name);
      }
    } on FormatException {
      // A damaged entry must not cause any publication.
    }
    return null;
  }

  String _mac(String text) => _encode(
    Hmac(
      sha256,
      base64Url.decode(base64Url.normalize(_key)),
    ).convert(ascii.encode(text)).bytes,
  );
  String get topic => 'realtime:eri-guild-v1-${_mac("channel")}';
}

typedef GuildRoom = ({RoomLink link, String title, int? episode, int people});
typedef GuildIndex = ({GuildBinding server, GuildRoom? Function() current});

enum GuildStatus { offline, connecting, listed, unavailable }

/// Only active hosts reply to authenticated queries. The payload contains
/// the same temporary public handle as Rich Presence, never the ERI2 invite.
class GuildDirectory {
  GuildDirectory(this.server, this.current, this.changed);
  final GuildBinding server;
  final GuildRoom? Function() current;
  final void Function(GuildStatus) changed;
  final _recent = <String>{};
  final _clock = Stopwatch()..start();
  int _window = 0, _received = 0;

  Map<String, String>? answer(Object? request) {
    if (request is! Map) return null;
    final id = request['id'], proof = request['proof'];
    if (id is! String ||
        !RegExp(r'^[\w-]{22}$').hasMatch(id) ||
        proof is! String ||
        proof.length != 43 ||
        _recent.contains(id)) {
      return null;
    }
    if (_clock.elapsedMilliseconds - _window > 10000) {
      _window = _clock.elapsedMilliseconds;
      _received = 0;
    }
    if (++_received > 40 || proof != server._mac('query:$id')) return null;
    if (_recent.length >= 64) _recent.remove(_recent.first);
    _recent.add(id);
    final entry = current();
    if (entry == null ||
        entry.people < 1 ||
        entry.people >= 11 ||
        entry.title.trim().isEmpty ||
        utf8.encode(entry.title).length > 120 ||
        RegExp(
          r'://|www\.|^[\/\\]|[?&]\w+=|ERI(?:[DG]?1|2)\.|[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]',
          caseSensitive: false,
        ).hasMatch(entry.title)) {
      return null;
    }
    final part = entry.episode;
    final data = _encode(
      utf8.encode(
        jsonEncode([
          entry.link.code,
          entry.title,
          part != null && part > 0 && part < 100000 ? part : null,
          entry.people,
        ]),
      ),
    );
    return {'id': id, 'entry': data, 'proof': server._mac('room:$id:$data')};
  }
}
