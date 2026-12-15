import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive/hive.dart';

/// Hive stores random references. Only the active profile can resolve them.
/// A new reference is committed only after a successful keyring round-trip.
class AccountCredentials {
  AccountCredentials(this.box, this.profile, {this.storage = const FlutterSecureStorage()});
  final Box<dynamic> box;
  final String profile;
  final FlutterSecureStorage storage;
  static const _prefix = 'keyring-v1-';
  static const _volatile = 'memory-v1-';
  static const _deadline = Duration(seconds: 4);
  final _values = <String, String>{};
  final pending = <String>{};
  Future<void> _queue = Future.value();

  String _slot(String key, String ref) => 'eri-$profile-$key-$ref';
  String value(String key) => _values[key] ?? '';

  Future<void> restore(String key, {String? publicOption}) async {
    final raw = box.get(key);
    if (raw is! String || raw.isEmpty) return;
    if (raw == publicOption) {
      _values[key] = raw;
      return;
    }
    if (raw.startsWith(_volatile)) {
      await box.put(key, '');
      return;
    }
    if (raw.startsWith(_prefix)) {
      try {
        final secret = await storage.read(key:_slot(key,raw)).timeout(_deadline);
        if (secret == null || secret.isEmpty) {
          pending.add(key);
        } else {
          _values[key] = secret;
        }
      } catch (_) {
        pending.add(key);
      }
      return;
    }
    // Older installations may still have a plain token. Keep it until
    // migration succeeds, including when the OS keyring is locked.
    _values[key] = raw;
    try {
      await _commit(key,raw,const {},migration:true);
    } catch (_) {
      pending.add(key);
    }
  }

  Future<void> save(String key, String value, {Map<String,dynamic> extra = const {},
      String? publicOption}) {
    final next = _queue.then((_) => _commit(key,value,extra,publicOption:publicOption));
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _delete(String slot) async {
    try {
      await storage.delete(key:slot).timeout(_deadline);
    } catch (_) {
      // An obsolete slot is never loaded again, even if the keyring is locked.
    }
  }

  Future<void> _commit(String key,String secret,Map<String,dynamic> extra,
      {bool migration = false, String? publicOption}) async {
    final old = box.get(key);
    final previous = value(key);
    var ref = secret;
    final wasPending = pending.contains(key);
    var temporary = false;
    if (secret.isNotEmpty && secret != publicOption) {
      final random = Random.secure();
      final id = base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
      ref = _prefix + id;
      final slot = _slot(key,ref);
      try {
        await storage.write(key:slot,value:secret).timeout(_deadline);
        if (await storage.read(key:slot).timeout(_deadline) != secret) {
          throw StateError('Could not verify the keyring entry');
        }
      } catch (_) {
        unawaited(_delete(slot));
        // Never destroy an existing keyring entry to replace it with a
        // temporary one while the system keyring is unavailable.
        if (migration || (old is String && old.startsWith(_prefix))) {
          pending.add(key);
          rethrow;
        }
        temporary = true;
        ref = _volatile + id;
      }
    }
    _values[key] = secret;
    if (temporary) { pending.add(key); } else { pending.remove(key); }
    try {
      await box.putAll({...extra, key:ref});
    } catch (_) {
      _values[key] = previous;
      if (wasPending) { pending.add(key); } else { pending.remove(key); }
      if (ref.startsWith(_prefix)) await _delete(_slot(key,ref));
      rethrow;
    }
    if (old is String && old.startsWith(_prefix) && old != ref) {
      await _delete(_slot(key,old));
    }
  }
}
