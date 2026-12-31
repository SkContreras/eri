import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/services/user_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/reader/reader_library.dart';
import 'package:jiruhub/services/reader/offline_reader.dart';
import 'package:jiruhub/services/reader/reading_tracker.dart';

void main() {
  late Directory root;
  late ReaderLibrary library;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('eri-test-');
    library = ReaderLibrary(root);
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });
  for (final ext in ['cbz', 'cbr']) {
    test('$ext natural order, reopen and deduplicate', () async {
      final path = 'test/fixtures/reader/test.$ext';
      await library.importBook(path);
      final book = (await library.list()).single;
      expect(book.pages, 3);
      final offline = OfflineReader([book]);
      final content = await offline.watch(book.id) as ExtensionMangaWatch;
      expect(content.urls.length, 3);
      expect(
        File(content.urls.first).readAsBytesSync(),
        isNot(File(content.urls.last).readAsBytesSync()),
      );
      await book.bookmark.writeAsString('2');
      expect(await (await library.list()).single.position(), 2);
      await expectLater(library.importBook(path), throwsFormatException);
      expect(await root.list().length, 1);
    });
  }
  test('both Eri repository readers accept the sample packages', () async {
    const base = 'https://example.org/demo';
    final json = await File('examples/reader/index.json').readAsString();
    final repo = ExtensionRepository.parse(json, base);
    final user = await UserRepository.load(base, read: (_) async => json);
    expect(user.entries.map((e) => e.type), [
      ExtensionType.manga,
      ExtensionType.fikushon,
    ]);
    for (final row in repo.entries) {
      final package = row['package'] as String;
      expect(row['url'], '$base/extensions/$package.js');
      final script = ExtensionRepository.verifiedScript(
        package: package,
        version: row['version'] as String,
        digest: row['sha256'] as String,
        bytes: await File(
          'examples/reader/extensions/$package.js',
        ).readAsBytes(),
        adult: false,
      );
      expect(ExtensionUtils.parseExtension(script).type.name, row['type']);
    }
  });
  test('cancelled comic never becomes visible and can be retried', () async {
    await library.importBook('test/fixtures/reader/test.cbz');
    final bytes = await (await library.list()).single.folderPage.readAsBytes();
    final remote = ReaderLibrary(root, readPage: (_) => Stream.value(bytes));
    final transfer = ChapterTransfer();
    Future<void> save(ChapterTransfer? control) => remote.download(
      series: 'web',
      chapter: 'one',
      title: 'Comic',
      name: 'One',
      number: 1,
      transfer: control,
      progress: (n, _) => control?.cancel(),
      data: ExtensionMangaWatch(
        urls: ['https://example.org/1.png', 'https://example.org/2.png'],
      ),
    );
    await expectLater(save(transfer), throwsFormatException);
    expect(await root.list().length, 1);
    await save(null);
    expect(
      (await library.list()).firstWhere((book) => book.series == 'web').pages,
      2,
    );
  });
  test(
    'page order',
    () => expect(['10', '2', '1']..sort(pageOrder), ['1', '2', '10']),
  );
  test('epub spine and inert plain text', () async {
    await library.importBook('test/fixtures/reader/test.epub');
    final data =
        await (await library.list()).single.read() as ExtensionFikushonWatch;
    expect(data.content, ['Primero', 'Después']);
  });
  test('TXT remains readable after deleting original', () async {
    final file = await File(
      '${root.path}/sample.txt',
    ).writeAsString('Hola\n\nAdiós');
    await library.importBook(file.path);
    await file.delete();
    expect(
      (await (await library.list()).single.read() as ExtensionFikushonWatch)
          .content,
      ['Hola', 'Adiós'],
    );
  });
  test(
    'invalid source, opt out and local paths leave no partial downloads',
    () async {
      for (final data in [
        null,
        ExtensionMangaWatch(urls: ['file:///tmp/read']),
        ExtensionMangaWatch(urls: ['http://127.0.0.1/private']),
      ]) {
        await expectLater(
          library.download(
            series: 'x',
            chapter: '../',
            title: 'name',
            name: 'cap',
            number: null,
            data: data,
          ),
          throwsFormatException,
        );
        expect(await root.list().length, 0);
      }
    },
  );
  test('web novel offline without original extension', () async {
    await library.download(
      series: 'series',
      chapter: 'a',
      title: 'Test',
      name: 'One',
      number: 1,
      data: ExtensionFikushonWatch(content: ['Offline'], title: 'One'),
    );
    final book = (await library.list()).single;
    expect(
      (await OfflineReader([book]).watch(book.id) as ExtensionFikushonWatch)
          .content,
      ['Offline'],
    );
  });
  test('no guesses for special chapters', () {
    expect(chapterNumber(ExtensionEpisode(name: 'Capítulo 16', url: 'a')), 16);
    expect(
      chapterNumber(ExtensionEpisode(name: 'Chapter 7.5', url: 'b')),
      isNull,
    );
  });
  for (final service in [ReadingService.mal, ReadingService.kitsu]) {
    test('${service.label} reads before writing and never rewinds', () async {
      final dio = Dio();
      var writes = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            expect(r.headers['Authorization'], 'Bearer fixture');
            expect(r.followRedirects, isFalse);
            final mal = service == ReadingService.mal;
            expect(r.uri.host, mal ? 'api.myanimelist.net' : 'kitsu.app');
            final update = mal
                ? r.method == 'PUT'
                : (r.data['query'] as String).startsWith('mutation');
            if (update) {
              writes++;
              expect(
                mal ? r.data['num_chapters_read'] : r.data['variables']['n'],
                9,
              );
            }
            h.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: r,
                statusCode: 200,
                data: mal
                    ? (update
                          ? {'num_chapters_read': 9}
                          : {
                              'my_list_status': {'num_chapters_read': 5},
                            })
                    : {
                        'data': update
                            ? {
                                'libraryEntry': {
                                  'update': {
                                    'libraryEntry': {'progress': 9},
                                  },
                                },
                              }
                            : {
                                'findMangaById': {
                                  'myLibraryEntry': {'id': '33', 'progress': 5},
                                },
                              },
                      },
              ),
            );
          },
        ),
      );
      final tracker = ReadingTracker(dio);
      expect(await tracker.sync(service, 1, 3, token: 'fixture'), 5);
      expect(await tracker.sync(service, 1, 9, token: 'fixture'), 9);
      expect(writes, 1);
      tracker.close();
    });
  }
}
