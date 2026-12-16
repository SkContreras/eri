import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/media/episode_sources.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/pages/watch/episode_source_host.dart';

class _Runtime extends ExtensionService {
  _Runtime(
    String name, {
    this.type = ExtensionWatchBangumiType.mp4,
    this.malId = 12,
    this.title = 'Summer',
    this.audio = 'SUB',
    this.episodes = const [2, 1],
    this.pending,
  }) {
    extension = Extension(
      package: name,
      name: name,
      lang: 'es',
      author: '',
      version: '1',
      license: '',
      type: ExtensionType.bangumi,
      webSite: 'https://example.org',
    );
    isinit = true;
  }
  final ExtensionWatchBangumiType type;
  final int malId;
  final String title, audio;
  final List<int> episodes;
  final Completer<Object?>? pending;
  final watches = <String>[];
  int searches = 0;
  late final fixture = ExtensionDetail(
    title: title,
    malId: malId,
    episodes: [
      ExtensionEpisodeGroup(
        title: 'Episodios',
        audioLabel: audio,
        urls: [
          for (final n in episodes)
            ExtensionEpisode(
              name: 'Episodio $n',
              episodeNumber: n,
              url: '/episode/$n',
            ),
        ],
      ),
    ],
  );
  @override
  Future<List<ExtensionListItem>> search(
    String kw,
    int page, {
    Map<String, List<String>>? filter,
  }) async {
    searches++;
    return [ExtensionListItem(title: title, url: '/anime')];
  }

  @override
  Future<ExtensionDetail> detail(String url) async => fixture;
  @override
  Future<Object?> watch(String url) async {
    watches.add(url);
    return pending?.future ??
        ExtensionBangumiWatch(type: type, url: 'https://example.org$url');
  }

  CatalogSourceDetail get source => CatalogSourceDetail(
    package: extension.package,
    version: '1',
    name: extension.name,
    url: '/anime',
    detail: fixture,
  );
}

void main() {
  final old = ExtensionUtils.runtimes;
  late _Runtime origin;
  late DiscoverCancellation token;
  late Completer<void> disposed;
  setUp(() {
    origin = _Runtime('source', episodes: [1, 2]);
    token = DiscoverCancellation();
    disposed = Completer<void>();
    ExtensionUtils.runtimes = {'source': origin};
  });
  tearDown(() {
    token.cancel();
    if (!disposed.isCompleted) disposed.complete();
    ExtensionUtils.runtimes = old;
  });
  void install(_Runtime runtime) =>
      ExtensionUtils.runtimes[runtime.extension.package] = runtime;

  Future<EpisodeHandoff?> choose({
    String? selected,
    bool online = true,
    SourcePreference preference = const SourcePreference(),
    EpisodeHandoff? previous,
    String? page,
  }) {
    final selectedSource = previous?.playback.target.source ?? origin.source;
    final sources = EpisodeSources(
      source: selectedSource,
      group: 0,
      preference: preference,
      online: () => online,
      catalog: () => null,
      keyAt: (_) => null,
      replace: (_) => false,
      previous: previous,
    );
    return sources.resolve(
      index: previous?.playback.target.index ?? 0,
      number: 1,
      currentServer: 'SUB · HLS',
      cancellation: token,
      active: () => true,
      released: disposed.future,
      position: const Duration(seconds: 23),
      duration: const Duration(minutes: 24),
      package: selected,
      onTrying: (_) {},
      page: page,
    );
  }

  test(
    'same episode on a reverse-ordered source precedes web and never loops',
    () async {
      final web = _Runtime('web', type: ExtensionWatchBangumiType.browser);
      final local = _Runtime('local');
      install(web);
      install(local);
      final first = await choose();
      expect(first!.playback.target.source.package, 'local');
      expect(first.playback.target.index, 1);
      expect(local.watches, ['/episode/1']);
      expect(first.position, const Duration(seconds: 23));
      final last = await choose(previous: first);
      expect(last!.playback.target.source.package, 'web');
      expect(await choose(previous: last), isNull);
      expect(origin.watches, isEmpty);
      expect(local.watches, hasLength(1));
    },
  );

  test(
    'preserves the original web option with the original runtime and no foreign headers',
    () async {
      install(_Runtime('second'));
      final result = await choose(page: 'https://example.org/player');
      final last = await choose(previous: result);
      expect(last!.playback.runtime, same(origin));
      expect(last.playback.watch.headers, isNull);
      expect(last.playback.watch.url, 'https://example.org/player');
    },
  );

  test(
    'conflicting IDs, other season, ambiguous episode and disabled extensions are never opened',
    () async {
      final rows = [
        _Runtime('conflict', malId: 13),
        _Runtime('sequel', title: 'Summer 2nd Season'),
        _Runtime('repeat', episodes: [1, 1]),
        _Runtime('disabled')..isinit = false,
      ];
      for (final row in rows) {
        install(row);
        expect(await choose(selected: row.extension.package), isNull);
        expect(row.watches, isEmpty);
      }
      expect(rows.last.searches, 0);
    },
  );

  test(
    'automatic selection respects language, manual mode, permissions and opt-out',
    () async {
      final other = _Runtime('second', audio: 'DUB');
      install(other);
      expect(await choose(online: false), isNull);
      expect(
        await choose(
          preference: const SourcePreference(mode: SourceMode.manual),
        ),
        isNull,
      );
      expect(
        await choose(preference: const SourcePreference(recover: false)),
        isNull,
      );
      expect(other.searches, 0);
      expect(await choose(), isNull);
      expect(other.watches, isEmpty);
      expect((await choose(selected: 'second'))!.manual, isTrue);
    },
  );

  test('cancelled or replaced runtime cannot take over', () async {
    for (final replace in [true, false]) {
      final pending = Completer<Object?>();
      final loading = _Runtime('second', pending: pending);
      install(loading);
      final result = choose();
      await Future<void>.delayed(Duration.zero);
      expect(loading.watches, ['/episode/1']);
      if (replace) {
        install(_Runtime('second'));
      } else {
        token.cancel();
      }
      pending.complete(
        ExtensionBangumiWatch(
          type: ExtensionWatchBangumiType.mp4,
          url: 'https://example.org/file.mp4',
        ),
      );
      expect(await result, isNull);
    }
  });

  testWidgets(
    'route removes the original player and waits for release before opening a replacement',
    (tester) async {
      disposed = Completer<void>();
      install(_Runtime('second'));
      final next = await choose();
      expect(next, isNotNull);
      await tester.pumpWidget(
        MaterialApp(
          home: EpisodeSourceHost(
            builder: (change, replace) => Scaffold(
              body: change == null
                  ? TextButton(
                      onPressed: () => replace(next!),
                      child: const Text('Original'),
                    )
                  : const Text('Second'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Original'));
      await tester.pump();
      expect(find.text('Original'), findsNothing);
      expect(find.text('Second'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      disposed.complete();
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
    },
  );
}
