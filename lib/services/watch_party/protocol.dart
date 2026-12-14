import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'cloud_config.dart';

/// The host keeps a random key. Only the digest is shared as an invitation.
String newPartyKey() {
  final random = Random.secure();
  return base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
}

String partyDigest(String value) => base64Url.encode(
  sha256.convert(utf8.encode(value)).bytes.take(24).toList(),
);

bool validKey(Object? s) =>
    s is String && s.length == 32 && RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(s);

bool localAddress(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final b = address.rawAddress;
  return address.isLoopback ||
      b[0] == 10 ||
      b[0] == 172 && b[1] >= 16 && b[1] <= 31 ||
      b[0] == 192 && b[1] == 168;
}

class PartyInvite {
  const PartyInvite(this.endpoint, this.room);
  final Uri endpoint;
  final String room;
  PartyInvite.internet(this.room) : endpoint = Uri.parse(partySite);
  bool get online => endpoint.scheme == 'https';
  String get code => online ? 'ERI2.$room' : 'ERI1.$room.$endpoint';
  String get shareable => online ? '$partySite/sala#$code' : code;
  static const _prefix = 'Eri Watch Party · ';
  String get message => '$_prefix$shareable';
  static const maxMessageLength = 345 + 18;

  static Uri? server(String value) {
    if (value.length > 300 || value.contains(RegExp(r'[\s\\@?#]'))) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.port < 0 ||
        uri.port > 65535 ||
        (uri.hasPort && uri.port == 0) ||
        uri.path != '/party') {
      return null;
    }
    if (uri.scheme == 'wss') return uri;
    final ip = InternetAddress.tryParse(uri.host);
    return uri.scheme == 'ws' && uri.hasPort && ip != null && localAddress(ip)
        ? uri
        : null;
  }

  static PartyInvite? parse(String input) {
    final raw = input.trim();
    final value = raw.startsWith(_prefix) ? raw.substring(_prefix.length) : raw;
    var candidate = value;
    for (final prefix in const [
      '$partySite/sala#',
      '$partySite/#',
      'sameeri://sala/',
    ]) {
      if (value.startsWith(prefix)) {
        candidate = value.substring(prefix.length);
        break;
      }
    }
    if (candidate.startsWith('ERI2.') && validKey(candidate.substring(5))) {
      return PartyInvite.internet(candidate.substring(5));
    }
    if (value.length > 345 ||
        !value.startsWith('ERI1.') ||
        value.length < 39 ||
        value[37] != '.') {
      return null;
    }
    final room = value.substring(5, 37);
    final endpoint = server(value.substring(38));
    return validKey(room) && endpoint != null
        ? PartyInvite(endpoint, room)
        : null;
  }
}

Map<String, dynamic>? readPartyMessage(Object? input) {
  if (input is! String || input.length > 2048) return null;
  try {
    final data = jsonDecode(input);
    if (data is Map<String, dynamic> && data['t'] is String) return data;
  } on FormatException {
    return null;
  }
  return null;
}

/// A room alias is opt-in, short-lived and independent of the profile's keys.
class PartyBadge {
  const PartyBadge(this.name, this.color);
  final String name;
  final int color;
  List<Object> encode() => [name, color];
  static PartyBadge? parse(Object? value) {
    if (value is! List || value.length != 2) return null;
    final label = value[0], shade = value[1];
    if (label is! String ||
        label.trim().isEmpty ||
        label.runes.length > 32 ||
        RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(label) ||
        shade is! int ||
        shade < 0 ||
        shade > 5)
      return null;
    return PartyBadge(label.trim(), shade);
  }
}

/// Wire representation only. There is deliberately no media locator or title.
class PartyFrame {
  const PartyFrame(
    this.episode,
    this.position,
    this.duration,
    this.playing,
    this.rate,
  );
  final String episode;
  final int position, duration;
  final bool playing;
  final double rate;

  Map<String, Object> toMap() => {
    'e': episode,
    'p': position,
    'd': duration,
    'a': playing,
    'r': rate,
  };
  static PartyFrame? parse(Object? raw) {
    if (raw is! Map) return null;
    final k = raw['e'], p = raw['p'], d = raw['d'], a = raw['a'], r = raw['r'];
    if (k is! String ||
        !validKey(k) ||
        d is! int ||
        d <= 0 ||
        d > 86400000 ||
        p is! int ||
        p < 0 ||
        p > d ||
        a is! bool ||
        r is! num ||
        !r.isFinite ||
        r < 0.25 ||
        r > 3) {
      return null;
    }
    return PartyFrame(k, p, d, a, r.toDouble());
  }

  int target(int ageMs) => (position + (playing ? (ageMs * rate).round() : 0))
      .clamp(0, duration)
      .toInt();
  bool matches(PartyFrame local) =>
      local.episode == episode && (local.duration - duration).abs() <= 4000;
  int? correction(PartyFrame local, int ageMs) {
    if (!matches(local)) return null;
    final expected = target(ageMs).clamp(0, local.duration).toInt();
    final threshold = playing ? 450 : 120;
    return (local.position - expected).abs() > threshold ? expected : null;
  }
}
