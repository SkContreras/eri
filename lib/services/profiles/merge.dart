import 'dart:convert';
import 'dart:isolate';
import 'vault.dart';

/// Stable IDs are source + title, or title + episode. Never sync an Isar ID.
typedef Library = Map<String, LibraryRow>;

class LibraryRow {
  const LibraryRow(this.time, this.fields);
  final int time;
  final List<dynamic>? fields;
  bool get removed => fields == null;
  bool same(LibraryRow? other) =>
      identical(this, other) ||
      other != null &&
          time == other.time &&
          jsonEncode(fields) == jsonEncode(other.fields);
  List<dynamic> encode() => [time, fields];
  static Library decode(Json data) {
    final rows = <String, LibraryRow>{};
    for (final item in data.entries) {
      final v = item.value;
      if (v is! List ||
          v.length != 2 ||
          v.first is! int ||
          (v.first as int) < 0 ||
          (v.first as int) > 8640000000000000 ||
          v.last != null && v.last is! List) {
        throw const SyncFailure('corrupt');
      }
      rows[item.key] = LibraryRow(v.first as int, v.last as List<dynamic>?);
    }
    return rows;
  }
}

class MergePlan {
  MergePlan(this.rows, this.apply, this.upload);
  final Library rows, apply;
  final bool upload;
  static MergePlan build(Library base, Library local, Library cloud, int now) {
    final rows = Library.of(cloud), apply = <String, LibraryRow>{};
    bool upload = false;
    for (final id in {...base.keys, ...local.keys, ...cloud.keys}) {
      final old = base[id], mine = local[id], remote = cloud[id];
      // A missing record on a new device isn't a delete. Only a previously
      // observed local record can generate a deletion marker.
      final candidate =
          mine ??
          (old != null && !old.removed
              ? LibraryRow(now > old.time ? now : old.time + 1, null)
              : null);
      final unchanged = candidate == null || candidate.same(old);
      LibraryRow? winner;
      if (id == 'profile' &&
          old == null &&
          remote != null &&
          remote.time != 0) {
        winner = remote;
      } else if (remote == null) {
        winner = candidate ?? old;
      } else if (unchanged) {
        winner = remote;
      } else if (remote.same(old)) {
        winner = candidate;
      } else if (candidate.time != remote.time) {
        winner = candidate.time > remote.time ? candidate : remote;
      } else if (remote.removed || candidate.removed) {
        winner = remote.removed ? remote : candidate;
      } else {
        // Deterministic tie break even if devices saved in the same millisecond.
        winner =
            jsonEncode(candidate.fields).compareTo(jsonEncode(remote.fields)) >
                0
            ? candidate
            : remote;
      }
      if (winner == null) continue;
      if (!winner.same(remote)) {
        rows[id] = winner;
        upload = true;
      }
      if (!winner.same(mine) && !(winner.removed && mine == null)) {
        apply[id] = winner;
      }
    }
    return MergePlan(rows, apply, upload);
  }
}

class Checkpoint {
  const Checkpoint(this.revision, this.sealed, this.rows);
  final int revision;
  final String sealed;
  final Library rows;
  static Future<Checkpoint> load(ProfileKey key, int rev, String value) async =>
      Checkpoint(rev, value, LibraryRow.decode(await key.open(value, rev)));
}

abstract interface class ProfileReplica {
  Future<Library> snapshot();

  /// Apply only if local values still match the snapshot taken before the
  /// network operation. Return false when local changes require another pass.
  Future<bool> apply(Library expected, Library changes);
  void validate(Library changes);
}

class SyncEngine {
  SyncEngine(this.remote, this.local);
  final VaultRemote remote;
  final ProfileReplica local;
  static Future<String> _encode(ProfileKey key, Library rows, int rev) =>
      key.seal({for (final e in rows.entries) e.key: e.value.encode()}, rev);

  Future<Checkpoint> create(ProfileKey key) async {
    final rows = await local.snapshot();
    local.validate(rows);
    final sealed = await _encode(key, rows, 1);
    final reply = await remote.exchange('create', key.access, 0, sealed);
    if (reply.revision != 1) throw const SyncFailure('corrupt');
    return Checkpoint(1, sealed, rows);
  }

  Future<({Checkpoint next, bool repeat})> sync(
    ProfileKey key,
    Checkpoint? base, {
    bool dirty = true,
  }) async {
    final baseline = base?.rows ?? <String, LibraryRow>{};
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var retry = 0; retry < 3; retry++) {
      final reply = await remote.exchange(
        'read',
        key.access,
        base?.revision ?? 0,
      );
      if (reply.revision < (base?.revision ?? 1)) {
        throw const SyncFailure('corrupt');
      }
      final current = reply.sealed == null
          ? base
          : await Checkpoint.load(key, reply.revision, reply.sealed!);
      if (current == null || current.revision != reply.revision) {
        throw const SyncFailure('corrupt');
      }
      if (!dirty && identical(current, base)) {
        return (next: current, repeat: false);
      }
      final localRows = await local.snapshot();
      final remoteRows = current.rows;
      local.validate(localRows);
      local.validate(remoteRows);
      if (!remoteRows.containsKey('profile')) {
        throw const SyncFailure('corrupt');
      }
      final plan = await Isolate.run(
        () => MergePlan.build(baseline, localRows, remoteRows, now),
      );
      var next = current;
      if (plan.upload) {
        final rev = current.revision + 1;
        final sealed = await _encode(key, plan.rows, rev);
        try {
          final result = await remote.exchange(
            'write',
            key.access,
            current.revision,
            sealed,
          );
          if (result.revision != rev) throw const SyncFailure('corrupt');
          next = Checkpoint(rev, sealed, plan.rows);
        } on SyncFailure catch (e) {
          if (e.reason == 'conflict') continue;
          rethrow;
        }
      }
      final applied =
          plan.apply.isEmpty || await local.apply(localRows, plan.apply);
      return (next: next, repeat: !applied);
    }
    throw const SyncFailure('conflict');
  }
}
