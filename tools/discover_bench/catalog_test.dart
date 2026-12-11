// Copied to test/ in a disposable checkout of each revision.
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/catalog_results.dart';
import 'discover_catalog_test.dart' show result;

void main() {
  test('catalog with 1200 source rows and 400 known releases', () {
    String title(int i) => i == 1 ? 'Orion' : i == 2 ? 'Orion Season 2' : 'Estrella $i';
    final media = <CatalogMedia>[
      for (var i = 1; i <= 400; i++) {
        'id': i, 'isAdult': false, 'format': 'TV', 'status': 'FINISHED',
        'episodes': 12, 'title': {'romaji': title(i)}, 'synonyms': ['Star $i'],
        'startDate': {'year': 2020, 'month': 1, 'day': 1},
        'relations': {'edges': [
          if (i <= 2) {
            'relationType': i == 1 ? 'SEQUEL' : 'PREQUEL',
            'node': {'id': i == 1 ? 2 : 1, 'type': 'ANIME', 'isAdult': false},
          },
        ]},
      },
    ];
    expect(media.map(OfficialInstallment.decode).whereType<OfficialInstallment>(), hasLength(400));
    final sources = [
      for (var i = 0; i < 6; i++)
        result('fixture$i', [
          for (var row = 0; row < 200; row++)
            ExtensionListItem(title: title(row + 1 + (i % 2) * 200),
              url: '/title/$row', releaseDate: '2020', episodeCount: 12,
              anilistId: row + 1 + (i % 2) * 200,
              tags: [row.isEven ? 'Drama' : 'Acción'], popularity: 200 - row),
        ]),
    ];
    final timings = <String,List<int>>{};
    final digests = <String>[];
    final cache = CatalogResultsCache();
    for (var cycle = -4; cycle < 15; cycle++) {
      T measure<T>(String key, T Function() run) {
        final sw = Stopwatch()..start();
        final value = run();
        sw.stop();
        if (cycle >= 0) (timings[key] ??= []).add(sw.elapsedMicroseconds);
        return value;
      }
      final series = measure('series', () => UnifiedCatalogStore.seriesIndex(media));
      expect(series[2]?.root, 1);
      final query = cycle.isOdd ? 'estrella 19' : 'orion';
      final catalog = measure('rank', () =>
          cache.resolve(sources, query, media: media));
      final all = measure('groups', () =>
          CatalogProjection(catalog.select(), allTitles: catalog.titles, series: series));
      final filters = measure('filters', () => [
        for (final order in CatalogOrder.values)
          catalog.select(tag: 'Drama', year: 2020, order: order),
      ]);
      final sectionCount = all.sections.values
          .expand((groups) => groups).fold<int>(0, (sum, g) => sum + g.matches.length);
      expect(sectionCount, 1200);
      final description = [
        for (final groups in [all.groups, ...all.sections.values])
          [for (final g in groups) [g.canonicalRoot, g.canonicalTitle, g.verified,
            for (final m in g.matches) [m.source.package, m.item.url, g.releaseFor(m)]]],
        for (final rows in filters)
          [for (final row in rows) [row.anilistId, row.matches.first.item.title]],
      ];
      if (cycle >= 0) {
        digests.add(sha256.convert(utf8.encode(jsonEncode(description))).toString());
      }
    }
    final output = {'timesUs':timings,'signatures':digests};
    File(Platform.environment['ERI_RESULT']!).writeAsStringSync(jsonEncode(output));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
