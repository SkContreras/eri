// Offline administrator utility. Input is the upstream Manami JSONL or the
// immutable public catalog index produced by Eri. No access to user histories.
// Usage: dart run tools/community/xp_catalog.dart INPUT > xp_catalog.sql
import 'dart:convert';
import 'dart:io';

import 'package:jiruhub/data/services/offline_anime_index.dart';

/// Exclude conflicting IDs even if only one record says FINISHED.
Future<Map<int, int>> finishedAnime(
  Stream<OfflineAnimeIdentity> records,
) async {
  final accepted = <int, int>{};
  final ambiguous = <int>{};
  await for (final row in records) {
    final ids = row.ids['anilist'] ?? const [];
    final id = row.anilist;
    final n = row.episodes;
    if (id == null ||
        id <= 0 ||
        id > 2147483647 ||
        row.status != 'FINISHED' ||
        n == null ||
        n < 1 ||
        n > 20000 ||
        (accepted.containsKey(id) && accepted[id] != n)) {
      ambiguous.addAll(ids);
    } else {
      accepted[id] = n;
    }
  }
  accepted.removeWhere((id, _) => ambiguous.contains(id));
  return accepted;
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln(
      'Usage: dart run tools/community/xp_catalog.dart INPUT > xp_catalog.sql',
    );
    exitCode = 64;
    return;
  }
  final index = Directory(args.single);
  final cached = await index.exists();
  final source = cached
      ? File('${index.path}/records.jsonl')
      : File(args.single);
  Object? metadata = cached
      ? jsonDecode(await File('${index.path}/source.json').readAsString())
      : null;

  Stream<OfflineAnimeIdentity> read() async* {
    var header = !cached;
    var rows = 0;
    await for (final line
        in source
            .openRead()
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (line.trim().isEmpty) continue;
      if (line.length > OfflineAnimeIndex.maxLine) {
        throw const FormatException('Line too long');
      }
      final row = jsonDecode(line);
      if (header) {
        metadata = row;
        header = false;
        continue;
      }
      if (++rows > OfflineAnimeIndex.maxRecords) {
        throw const FormatException('Too many rows');
      }
      final record = cached
          ? OfflineAnimeIdentity.decode(row)
          : OfflineAnimeIdentity.parse(row);
      if (record != null) yield record;
    }
  }

  final catalog = await finishedAnime(read());
  if (!OfflineAnimeIndex.validHeader(metadata) || catalog.isEmpty) {
    throw const FormatException(
      'Expected a Manami catalog with its original source and license header.',
    );
  }
  // Only integers reach SQL. Never embed paths, names or untrusted headers.
  final date = (metadata as Map)['lastUpdate'];
  if (date is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
    throw const FormatException('Invalid edition date');
  }
  final ids = catalog.keys.toList()..sort();
  stdout.writeln('''-- Anime Offline Database, manami-project, $date
-- ${OfflineAnimeIndex.repository}
-- ${OfflineAnimeIndex.license}
-- https://opendatacommons.org/licenses/odbl/1-0/
-- https://opendatacommons.org/licenses/dbcl/1-0/
-- Derived public data: unambiguous AniList ID and episode count of finished releases.
-- Run as the migration owner, after profile_experience.
begin;''');
  for (var start = 0; start < ids.length; start += 500) {
    final rows = ids.skip(start).take(500).map((id) => '($id,${catalog[id]})');
    stdout.writeln(
      'select sum(eri_account.xp_register_release(id, episodes)) '
      'from (values\n${rows.join(',')}\n) as manifest(id, episodes);',
    );
  }
  stdout.writeln('analyze eri_account.xp_catalog;\ncommit;');
  await stdout.flush();
  stderr.writeln(
    '${ids.length} finished releases, ${catalog.values.reduce((a, b) => a + b)} episodes.',
  );
}
