import 'dart:io';
import 'vault.dart';

typedef HubCall = Future<Json> Function(Json body);

class ManagedVault implements VaultRemote {
  ManagedVault(this.proof, {this.call = _send});
  final String proof;
  final HubCall call;
  static Future<Json> _send(Json data) => postProfile('hub', data);
  static String random() => ProfileKey.generate().substring(7);
  static String get label => switch (Platform.operatingSystem) {
    'android' => 'Android',
    'linux' => 'Linux',
    'windows' => 'Windows',
    'macos' => 'macOS',
    'ios' => 'iOS',
    _ => 'Eri',
  };
  static Future<({ProfileKey key, String ticket})> parse(String code) async {
    final parts = code.trim().split('.');
    if (parts.length != 3 ||
        parts.first != 'ERI-P2' ||
        !RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(parts.last)) {
      throw const SyncFailure('invalid');
    }
    return (
      key: await ProfileKey.parse('ERI-P1.${parts[1]}'),
      ticket: parts.last,
    );
  }

  Future<Json> send(String access, String action, [Json args = const {}]) =>
      call({...args, 'action': action, 'device': proof, 'token': access});
  Future<String> pair(ProfileKey key) async {
    final ticket = random();
    await send(key.access, 'ticket', {'ticket': ticket});
    return 'ERI-P2.${key.code.substring(7)}.$ticket';
  }

  Future<void> enroll(ProfileKey key, String ticket) async {
    await send(key.access, 'enroll', {'label': label, 'ticket': ticket});
  }

  @override
  Future<VaultVersion> exchange(
    String action,
    String access,
    int revision, [
    String? sealed,
  ]) async {
    final reply = await send(access, action, {
      'revision': revision,
      if (sealed != null) 'sealed': sealed,
      if (action == 'create') 'label': label,
    });
    return VaultVersion(reply['revision'] as int, reply['sealed'] as String?);
  }
}
