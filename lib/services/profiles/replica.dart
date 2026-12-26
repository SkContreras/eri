import 'dart:convert';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'merge.dart';
import 'profile_book.dart';
import 'vault.dart';

/// Allow-list only catalog records and episode progress. Never export a Hive
/// settings box, Isar file, screenshots, headers, downloads or player sources.
class EriReplica implements ProfileReplica {
  EriReplica(this.book, {this.checkSession});
  final void Function()? checkSession;
  final ProfileBook book;
  Isar get _db => JiruHubStorage.database;
  static final _private = RegExp(
    r'(?:^|")(?:(?:[A-Za-z]:)?\\\\|/(?:home|Users|storage|mnt|data|sdcard|tmp|var)/)|file:|content:|data:|[?&](access_token|api_key|token|sig|signature|authorization|cookie|key|x-amz-signature)=|\.(mp4|m3u8|mkv|webm)([?#"]|$)|https?://[^/\s]*@',
    caseSensitive: false,
  );
  static bool _portable(String value) =>
      value.isNotEmpty &&
      value.length <= 32768 &&
      !_private.hasMatch(value) &&
      !value.contains('\u0000');
  static String? _cover(String? value) {
    if (value == null || !_portable(value)) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return value;
  }

  LibraryRow _profile() =>
      LibraryRow(book.active.edited, [book.active.name, book.active.color]);
  static LibraryRow _favorite(Favorite f) => LibraryRow(
    f.date.millisecondsSinceEpoch,
    [f.type.name, f.title, _cover(f.cover)],
  );
  static LibraryRow _history(History h) =>
      LibraryRow(h.date.millisecondsSinceEpoch, [
        h.type.name,
        h.title,
        _cover(h.cover),
        h.episodeGroupId,
        h.episodeId,
        h.episodeTitle,
        h.progress,
        h.totalProgress,
      ]);
  static LibraryRow? _progress(Object? raw) {
    final p = EpisodeProgress.decode(raw);
    if (p == null) return null;
    return LibraryRow(p.savedAt, [
      p.position,
      p.duration,
      p.completed,
      p.edition,
      if (p.scope != null && _portable(p.scope!)) p.scope else null,
    ]);
  }

  @override
  Future<Library> snapshot() async {
    final rows = <String, LibraryRow>{'profile': _profile()};
    void add(String kind, String package, String url, LibraryRow row) {
      if (!_portable(package) || !_portable(url)) return;
      final id = jsonEncode([kind, package, url]);
      if ((rows[id]?.time ?? -1) < row.time) rows[id] = row;
    }

    final records = await _db.txn(
      () async => (
        await _db.favorites.where().findAll(),
        await _db.historys.where().findAll(),
      ),
    );
    for (final f in records.$1) {
      add('f', f.package, f.url, _favorite(f));
    }
    for (final h in records.$2) {
      add('h', h.package, h.url, _history(h));
    }
    final raw = JiruHubStorage.progress.read();
    if (raw != null && raw is! Map) throw const SyncFailure('corrupt');
    if (raw is Map) {
      for (final title in raw.entries) {
        final t = title.key;
        if (t is! String || !_portable(t) || title.value is! Map) continue;
        for (final ep in (title.value as Map).entries) {
          final e = ep.key;
          if (e is! String || !_portable(e)) continue;
          final row = _progress(ep.value);
          if (row != null) rows[jsonEncode(['p', t, e])] = row;
        }
      }
    }
    return rows;
  }

  static List<String> _identity(String id) {
    final keys = (jsonDecode(id) as List<dynamic>).cast<String>();
    if (keys.length != 3 ||
        !const {'f', 'h', 'p'}.contains(keys[0]) ||
        !keys.every(_portable) ||
        jsonEncode(keys) != id) {
      throw const SyncFailure('corrupt');
    }
    if (keys[0] == 'p') {
      final title = jsonDecode(keys[1]) as List<dynamic>;
      final episode = jsonDecode(keys[2]);
      final canonical =
          title.length == 2 &&
          title[0] == 'canonical-release' &&
          title[1] is int &&
          episode is int;
      final source =
          title.length == 2 &&
          title.every((v) => v is String) &&
          episode is List &&
          episode.length == 3 &&
          episode[0] is int &&
          episode[1] is String &&
          episode[2] is String;
      if (!canonical && !source) throw const SyncFailure('corrupt');
    }
    return keys;
  }

  @override
  void validate(Library changes) {
    try {
      for (final entry in changes.entries) {
        final v = entry.value.fields;
        if (entry.key == 'profile') {
          if (v == null ||
              v.length != 2 ||
              !LocalProfile(
                'local',
                v[0] as String,
                v[1] as int,
                entry.value.time,
              ).valid) {
            throw const SyncFailure('corrupt');
          }
          continue;
        }
        final kind = _identity(entry.key)[0];
        if (v == null) continue;
        if (kind == 'p') {
          if (v.length != 5 ||
              v[0] is! int ||
              v[1] is! int ||
              v[2] is! bool ||
              (v[1] as int) <= 0 ||
              (v[0] as int) < 0 ||
              (v[0] as int) > (v[1] as int) ||
              v[3] != null && v[3] is! String ||
              v[4] != null && !_portable(v[4] as String)) {
            throw const SyncFailure('corrupt');
          }
        } else {
          if (v.length != (kind == 'f' ? 3 : 8) ||
              v[1] is! String ||
              (v[1] as String).length > 8192 ||
              _cover(v[2] as String?) != v[2] ||
              kind == 'h' &&
                  (v[3] is! int ||
                      v[4] is! int ||
                      v.skip(5).any((s) => s is! String))) {
            throw const SyncFailure('corrupt');
          }
          ExtensionType.values.byName(v[0] as String);
        }
      }
    } catch (_) {
      throw const SyncFailure('corrupt');
    }
  }

  @override
  Future<bool> apply(Library expected, Library changes) async {
    checkSession?.call();
    validate(changes);
    bool clean = true;
    bool unchanged(String key, LibraryRow? now) {
      final previous = expected[key];
      if (now == null ? previous == null : now.same(previous)) return true;
      clean = false;
      return false;
    }

    final changesById = {
      for (final id in changes.keys)
        if (id != 'profile') id: _identity(id),
    };
    final items = changesById.entries.where((e) => e.value[0] != 'p').toList();
    if (items.isNotEmpty) {
      await _db.writeTxn(() async {
        checkSession?.call();
        for (final item in items) {
          final row = changes[item.key]!, v = row.fields;
          final kind = item.value[0],
              package = item.value[1],
              url = item.value[2];
          final date = DateTime.fromMillisecondsSinceEpoch(row.time);
          if (kind == 'f') {
            final hits = await _db.favorites
                .where()
                .packageUrlEqualTo(package, url)
                .findAll();
            hits.sort((a, b) => b.date.compareTo(a.date));
            if (!unchanged(
              item.key,
              hits.isEmpty ? null : _favorite(hits.first),
            )) {
              continue;
            }
            if (v == null) {
              await _db.favorites.deleteAll(hits.map((r) => r.id).toList());
            } else {
              final f = hits.firstOrNull ?? Favorite();
              await _db.favorites.put(
                f
                  ..package = package
                  ..url = url
                  ..date = date
                  ..type = ExtensionType.values.byName(v[0] as String)
                  ..title = v[1] as String
                  ..cover =
                      (v[2] as String?) ??
                      (_cover(f.cover) == null ? f.cover : null),
              );
            }
          } else {
            final hits = await _db.historys
                .where()
                .packageUrlEqualTo(package, url)
                .findAll();
            hits.sort((a, b) => b.date.compareTo(a.date));
            if (!unchanged(
              item.key,
              hits.isEmpty ? null : _history(hits.first),
            )) {
              continue;
            }
            if (v == null) {
              await _db.historys.deleteAll(hits.map((r) => r.id).toList());
            } else {
              final h = hits.firstOrNull ?? History();
              await _db.historys.put(
                h
                  ..package = package
                  ..url = url
                  ..date = date
                  ..type = ExtensionType.values.byName(v[0] as String)
                  ..title = v[1] as String
                  ..cover =
                      (v[2] as String?) ??
                      (_cover(h.cover) == null ? h.cover : null)
                  ..episodeGroupId = v[3] as int
                  ..episodeId = v[4] as int
                  ..episodeTitle = v[5] as String
                  ..progress = v[6] as String
                  ..totalProgress = v[7] as String,
              );
            }
          }
        }
        checkSession?.call();
      });
    }
    final progress = changesById.entries
        .where((e) => e.value[0] == 'p')
        .toList();
    if (progress.isNotEmpty) {
      await EpisodeProgressStore.applySynced((all) {
        checkSession?.call();
        final touched = <String, Map<Object?, Object?>>{};
        for (final e in progress) {
          final title = e.value[1], ep = e.value[2];
          final episodes = touched.putIfAbsent(
            title,
            () => Map<Object?, Object?>.of(
              all[title] as Map<Object?, Object?>? ?? const {},
            ),
          );
          if (!unchanged(e.key, _progress(episodes[ep]))) continue;
          final row = changes[e.key]!, v = row.fields;
          if (v == null) {
            episodes.remove(ep);
          } else {
            episodes[ep] = EpisodeProgress(
              v[0] as int,
              v[1] as int,
              completed: v[2] as bool,
              savedAt: row.time,
              edition: v[3] as String?,
              scope: v[4] as String?,
            ).toMap();
          }
        }
        for (final e in touched.entries) {
          if (e.value.isEmpty) {
            all.remove(e.key);
          } else {
            all[e.key] = e.value;
          }
        }
        return touched.isNotEmpty;
      });
    }
    checkSession?.call();
    final meta = changes['profile'];
    if (meta != null && unchanged('profile', _profile())) {
      await book.edit(
        meta.fields![0] as String,
        meta.fields![1] as int,
        time: meta.time,
      );
    }
    return clean;
  }
}
