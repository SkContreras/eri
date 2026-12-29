import 'dart:convert';

import 'cloud_config.dart';

/// A public lobby handle is temporary and cannot be used to join a PartyCloud
/// session. Only the host can return a private PartyInvite after admission.
enum RoomVisibility { hidden, request, public }

class RoomLink {
  const RoomLink._(this.mode, this.key);
  final RoomVisibility mode;
  final String key;
  bool get approval => mode == RoomVisibility.request;
  String get code => 'ERID1.${approval ? 'R' : 'P'}.$key';
  String get url => '$partySite/sala#$code';
  static final _key = RegExp(r'^[\w-]{42}[AEIMQUYcgkosw048]$');
  static bool validKey(String value) =>
      value.length == 43 && _key.hasMatch(value) && value != 'A' * 43;
  factory RoomLink.forHost(RoomVisibility mode, List<int> bytes) {
    final key = base64UrlEncode(bytes).replaceAll('=', '');
    if (mode == RoomVisibility.hidden || bytes.length != 32 || !validKey(key)) {
      throw ArgumentError('Invalid room link');
    }
    return RoomLink._(mode, key);
  }

  static RoomLink? parse(String value) {
    if (value.length > 320) return null;
    var code = value.trim();
    for (final prefix in const ['$partySite/sala#', 'sameeri://sala/']) {
      if (code.startsWith(prefix)) {
        code = code.substring(prefix.length);
        break;
      }
    }
    if (code.length != 51 || !validKey(code.substring(8))) return null;
    final mode = switch (code.substring(0, 8)) {
      'ERID1.P.' => RoomVisibility.public,
      'ERID1.R.' => RoomVisibility.request,
      _ => null,
    };
    return mode == null ? null : RoomLink._(mode, code.substring(8));
  }
}

/// Immutable data permitted in SET_ACTIVITY. It never includes a bearer code.
typedef RoomActivity = ({RoomLink link, int people});
