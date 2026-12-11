import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/data/services/episode_download_source.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/models/extension.dart';

ExtensionBangumiWatch direct(
  String address, {
  Map<String, String>? headers,
  String? audio,
  List<ExtensionBangumiWatchSubtitle>? subtitles,
  bool? allowed,
}) => ExtensionBangumiWatch(
  type: ExtensionWatchBangumiType.mp4,
  url: address,
  headers: headers,
  audioTrack: audio,
  subtitles: subtitles,
  downloadAllowed: allowed,
);

Stream<ExtensionBangumiWatch> candidates(
  ExtensionBangumiWatch initial, {
  Future<Object?> Function(String)? provider,
  Future<ExtensionBangumiWatch?> Function(String)? public,
  DownloadToken? token,
  bool Function()? allowed,
  int maxServers = 8,
  Duration budget = const Duration(seconds: 30),
}) => episodeDownloadSources(
  initial,
  resolveEpisode: provider ?? (_) async => null,
  resolvePublic: public ?? (_) async => null,
  token: token ?? DownloadToken(),
  allowed: allowed ?? () => true,
  maxServers: maxServers,
  resolutionBudget: budget,
);

Future<void> until(bool Function() condition) async {
  final deadline = Stopwatch()..start();
  while (!condition()) {
    if (deadline.elapsed > const Duration(seconds: 10)) {
      fail('Download did not settle');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test(
    'current media and advertised renditions precede lazy server resolution',
    () async {
      final calls = <String>[];
      final initial =
          direct(
              'https://cdn.example/current.mp4',
              headers: {
                'X-Servers': jsonEncode({
                  'backup': 'https://player.example/backup',
                }),
              },
            )
            ..downloadAlternatives = [
              direct('https://cdn.example/alternative.mp4'),
            ]
            ..publicStreams = [direct('https://cdn.example/public.mp4')];
      final iterator = StreamIterator(
        candidates(
          initial,
          provider: (address) async {
            calls.add(address);
            return direct('https://cdn.example/backup.mp4');
          },
        ),
      );
      addTearDown(iterator.cancel);
      for (final path in ['current', 'alternative', 'public']) {
        expect(await iterator.moveNext(), isTrue);
        expect(iterator.current.url, 'https://cdn.example/$path.mp4');
        expect(calls, isEmpty);
      }
      expect(await iterator.moveNext(), isTrue);
      expect(iterator.current.url, 'https://cdn.example/backup.mp4');
      expect(calls, ['https://player.example/backup']);
    },
  );

  test(
    'failed first server falls through to the next with its own referer',
    () async {
      final calls = <String>[];
      final initial = ExtensionBangumiWatch(
        type: ExtensionWatchBangumiType.hls,
        url: 'error://no-playable-server',
        headers: {
          'X-Servers': jsonEncode({
            'second': 'https://player.example/2',
            'first': 'https://player.example/1',
          }),
          'X-Primary-Server': 'first',
          'X-Server-Referers': jsonEncode({
            'first': 'https://provider.example/first',
            'second': 'https://provider.example/second',
          }),
        },
      );
      final iterator = StreamIterator(
        candidates(
          initial,
          provider: (address) async {
            calls.add(address);
            if (address.endsWith('/1')) throw StateError('server unavailable');
            return direct('https://cdn.example/working.mp4');
          },
          public: (address) async {
            calls.add('public:$address');
            return null;
          },
        ),
      );
      addTearDown(iterator.cancel);
      expect(await iterator.moveNext(), isTrue);
      expect(iterator.current.url, 'https://cdn.example/working.mp4');
      expect(
        iterator.current.headers?['Referer'],
        'https://provider.example/second',
      );
      expect(calls, [
        'https://player.example/1',
        'public:https://player.example/1',
        'https://player.example/2',
      ]);
    },
  );

  test(
    'browser extraction preserves tracks without copying source credentials to CDN',
    () async {
      final sub = ExtensionBangumiWatchSubtitle(
        title: 'Español',
        language: 'es',
        url: 'https://tracks.example/episode.vtt',
      );
      final initial = ExtensionBangumiWatch(
        type: ExtensionWatchBangumiType.browser,
        url: 'https://provider.example/episode',
        audioTrack: 'https://tracks.example/audio.m4a',
        subtitles: [sub],
        headers: {
          'Cookie': 'source-secret',
          'Authorization': 'Bearer secret',
          'User-Agent': 'Fixture',
          'Referer': 'https://provider.example/detail',
        },
      );
      final rows = await candidates(
        initial,
        public: (_) async => direct(
          'https://cdn.example/video.mp4',
          headers: {'Referer': 'https://player.example/'},
        ),
      ).take(1).toList();
      final result = rows.single;
      expect(result.audioTrack, initial.audioTrack);
      expect(result.subtitles, [sub]);
      expect(result.headers, {
        'User-Agent': 'Fixture',
        'Referer': 'https://player.example/',
      });
      expect(initial.headers?['Cookie'], 'source-secret');
    },
  );

  test('deduplication retains distinct headers, audio and subtitles', () async {
    const address = 'https://cdn.example/video.mp4';
    final initial =
        direct(address, headers: {'Referer': 'https://player.example/one'})
          ..downloadAlternatives = [
            direct(address, headers: {'referer': 'https://player.example/one'}),
            direct(address, headers: {'Referer': 'https://player.example/two'}),
            direct(address, audio: 'https://cdn.example/audio.m4a'),
            direct(
              address,
              subtitles: [
                ExtensionBangumiWatchSubtitle(
                  title: 'Español',
                  url: 'https://cdn.example/sub.vtt',
                ),
              ],
            ),
          ];
    final rows = await candidates(initial).toList();
    expect(rows.length, 4);
    expect(rows[1].headers?['Referer'], 'https://player.example/two');
    expect(rows[2].audioTrack, 'https://cdn.example/audio.m4a');
    expect(rows[3].subtitles!.single.url, 'https://cdn.example/sub.vtt');
  });

  test(
    'negative primary does not expand its pages but keeps explicit alternatives',
    () async {
      var calls = 0;
      final initial =
          ExtensionBangumiWatch(
              type: ExtensionWatchBangumiType.browser,
              url: 'https://provider.example/blocked',
              downloadAllowed: false,
              headers: {
                'X-Servers': jsonEncode({
                  'blocked': 'https://player.example/blocked',
                }),
              },
            )
            ..downloadAlternatives = [
              direct('https://cdn.example/allowed.mp4', allowed: true),
              direct('https://cdn.example/denied.mp4', allowed: false),
            ];
      final rows = await candidates(
        initial,
        provider: (_) async {
          calls++;
          return null;
        },
        public: (_) async {
          calls++;
          return null;
        },
      ).toList();
      expect(rows.map((row) => row.url), ['https://cdn.example/allowed.mp4']);
      expect(calls, 0);
    },
  );

  for (final refusal in [null, false]) {
    test(
      'provider $refusal refuses a server without public extraction',
      () async {
        var publicCalls = 0;
        final initial = ExtensionBangumiWatch(
          type: ExtensionWatchBangumiType.hls,
          url: 'error://no-playable-server',
          headers: {
            'X-Servers': jsonEncode({
              'server': 'https://player.example/episode',
            }),
          },
        );
        final rows = await candidates(
          initial,
          provider: (_) async => refusal,
          public: (_) async {
            publicCalls++;
            return direct('https://cdn.example/forbidden.mp4');
          },
        ).toList();
        expect(rows, isEmpty);
        expect(publicCalls, 0);
      },
    );
  }

  test(
    'direct alternative URLs keep tracks and omit credentials on another origin',
    () async {
      final initial = direct(
        'https://cdn.example/first.mp4',
        audio: 'https://cdn.example/audio.m4a',
        subtitles: [
          ExtensionBangumiWatchSubtitle(
            title: 'Español',
            url: 'https://cdn.example/sub.vtt',
          ),
        ],
        headers: {
          'Cookie': 'secret',
          'Authorization': 'Bearer secret',
          'Referer': 'https://player.example/embed/1?session=secret#position',
          'Origin': 'https://provider.example/detail?session=secret',
          'X-Netu-Alts': jsonEncode([
            'https://cdn.example/first.mp4',
            'https://other.example/second.mp4',
            'file:///tmp/invalid',
          ]),
        },
      );
      final rows = await candidates(initial).toList();
      expect(rows.length, 2);
      expect(rows.first.headers?['Cookie'], 'secret');
      expect(rows.last.headers!.containsKey('Cookie'), isFalse);
      expect(rows.last.headers!.containsKey('Authorization'), isFalse);
      expect(rows.last.headers?['Referer'], 'https://player.example/');
      expect(rows.last.headers?['Origin'], 'https://provider.example');
      expect(rows.last.audioTrack, initial.audioTrack);
      expect(rows.last.subtitles, initial.subtitles);
    },
  );

  test(
    'cancellation stops expansion before contacting another server',
    () async {
      final token = DownloadToken();
      var calls = 0;
      final initial = direct(
        'https://cdn.example/current.mp4',
        headers: {
          'X-Servers': jsonEncode({'server': 'https://player.example/episode'}),
        },
      );
      final iterator = StreamIterator(
        candidates(
          initial,
          token: token,
          provider: (_) async {
            calls++;
            return null;
          },
        ),
      );
      addTearDown(iterator.cancel);
      expect(await iterator.moveNext(), isTrue);
      token.cancel();
      await expectLater(
        iterator.moveNext(),
        throwsA(
          isA<DownloadFailure>().having(
            (failure) => failure.code,
            'code',
            'cancelled',
          ),
        ),
      );
      expect(calls, 0);
    },
  );

  test(
    'time spent transferring a yielded candidate does not exhaust resolution budget',
    () async {
      var calls = 0;
      final initial = direct(
        'https://cdn.example/current.mp4',
        headers: {
          'X-Servers': jsonEncode({'server': 'https://player.example/episode'}),
        },
      );
      final iterator = StreamIterator(
        candidates(
          initial,
          budget: const Duration(milliseconds: 5),
          provider: (_) async {
            calls++;
            return direct('https://cdn.example/backup.mp4');
          },
        ),
      );
      addTearDown(iterator.cancel);
      expect(await iterator.moveNext(), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await iterator.moveNext(), isTrue);
      expect(calls, 1);
    },
  );

  test('server count and resolution budget bound lookup work', () async {
    final initial = ExtensionBangumiWatch(
      type: ExtensionWatchBangumiType.hls,
      url: 'error://no-playable-server',
      headers: {
        'X-Servers': jsonEncode({
          for (var i = 0; i < 20; i++) '$i': 'https://player.example/$i',
        }),
      },
    );
    var calls = 0;
    await candidates(
      initial,
      maxServers: 2,
      provider: (_) async {
        calls++;
        return null;
      },
    ).toList();
    expect(calls, 2);
    calls = 0;
    await candidates(
      initial,
      budget: const Duration(milliseconds: 5),
      provider: (_) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return null;
      },
    ).toList();
    expect(calls, 1);
  });

  for (final browser in [false, true]) {
    test(
      browser
          ? 'browser candidate resolves and completes an HTTP download'
          : 'failed media transfer resolves a backup server and completes',
      () async {
        final folder = await Directory.systemTemp.createTemp(
          'download-source-',
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final base = Uri.parse('http://127.0.0.1:${server.port}/');
        List<int> box(String name, List<int> bytes) => [
          0,
          0,
          0,
          bytes.length + 8,
          ...ascii.encode(name),
          ...bytes,
        ];
        final mp4 = [
          ...box('ftyp', ascii.encode('isom0000')),
          ...box('moov', [1, 2, 3, 4]),
          ...box('mdat', [1, 2, 3, 4]),
        ];
        final hits = <String>[];
        server.listen((request) async {
          hits.add(request.uri.path);
          if (request.uri.path == '/working.mp4') {
            request.response.headers.contentType = ContentType('video', 'mp4');
            request.response.add(mp4);
          } else {
            request.response.headers.contentType = ContentType.html;
            request.response.write('<html>expired media</html>');
          }
          await request.response.close();
        });
        addTearDown(() async {
          await server.close(force: true);
          await folder.delete(recursive: true);
        });
        final initial = browser
            ? ExtensionBangumiWatch(
                type: ExtensionWatchBangumiType.browser,
                url: 'https://provider.example/episode',
              )
            : direct(
                base.resolve('expired.mp4').toString(),
                headers: {
                  'X-Servers': jsonEncode({
                    'backup': 'https://player.example/backup',
                  }),
                },
              );
        var resolutions = 0;
        final manager = EpisodeDownloadManager(
          directory: () => folder,
          transport: EpisodeDownloadTransport(allowLoopbackForTests: true),
          resolver: (_, token) async* {
            await for (final source in candidates(
              initial,
              token: token,
              provider: (_) async {
                resolutions++;
                expect(hits, ['/expired.mp4']);
                return direct(base.resolve('working.mp4').toString());
              },
              public: (_) async {
                resolutions++;
                return browser
                    ? direct(base.resolve('working.mp4').toString())
                    : null;
              },
            )) {
              yield* Stream.fromIterable(episodeDownloadMedia(source));
            }
          },
        );
        final request = EpisodeDownloadRequest(
          identity: ['source-flow', browser],
          title: 'Fixture',
          group: 'Season 1',
          episode: '1',
          candidates: const [],
        );
        await manager.enqueue(request);
        await until(
          () => manager.entryFor(request.id)?.state == DownloadState.completed,
        );
        expect(resolutions, 1);
        expect(
          hits,
          browser ? ['/working.mp4'] : ['/expired.mp4', '/working.mp4'],
        );
        final local = await manager.open(request.id);
        expect(await local!.file.readAsBytes(), mp4);
        manager.close(request.id);
        manager.dispose();
      },
    );
  }

  for (final missingTrack in ['audio', 'subtitle']) {
    for (final backupKind in ['server', 'alternative']) {
      test(
        'failed $missingTrack does not contaminate a complete $backupKind backup',
        () async {
          final folder = await Directory.systemTemp.createTemp(
            'download-track-fallback-',
          );
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final base = Uri.parse('http://127.0.0.1:${server.port}/');
          List<int> box(String name, List<int> bytes) => [
            0,
            0,
            0,
            bytes.length + 8,
            ...ascii.encode(name),
            ...bytes,
          ];
          final mp4 = [
            ...box('ftyp', ascii.encode('isom0000')),
            ...box('moov', [1, 2, 3, 4]),
            ...box('mdat', [1, 2, 3, 4]),
          ];
          final hits = <String>[];
          server.listen((request) async {
            hits.add(request.uri.path);
            if (const {
              '/primary.mp4',
              '/backup.mp4',
            }.contains(request.uri.path)) {
              request.response.headers.contentType = ContentType(
                'video',
                'mp4',
              );
              request.response.add(mp4);
            } else {
              request.response.statusCode = HttpStatus.notFound;
            }
            await request.response.close();
          });
          addTearDown(() async {
            await server.close(force: true);
            await folder.delete(recursive: true);
          });
          final backup = direct(
            base.resolve('backup.mp4').toString(),
            subtitles: const [],
          );
          final initial = direct(
            base.resolve('primary.mp4').toString(),
            audio: missingTrack == 'audio'
                ? base.resolve('missing.m4a').toString()
                : null,
            subtitles: missingTrack == 'subtitle'
                ? [
                    ExtensionBangumiWatchSubtitle(
                      title: 'Español',
                      url: base.resolve('missing.vtt').toString(),
                    ),
                  ]
                : const [],
            headers: backupKind == 'server'
                ? {
                    'X-Servers': jsonEncode({
                      'backup': 'https://player.example/backup',
                    }),
                  }
                : null,
          );
          if (backupKind == 'alternative') {
            initial.downloadAlternatives = [backup];
          }
          var resolutions = 0;
          final manager = EpisodeDownloadManager(
            directory: () => folder,
            transport: EpisodeDownloadTransport(allowLoopbackForTests: true),
            resolver: (_, token) async* {
              await for (final source in candidates(
                initial,
                token: token,
                provider: (_) async {
                  resolutions++;
                  return backup;
                },
              )) {
                yield* Stream.fromIterable(episodeDownloadMedia(source));
              }
            },
          );
          final request = EpisodeDownloadRequest(
            identity: ['track-fallback', missingTrack, backupKind],
            title: 'Fixture',
            group: 'Season 1',
            episode: '1',
            candidates: const [],
          );
          await manager.enqueue(request);
          await until(
            () =>
                manager.entryFor(request.id)?.state == DownloadState.completed,
          );
          expect(resolutions, backupKind == 'server' ? 1 : 0);
          expect(hits, [
            '/primary.mp4',
            missingTrack == 'audio' ? '/missing.m4a' : '/missing.vtt',
            '/backup.mp4',
          ]);
          final local = await manager.open(request.id);
          expect(local, isNotNull);
          expect(local!.audio, isNull);
          expect(local.subtitles, isEmpty);
          expect(await local.file.readAsBytes(), mp4);
          manager.close(request.id);
          manager.dispose();
        },
      );
    }
  }
}
