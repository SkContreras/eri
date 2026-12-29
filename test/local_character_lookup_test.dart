import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/character_model_store.dart';
import 'package:jiruhub/data/services/local_character_lookup.dart';

import 'anime_scene_lookup_test.dart' show StubHttpAdapter, failure;

CharacterModelFile _part(String name, String payload) => (
  name: name,
  remote: name,
  bytes: utf8.encode(payload).length,
  digest: sha256.convert(utf8.encode(payload)).toString(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final reference = Platform.environment['ERI_CHARACTER_SAMPLE'];
  final modelDir = Platform.environment['ERI_CHARACTER_MODEL_DIR'];
  test(
    'packaged Linux CPU process recognizes the public reference and exits on cancellation',
    () async {
      final worker = File(
        'build/linux/x64/release/bundle/lib/eri_character',
      ).absolute;
      final store = CharacterModelStore(Directory(modelDir!).absolute);
      final local = LocalCharacterLookup(worker, store);
      addTearDown(local.close);
      expect(worker.existsSync(), isTrue);
      expect(local.installed, isTrue);
      final png = await readSceneImage(reference!);
      final hits = await local.search(png, CancelToken());
      expect(hits.single.character, 'Tedeza Rize');
      expect(hits.single.work, 'Gochuumon wa Usagi Desu Ka?');
      expect(hits.single.uncertain, isFalse);
      expect(await local.search(png, CancelToken()), same(hits));

      final other = LocalCharacterLookup(worker, store);
      addTearDown(other.close);
      final token = CancelToken();
      final done = expectLater(other.search(png, token), failure('cancelled'));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      token.cancel();
      await done;
    },
    skip: !Platform.isLinux || reference == null || modelDir == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  const labels = {
    '0': ['blue_hair', 0],
    '1': ['unknown_artist', 1],
    '2': ['first_person', 4],
    '3': ['second_person', 4],
    '4': ['a_story_of_cats?', 3],
    '5': ['instagram', 3],
    '6': ['another_work', 3],
  };

  test('only one character and a plausible work survive competing labels', () {
    final hits = LocalCharacterLookup.rank(
      labels,
      Float32List.fromList([.99, .99, .96, .78, .97, .99, .32]),
    );
    expect(hits.single.character, 'First Person');
    expect(hits.single.work, 'A Story of Cats?');
    expect(hits.single.uncertain, isFalse);
  });

  test(
    'reject weak, non-finite and invalid predictions without an invented name',
    () {
      expect(
        LocalCharacterLookup.rank(
          labels,
          Float32List.fromList([
            1,
            1,
            .46,
            double.nan,
            .52,
            1,
            double.infinity,
          ]),
        ),
        isEmpty,
      );
      expect(
        LocalCharacterLookup.rank(
          labels,
          Float32List.fromList([.95, .95, 1.5, -.94, .7, .99]),
        ),
        isEmpty,
      );
      final work = LocalCharacterLookup.rank(
        labels,
        Float32List.fromList([.8, 0, .35, .3, .91]),
      );
      expect(work.single.character, isEmpty);
      expect(work.single.work, 'A Story of Cats?');
      expect(work.single.uncertain, isTrue);
      final face = LocalCharacterLookup.rank(
        labels,
        Float32List.fromList([.8, 0, .95, .93, .89, .99, .88]),
      );
      expect(face.single.character, 'First Person');
      expect(face.single.work, isEmpty);
      expect(face.single.uncertain, isTrue);
    },
  );

  group('optional model', () {
    late Directory dir;
    final files = [
      _part('camie.onnx', 'weights'),
      _part('tags.json', 'labels'),
    ];
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('eri-test-model-');
    });
    tearDown(() async => dir.delete(recursive: true));

    test(
      'user initiated anonymous HTTPS install, verification, removal without deleting other files',
      () async {
        final calls = <Uri>[];
        final store = CharacterModelStore(
          dir,
          files: files,
          adapter: StubHttpAdapter((options, body, _) async {
            calls.add(options.uri);
            expect(body, isNull);
            expect(options.method, 'GET');
            expect(options.followRedirects, isFalse);
            expect(
              options.headers.keys.map((k) => k.toLowerCase()),
              isNot(anyOf(contains('cookie'), contains('authorization'))),
            );
            if (calls.length == 1) {
              return ResponseBody.fromString(
                '',
                302,
                headers: {
                  'location': ['https://us.aws.cdn.hf.co/weights'],
                },
              );
            }
            return ResponseBody.fromString(
              calls.length == 2 ? 'weights' : 'labels',
              200,
            );
          }),
        );
        final unrelated = File.fromUri(dir.uri.resolve('keep.txt'))
          ..writeAsStringSync('keep');
        expect(store.installed, isFalse);
        expect(calls, isEmpty);
        var previous = 0;
        await store.install(CancelToken(), (received, total) {
          expect(total, 13);
          expect(received, greaterThanOrEqualTo(previous));
          previous = received;
        });
        expect(previous, 13);
        expect(calls.map((u) => u.host), [
          'huggingface.co',
          'us.aws.cdn.hf.co',
          'huggingface.co',
        ]);
        expect(store.installed, isTrue);
        expect(store.model.readAsStringSync(), 'weights');
        expect(store.labels.readAsStringSync(), 'labels');
        await store.remove();
        expect(store.installed, isFalse);
        expect(dir.listSync().single.path, unrelated.path);
        expect(unrelated.readAsStringSync(), 'keep');
      },
    );

    test(
      'repair downloads only damaged files and skips complete installations',
      () async {
        final calls = <String>[];
        final store = CharacterModelStore(
          dir,
          files: files,
          adapter: StubHttpAdapter((options, body, _) async {
            calls.add(options.uri.pathSegments.last);
            return ResponseBody.fromString('labels', 200);
          }),
        );
        store.model.writeAsStringSync('weights');
        store.labels.writeAsStringSync('badbad');
        await store.install(CancelToken(), (_, _) {});
        expect(store.installed, isTrue);
        expect(store.labels.readAsStringSync(), 'labels');
        await store.install(CancelToken(), (_, _) {});
        expect(calls, ['tags.json']);
      },
    );

    for (final bad in ['labeLs', 'short', 'too long']) {
      test(
        'corruption or wrong length ($bad) cannot overwrite existing files',
        () async {
          final store = CharacterModelStore(
            dir,
            files: files,
            adapter: StubHttpAdapter(
              (options, body, _) async => ResponseBody.fromString(
                options.uri.path.endsWith('onnx') ? 'weights' : bad,
                200,
              ),
            ),
          );
          store.model.writeAsStringSync('oldpair');
          store.labels.writeAsStringSync('oldold');
          await expectLater(
            store.install(CancelToken(), (_, _) {}),
            failure('modelIntegrity'),
          );
          expect(store.model.readAsStringSync(), 'oldpair');
          expect(store.labels.readAsStringSync(), 'oldold');
          expect(dir.listSync().length, 2);
        },
      );
    }

    test('do not follow an unrelated or non-TLS destination', () async {
      for (final target in [
        'https://cdn.hf.co.other.test/data',
        'http://hf.co/data',
        'https://a:h@huggingface.co/data',
        'file:///tmp/data',
      ]) {
        var calls = 0;
        final store = CharacterModelStore(
          dir,
          files: files,
          adapter: StubHttpAdapter((options, body, _) async {
            calls++;
            return ResponseBody.fromString(
              '',
              307,
              headers: {
                'location': [target],
              },
            );
          }),
        );
        await expectLater(
          store.install(CancelToken(), (_, _) {}),
          failure('modelDownload'),
        );
        expect(calls, 1);
        expect(dir.listSync(), isEmpty);
      }
    });

    test(
      'download cancellation removes staging files and blocks the second request',
      () async {
        final token = CancelToken();
        var calls = 0;
        final store = CharacterModelStore(
          dir,
          files: files,
          adapter: StubHttpAdapter((options, body, _) async {
            calls++;
            return ResponseBody.fromString('weights', 200);
          }),
        );
        await expectLater(
          store.install(token, (received, _) {
            if (received > 0) token.cancel();
          }),
          failure('cancelled'),
        );
        expect(calls, 1);
        expect(dir.listSync(), isEmpty);
      },
    );

    test('missing or damaged worker is a local error, not an upload', () async {
      final store = CharacterModelStore(
        dir,
        files: files,
        adapter: StubHttpAdapter(
          (_, _, _) async => fail('unexpected model request'),
        ),
      );
      final local = LocalCharacterLookup(
        File('${dir.path}/missing-worker'),
        store,
      );
      addTearDown(local.close);
      final png = Uint8List.fromList([1]);
      await expectLater(
        local.search(png, CancelToken()),
        failure('modelIntegrity'),
      );
      store.model.writeAsStringSync('weights');
      store.labels.writeAsStringSync('labels');
      await expectLater(
        local.search(png, CancelToken()),
        failure('localUnavailable'),
      );
    });
  });
}
