import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_progress.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:jiruhub/store/dialogs.dart';
import 'package:jiruhub/store/library.dart';
import 'package:jiruhub/store/media_files.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Identificación de fuentes sin red', () {
    test('Solo acepta una ficha o el original exacto de cada corto', () {
      expect(OpenAnimation.values.length, 3);
      for (final film in OpenAnimation.values) {
        expect(matchSource(film.page), film);
        expect(matchSource(' ${film.media} '), film);
        expect(matchSource(film.page.replaceFirst('https://', '')), film);
        expect(
          matchSource(
            film.page.replaceFirst(':${film.filename}', '%3A${film.filename}'),
          ),
          film,
        );
        expect(film.sha256, matches(RegExp(r'^[a-f0-9]{64}$')));
        expect(film.bytes, inInclusiveRange(1, 80 * 1024 * 1024));
        expect(film.credits, isNotEmpty);
        expect(
          film.licenseUrl,
          startsWith('https://creativecommons.org/licenses/'),
        );
      }
    });
    test(
      'No habilita sitios, credenciales, scripts, proxies ni otras obras',
      () {
        const film = OpenAnimation.llamaDrama;
        for (final value in [
          'https://example.org/extension.js',
          'javascript:alert(0)',
          'http://localhost:8080',
          'https://commons.wikimedia.org/wiki/File:Other.webm',
          'https://commons.wikimedia.org/wiki/File:%FF',
          film.page.replaceFirst('https:', 'http:'),
          film.page.replaceFirst('https://', 'https://user@'),
          film.page.replaceFirst('.org', '.org:8443'),
          film.page.replaceFirst('.org', '.org.ejemplo.com'),
          film.page.replaceFirst('wiki/', 'wiki%2F'),
          '${film.page}?url=other',
          '${film.media}.js',
          '${film.media}/extra',
          film.media.toString().replaceFirst('/d/d0/', '/a/ab/'),
          'x' * 513,
        ]) {
          expect(matchSource(value), isNull, reason: value);
        }
      },
    );
  });

  test('Windows solo admite archivos de vídeo con ruta de unidad', () {
    final windows = p.Context(style: p.Style.windows);
    for (final value in [
      r'\\red\recurso\video.mp4',
      r'\\?\C:\ruta\video.mp4',
      r'//red/recurso/video.mp4',
      r'C:local.mp4',
      r'C:\video.mp4:otro.mp4',
      r'..\relativo.mp4',
      'https://example.org/video.mp4',
      'file:///C:/video.mp4',
      r'C:\lista.m3u8',
      r'C:\video.mp4.exe',
      'C:\\pruebas\\x\u0000.mp4',
    ]) {
      expect(
        LibraryVideo.local(value, context: windows),
        isNull,
        reason: value,
      );
    }
    expect(
      LibraryVideo.local(
        r'C:\Vídeos\uno\..\Mi vídeo.MP4',
        context: windows,
      )?.path,
      r'C:\Vídeos\Mi vídeo.MP4',
    );
  });

  group('Biblioteca', () {
    final a = LibraryVideo.open(OpenAnimation.llamaDrama);
    final b = LibraryVideo.open(OpenAnimation.llamigos);
    final local = LibraryVideo.local(p.absolute('Una película.mkv'))!;
    const first = EpisodeProgress(12, 85, savedAt: 1000);
    const second = EpisodeProgress(31, 120, savedAt: 2000);
    test(
      'Restaura cambios concurrentes, orden, progreso y favoritos sin duplicar',
      () async {
        String? saved;
        final library = StoreLibrary((json) async => saved = json);
        await Future.wait([
          library.add([a, b, local]),
          library.toggleFavorite(a.id),
          library.setProgress(a.id, first),
          library.setProgress(local.id, second),
          library.setProgress(
            b.id,
            const EpisodeProgress(75, 75, completed: true),
          ),
          library.add([local, a]),
        ]);
        expect(saved, isNot(contains('https://')));
        final reopened = StoreLibrary(
          (value) async => saved = value,
          data: saved,
        );
        expect(reopened.items, hasLength(3));
        expect(reopened.byId(a.id)!.favorite, isTrue);
        expect(reopened.byId(local.id)!.path, local.path);
        expect(reopened.resume.map((e) => e.id), [local.id, a.id]);
        expect(reopened.resume.last.progress!.fraction, closeTo(12 / 85, .001));
        await reopened.setProgress(local.id, null);
        await reopened.remove(a.id);
        await reopened.setProgress(a.id, second);
        expect(reopened.resume, isEmpty);
        expect(reopened.items, hasLength(2));
        await reopened.clear();
        expect(saved, isNull);
        expect(reopened.items, isEmpty);
      },
    );
    test('Un fallo de escritura no modifica ni bloquea el perfil', () async {
      var fail = true;
      final library = StoreLibrary((value) async {
        if (fail) throw const FileSystemException('Disk full');
      });
      await expectLater(library.add([a]), throwsA(isA<FileSystemException>()));
      expect(library.items, isEmpty);
      fail = false;
      await library.add([b]);
      await library.flushed;
      expect(library.items.single, b);
    });
    test(
      'Un perfil corrupto o con una URL no se ejecuta ni se sobrescribe',
      () {
        for (final data in [
          '{',
          '{}',
          '[{"path":"https://example.org/archivo.mp4"}]',
          '[{"film":"otro"}]',
          '[{"path":"otro","film":"llamaDrama"}]',
        ]) {
          expect(
            () => StoreLibrary((_) async => fail('write'), data: data),
            throwsFormatException,
          );
        }
      },
    );
  });

  group('Vídeos locales y copias verificadas', () {
    late Directory folder;
    late File target;
    final video = [0, 0, 0, 20, ...ascii.encode('ftypisom')];
    setUp(() async {
      folder = await Directory.systemTemp.createTemp('sameeri-store-');
      target = File(p.join(folder.path, 'test.mp4'));
    });
    tearDown(() => folder.delete(recursive: true));
    test(
      'Comprueba la cabecera cada vez y no borra los archivos del usuario',
      () async {
        final files = StoreFiles(folder);
        final item = LibraryVideo.local(target.path)!;
        expect(await files.playable(item), isNull);
        await target.writeAsBytes(video);
        expect((await files.playable(item))?.path, target.path);
        await target.writeAsString('#EXTM3U\nhttps://example.org/movie.mp4');
        expect(await files.playable(item), isNull);
        await target.writeAsBytes([1, 2]);
        expect(await files.playable(item), isNull);
        const film = OpenAnimation.llamigos;
        final cached = File(p.join(folder.path, film.filename));
        await cached.writeAsBytes([
          0x1a,
          0x45,
          0xdf,
          0xa3,
          ...List.filled(8, 0),
        ]);
        expect(await isLocalVideo(cached), isTrue);
        expect(await files.playable(LibraryVideo.open(film)), isNull);
        await files.clearCopies();
        expect(cached.existsSync(), isFalse);
        expect(await target.readAsBytes(), [1, 2]);
      },
    );
    test(
      'Verifica la cantidad y el SHA-256 antes de publicar un vídeo',
      () async {
        final received = <int>[];
        await saveVerifiedMovie(
          Stream.fromIterable([video.take(4).toList(), video.skip(4).toList()]),
          target,
          bytes: video.length,
          digest: sha256.convert(video).toString(),
          onProgress: received.add,
          cancelled: () => false,
        );
        expect(received, [4, video.length]);
        expect(await target.readAsBytes(), video);
        expect(File('${target.path}.part').existsSync(), isFalse);
      },
    );
    for (final reason in [
      'truncado',
      'demasiado grande',
      'alterado',
      'cancelado',
      'sin red',
    ]) {
      test(
        'Descarta un vídeo $reason sin sustituir una copia anterior',
        () async {
          await target.writeAsString('previous');
          bool cancelled = false;
          Stream<List<int>> data() async* {
            if (reason == 'truncado') {
              yield [0];
              return;
            }
            yield reason == 'alterado' ? List.filled(video.length, 0) : video;
            if (reason == 'demasiado grande') yield [1];
            if (reason == 'sin red') throw const SocketException('Offline');
          }

          await expectLater(
            saveVerifiedMovie(
              data(),
              target,
              bytes: video.length,
              digest: sha256.convert(video).toString(),
              onProgress: (_) => cancelled = reason == 'cancelado',
              cancelled: () => cancelled,
            ),
            throwsA(
              anyOf(
                isA<FormatException>(),
                isA<HttpException>(),
                isA<SocketException>(),
              ),
            ),
          );
          expect(await target.readAsString(), 'previous');
          expect(File('${target.path}.part').existsSync(), isFalse);
        },
      );
    }
  });
}
