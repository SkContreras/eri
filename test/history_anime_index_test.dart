import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/history_anime_index.dart';
import 'package:jiruhub/data/services/history_shelf.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';

History watched(String title, int minute, int seconds) => History()
  ..title = title
  ..type = ExtensionType.bangumi
  ..package = 'source-$minute'
  ..url = '/series/$minute'
  ..date = DateTime.utc(2026, 1, 1, 9, minute)
  ..episodeId = 9
  ..episodeGroupId = 1
  ..episodeTitle = 'Episodio 10'
  ..progress = '$seconds'
  ..totalProgress = '1400';

const library = AniListLibraryEntry(
  id: 42,
  title: 'Título principal',
  aliases: ['Nombre largo', 'Alias'],
  cover: 'https://example.org/42.jpg',
  status: 'CURRENT',
  progress: 8,
  adult: false,
);

void main() {
  test(
    'two offline aliases show one card, with the most recent real locator',
    () {
      final early = watched('Nombre largo', 1, 742);
      final latest = watched('Alias', 2, 1400);
      final groups = HistoryEntry.group(
        [early, latest],
        anime: const HistoryAnimeIndex(
          offline: {'Nombre largo': 42, 'Alias': 42},
        ),
      );
      final card = HistoryEntry.select(groups).single;
      expect(card.history, same(latest));
      expect(card.finished, isTrue);
      expect(card.sources, {(package: latest.package, url: latest.url)});
      final pending = HistoryEntry.select(
        groups,
        filter: HistoryFilter.pending,
      ).single;
      expect(pending.history, same(early));
      expect(pending.fraction, closeTo(.53, .001));
      expect(pending.sources, hasLength(1));
      expect(
        HistoryEntry.select(groups, query: 'largo').single.history,
        same(early),
      );
    },
  );

  test('AniList presentation preserves the source and a newer rewatch', () {
    final replay = watched('Alias', 3, 92);
    final entries = HistoryEntry.group(
      [watched('Nombre largo', 1, 1400), replay],
      library: const [library],
    );
    final card = HistoryEntry.select(entries, byProgress: true).single;
    expect(card.title, library.title);
    expect(card.cover, library.cover);
    expect(card.history, same(replay));
    expect(card.position, 92);
    expect(replay.title, 'Alias');
    expect(HistoryEntry.select(entries, query: 'principal'), hasLength(1));
    expect(HistoryEntry.group([], library: const [library]), isEmpty);
  });

  test(
    'conflicting links, seasons, ambiguous titles and readers stay separate',
    () {
      final a = watched('Alias', 1, 10);
      final b = watched('Nombre largo', 2, 20);
      final rows = [
        a,
        b,
        watched('Nombre largo Season 2', 3, 10),
        watched('Alias', 4, 10),
        watched('Alias', 5, 10)..type = ExtensionType.manga,
      ];
      final result = HistoryEntry.select(
        HistoryEntry.group(
          rows,
          anime: HistoryAnimeIndex(
            links: {(package: a.package, url: a.url): 88},
          ),
          library: const [
            library,
            AniListLibraryEntry(
              id: 9,
              title: 'Alias',
              status: 'CURRENT',
              progress: 1,
              adult: false,
            ),
          ],
        ),
      );
      expect(result, hasLength(5));
      expect(result.singleWhere((e) => e.history == a).title, 'Alias');
      expect(result.singleWhere((e) => e.history == b).title, library.title);
    },
  );
}
