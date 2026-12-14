import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/profiles/merge.dart';
import 'package:jiruhub/services/profiles/profile_book.dart';
import 'package:jiruhub/services/profiles/vault.dart';

class MemoryVault implements VaultRemote {
  final data = <String, VaultVersion>{};
  Future<void> Function()? beforeWrite;
  int calls = 0;
  bool offline = false;
  @override
  Future<VaultVersion> exchange(
    String action,
    String access,
    int revision, [
    String? sealed,
  ]) async {
    calls++;
    if (offline) throw const SyncFailure('offline');
    if (action == 'write' && beforeWrite != null) {
      final race = beforeWrite!;
      beforeWrite = null;
      await race();
    }
    final row = data[access];
    if (action == 'read' && row != null) {
      return row.revision == revision ? VaultVersion(revision, null) : row;
    }
    if (row == null && action != 'create') throw const SyncFailure('missing');
    if ((row?.revision ?? 0) != revision) throw const SyncFailure('conflict');
    if (action == 'erase') return data.remove(access)!;
    return data[access] = VaultVersion(revision + 1, sealed);
  }
}

class _Local implements ProfileReplica {
  final Library rows = {
    'profile': const LibraryRow(0, ['Eri', 0]),
  };
  int reads = 0;
  @override
  Future<Library> snapshot() async {
    reads++;
    return Library.of(rows);
  }

  @override
  void validate(Library changes) {}
  @override
  Future<bool> apply(Library expected, Library changes) async {
    for (final e in changes.entries) {
      if (e.value.removed) {
        rows.remove(e.key);
      } else {
        rows[e.key] = e.value;
      }
    }
    return true;
  }
}

void main() {
  test(
    'Original path is preserved, profiles survive restart, paths cannot escape root',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri-book-');
      addTearDown(() => dir.delete(recursive: true));
      final first = await ProfileBook.open(
        dir.path,
        choose: (_) => throw StateError('unexpected picker'),
      );
      expect(first.active.directory(dir.path), dir.path);
      await first.edit('Luna', 2);
      await first.add('Sol', 3);
      final second = await ProfileBook.open(
        dir.path,
        choose: (choices) async => choices.last.id,
      );
      expect(second.active.name, 'Sol');
      expect(second.profiles.first.name, 'Luna');
      expect(
        second.active.directory(dir.path),
        startsWith('${dir.path}${Platform.pathSeparator}profiles'),
      );
      await expectLater(second.add(' ', 1), throwsFormatException);
      final unsafe = second.profiles.map((p) => p.json()).toList();
      unsafe.last['id'] = '../outside';
      await File(
        '${dir.path}/eri-profiles-v1.json',
      ).writeAsString(jsonEncode(unsafe));
      await expectLater(ProfileBook.open(dir.path), throwsFormatException);
    },
  );

  test('Random encryption authenticates content, key and revision', () async {
    final a = await ProfileKey.parse(ProfileKey.generate());
    final b = await ProfileKey.parse(ProfileKey.generate());
    const raw = {'name': 'demo'};
    final sealed = await a.seal(raw, 1);
    expect(a.access, isNot(contains(a.code.substring(7))));
    expect(await a.seal(raw, 1), isNot(sealed));
    expect(await a.open(sealed, 1), raw);
    final bytes = base64Decode(sealed);
    bytes.last ^= 1;
    for (final attempt in [
      () => b.open(sealed, 1),
      () => a.open(sealed, 2),
      () => a.open(base64Encode(bytes), 1),
    ]) {
      await expectLater(attempt(), throwsA(isA<SyncFailure>()));
    }
    await expectLater(
      ProfileKey.parse('ERI-P1.wrong'),
      throwsA(isA<SyncFailure>()),
    );
  });

  test(
    'Link merges independent rows, resolves changes and propagates deletions offline',
    () async {
      final remote = MemoryVault(), x = _Local(), y = _Local();
      final key = await ProfileKey.parse(ProfileKey.generate());
      final a = SyncEngine(remote, x), b = SyncEngine(remote, y);
      x.rows['profile'] = const LibraryRow(20, ['Luna', 1]);
      x.rows['favorite'] = const LibraryRow(21, ['one']);
      y.rows['other'] = const LibraryRow(5, ['two']);
      final first = await a.create(key);
      final second = (await b.sync(key, null)).next;
      expect(y.rows['profile']!.fields!.first, 'Luna');
      expect(y.rows.containsKey('favorite'), isTrue);
      expect(second.revision, 2);
      x.rows.remove('favorite');
      x.rows['episode'] = const LibraryRow(40, [100]);
      y.rows['episode'] = const LibraryRow(41, [130]);
      final newer = (await b.sync(key, second)).next;
      final after = (await a.sync(key, first)).next;
      expect(x.rows['episode']!.fields, [130]);
      expect(x.rows.containsKey('other'), isTrue);
      final restored = await Checkpoint.load(key, newer.revision, newer.sealed);
      final next = (await b.sync(key, restored)).next;
      expect(y.rows.containsKey('favorite'), isFalse);
      expect(next.rows['favorite']!.removed, isTrue);
      expect(after.revision, next.revision);
      final reads = y.reads;
      await b.sync(key, next, dirty: false);
      expect(y.reads, reads);
      await remote.exchange('erase', key.access, next.revision);
      await expectLater(a.sync(key, after), throwsA(isA<SyncFailure>()));
      expect(remote.data, isEmpty);
    },
  );

  test(
    'Stale writer fetches the newer snapshot and retries without losing independent changes',
    () async {
      final remote = MemoryVault(), x = _Local(), y = _Local();
      final key = await ProfileKey.parse(ProfileKey.generate());
      final a = SyncEngine(remote, x), b = SyncEngine(remote, y);
      final old = await a.create(key);
      x.rows['left'] = const LibraryRow(1, ['L']);
      y.rows['right'] = const LibraryRow(2, ['R']);
      remote.beforeWrite = () async {
        await b.sync(key, old);
      };
      final result = await a.sync(key, old);
      expect(result.next.revision, 3);
      expect(x.rows.keys, containsAll(['left', 'right']));
      expect((await b.sync(key, old)).next.revision, 3);
      expect(y.rows.keys, containsAll(['left', 'right']));
    },
  );

  test('Equal timestamps are deterministic and a deletion wins a tie', () {
    const a = LibraryRow(2, ['L']),
        b = LibraryRow(2, ['R']),
        gone = LibraryRow(2, null);
    LibraryRow win(LibraryRow l, LibraryRow r) =>
        MergePlan.build({}, {'k': l}, {'k': r}, 3).rows['k']!;
    expect(win(a, b).same(win(b, a)), isTrue);
    expect(win(a, gone).removed, isTrue);
    expect(win(gone, a).removed, isTrue);
  });
}
