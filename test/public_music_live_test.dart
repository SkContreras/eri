import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/providers/music_catalog.dart';

void main() {
  test('public metadata without a session', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(
            options.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('cookie')),
          );
          expect(
            options.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('authorization')),
          );
          handler.next(options);
        },
      ),
    );
    final service = AnimeThemesProvider(
      dio: dio,
      allowed: () => true,
      readCache: (_, __) async => null,
      writeCache: (_, __, ___, ____) async {},
      clearCache: () async {},
    );
    final result = await service.load(154587, allowNsfw: false);
    expect(result.themes, isNotEmpty);
    final seitokai = await service.load(191656, allowNsfw: false);
    expect(seitokai.themes, isNotEmpty);
    expect(seitokai.themes.every((item) => item.aniListId == 191656), isTrue);
    final catalog = MusicCatalog(
      dio: dio,
      permitted: () => true,
      epoch: () => 0,
      allowNsfw: () => false,
    );
    addTearDown(catalog.dispose);
    final found = await catalog.fetch(
      const MusicQuery(MusicView.search, value: 'Frieren'),
      cancel: CancelToken(),
    );
    expect(found.tracks, isNotEmpty);
    const query = MusicQuery(MusicView.latest);
    final latest = await catalog.fetch(query, cancel: CancelToken());
    expect(latest.tracks, isNotEmpty);
    expect(latest.cursor, isNotNull);
    final next = await catalog.fetch(
      query,
      page: 2,
      cursor: latest.cursor,
      cancel: CancelToken(),
    );
    expect(next.cursor, isNot(latest.cursor));
    expect(next.tracks, isNotEmpty);
  }, skip: !const bool.fromEnvironment('LIVE_ANIMETHEMES'));
}
