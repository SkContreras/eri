import 'dart:io';
import 'package:jiruhub/services/profiles/vault.dart';

/// Opt-in smoke test. Two throwaway identities, no local library or saved keys.
Future<void> main() async {
  const client = SupabaseVault();
  final a = await ProfileKey.parse(ProfileKey.generate());
  final b = await ProfileKey.parse(a.code);
  final other = await ProfileKey.parse(ProfileKey.generate());
  Future<void> expectFailure(
    String reason,
    Future<void> Function() call,
  ) async {
    try {
      await call();
    } on SyncFailure catch (error) {
      if (error.reason == reason) return;
      throw StateError('Unexpected response ${error.reason}');
    }
    throw StateError('Expected $reason');
  }

  bool created = false;
  try {
    final sealed = await a.seal({'test': 'demo'}, 1);
    final added = await client.exchange('create', a.access, 0, sealed);
    created = true;
    if (added.revision != 1) throw StateError('create');
    stdout.writeln('create ok');
    final read = await client.exchange('read', b.access, 0);
    if ((await b.open(read.sealed!, read.revision))['test'] != 'demo') {
      throw StateError('restore');
    }
    await expectFailure('missing', () async {
      await client.exchange('read', other.access, 0);
    });
    stdout.writeln('second client and profile isolation ok');
    final next = await b.seal({'test': 'change'}, 2);
    await client.exchange('write', b.access, 1, next);
    await expectFailure('conflict', () async {
      await client.exchange('write', a.access, 1, next);
    });
    if ((await client.exchange('read', a.access, 2)).sealed != null) {
      throw StateError('unchanged');
    }
    stdout.writeln('version conflict and no-change response ok');
  } finally {
    if (created) {
      final now = await client.exchange('read', a.access, 0);
      await client.exchange('erase', a.access, now.revision);
      await expectFailure('missing', () async {
        await client.exchange('read', b.access, 0);
      });
      stdout.writeln('erasure ok');
    }
  }
}
