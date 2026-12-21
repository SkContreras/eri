import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/tv_playback.dart';
import 'package:jiruhub/utils/extension.dart';

ExtensionBangumiWatch media(
  String url, [
  ExtensionWatchBangumiType kind = ExtensionWatchBangumiType.mp4,
]) => ExtensionBangumiWatch(url: url, type: kind);

void main() {
  const episode = 'https://provider.example/ver/11';
  const page = 'https://provider.example/watch/11';
  const mp4 = 'https://cdn.example/m.mp4?encoded=true';
  const hls = 'https://cdn.example/m.m3u8';
  const a = 'https://video.example/option-a';
  const b = 'https://video.example/option-b';
  const web = ExtensionWatchBangumiType.browser;
  const manifest = ExtensionWatchBangumiType.hls;

  test(
    'No se aceptan páginas, archivos locales, enlaces de intent, torrent ni errores de extracción',
    () {
      for (final response in [
        media(page, web),
        media(mp4, web),
        media('magnet:?abc', ExtensionWatchBangumiType.torrent),
        media(page),
        media('https://player.example/embed/123'),
        media('https://host.example/movie.HTML?x'),
        media('https://host.example/s/123'),
        media('error://no-playable-server', manifest),
        media('intent://file'),
        media('file:///example.mp4'),
        media('https://user:pwd@host.example/a.mp4'),
      ]) {
        expect(
          () => TvPlayback.onlyNative(response),
          throwsA(isA<TvVideoUnavailable>()),
        );
      }
    },
  );

  test(
    'Una lista mixta conserva las pistas nativas sin páginas ni cabeceras de control',
    () {
      final primary = media(mp4)
        ..browserFallbackUrl = page
        ..headers = {
          'Referer': episode,
          'X-Primary-Server': 'SUB · Uno',
          'X-Servers': jsonEncode({'SUB · Uno': a, 'SUB · Dos': b}),
          'X-Server-Referers': jsonEncode({'SUB · Dos': episode}),
          'X-Video-Alts': jsonEncode([
            hls,
            page,
            'https://cdn.example/video.mp4',
          ]),
        }
        ..serverChoices = {
          'Latino · Tres': 'https://provider.example/three',
          'Local': 'http://localhost/l',
        }
        ..publicStreams = [
          media(page, web),
          media(hls, manifest)..browserFallbackUrl = page,
          media(mp4),
        ]
        ..downloadAlternatives = [media(page, web)];
      final result = TvPlayback.onlyNative(primary);
      expect(result.url, mp4);
      expect(result.browserFallbackUrl, isNull);
      expect(result.downloadAlternatives, isEmpty);
      expect(result.serverChoices, isEmpty);
      expect(result.publicStreams.map((s) => s.url), [
        hls,
        'https://cdn.example/video.mp4',
      ]);
      expect(
        result.publicStreams.every((s) => s.browserFallbackUrl == null),
        isTrue,
      );
      expect(result.headers, {
        'Referer': episode,
        'X-Primary-Server': 'SUB · Uno',
      });
      expect(TvPlayback.referers(result)['SUB · Dos'], episode);
      expect(TvPlayback.pending(TvPlayback.onlyNative(result)).keys, [
        'SUB · Dos',
        'Latino · Tres',
      ]);
    },
  );

  test(
    'Un proveedor web seguido de uno nativo solo ofrece el segundo',
    () async {
      final initial = media(page, web)
        ..serverChoices = {'Sitio': a, 'Directo': b};
      final tried = <String>[];
      final result = await TvPlayback.select(
        initial,
        (url) async {
          tried.add(url);
          return url == a ? media(page, web) : media(hls, manifest);
        },
        episode: episode,
        active: () => true,
      );
      expect(tried, [a, b]);
      expect(result.url, hls);
      expect(result.type, manifest);
      expect(result.headers?['X-Primary-Server'], 'Directo');
      expect(result.serverChoices, isEmpty);
      expect(result.browserFallbackUrl, isNull);
    },
  );

  test(
    'Solo sitios, referencias cíclicas o una fuente cancelada no inician reproducción',
    () async {
      final initial = media(page, web)
        ..serverChoices = {'Ciclo': episode, 'Otro': a};
      final tried = <String>[];
      await expectLater(
        TvPlayback.select(
          initial,
          (url) async {
            tried.add(url);
            return initial;
          },
          episode: episode,
          active: () => true,
        ),
        throwsA(isA<TvVideoUnavailable>()),
      );
      expect(tried, [a]);
      final cancel = DiscoverCancellation();
      await expectLater(
        cancel.run(
          () => TvPlayback.select(
            initial,
            (url) async {
              cancel.cancel();
              return media(mp4);
            },
            episode: episode,
            active: () => true,
          ),
        ),
        throwsA(isA<DiscoverCancelled>()),
      );
    },
  );

  test(
    'Los enlaces directos ya incluidos no requieren nuevas consultas',
    () async {
      final initial = media(page, web)
        ..publicStreams = [media(page, web), media(mp4), media(hls, manifest)];
      final result = await TvPlayback.select(
        initial,
        (url) async => fail('No se debe consultar la página'),
        episode: episode,
        active: () => true,
      );
      expect(result.url, mp4);
      expect(result.publicStreams.single.url, hls);
    },
  );

  test(
    'El flavor de TV impide abrir el navegador incluso con preferencias antiguas',
    () async {
      expect(isTvEdition, isTrue);
      expect(ExtensionUtils.internalPackage('AnimeX.One'), isTrue);
      expect(ExtensionUtils.internalPackage('animeyt.cc'), isFalse);
      expect(ExtensionUtils.internalPackage('animeflv.at'), isFalse);
      final engines = EpisodeEngines.load('tv.example', episode);
      expect(engines.sessions, EpisodeSessionMode.disabled);
      expect(
        engines.choose(
          direct: false,
          webPage: true,
          segmented: false,
          override: EpisodeEngine.browser,
        ),
        EpisodeEngine.native,
      );
      expect(
        EpisodePlaybackOptions.delivery(media(page, web)),
        EpisodeDelivery.unavailable,
      );
      expect(await ExternalBrowserService.openWeb(page), isFalse);
      final initial = media(page, web);
      EpisodePlaybackOptions.attachAlternatives(initial, [
        {'type': 'mp4', 'url': mp4},
        {'type': 'browser', 'url': page},
      ]);
      expect(initial.publicStreams.single.url, mp4);
    },
    skip: isTvEdition ? false : 'Solo se ejecuta con --flavor tv',
  );
}
