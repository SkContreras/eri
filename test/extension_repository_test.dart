import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/extension_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const base = ExtensionRepository.official;
  test(
    'official index pins the deployed URL, package, version and original bytes',
    () async {
      final raw = await File('index.json').readAsString();
      final repository = ExtensionRepository.parse(raw, base);
      expect(repository.entries, isNotEmpty);
      expect(repository.officialIndex, isTrue);
      expect(
        ExtensionRepository.parse(raw, 'https://mirror.example').officialIndex,
        isFalse,
      );
      expect(
        ExtensionRepository.parse(raw, '$base-fork').officialIndex,
        isFalse,
      );
      for (final row in repository.entries) {
        final package = row['package'] as String;
        final file = 'extensions/$package.js';
        final bytes = await File(file).readAsBytes();
        final bundled = await rootBundle.load(file);
        expect(
          bundled.buffer.asUint8List(
            bundled.offsetInBytes,
            bundled.lengthInBytes,
          ),
          bytes,
        );
        String verify(List<int> code, {String? target}) =>
            ExtensionRepository.verifiedScript(
              package: target ?? package,
              version: row['version'] as String,
              bytes: code,
              digest: row['sha256'] as String,
              adult: row['nsfw'].toString() == 'true',
            );
        expect(verify(bytes), utf8.decode(bytes));
        expect(() => verify([...bytes, 32]), throwsFormatException);
        expect(() => verify(bytes, target: 'other'), throwsFormatException);
      }
      final row = repository.entries.first;
      for (final bad in [
        {...row}..remove('sha256'),
        {...row, 'sha256': '123'},
        {...row, 'url': '$base/foo.js'},
      ]) {
        expect(
          () => ExtensionRepository.parse(jsonEncode([bad]), base),
          throwsFormatException,
        );
      }
      expect(
        ExtensionRepository.parse(
          '[{"package":"custom"}]',
          'https://example.invalid',
        ).entries,
        hasLength(1),
      );
    },
  );
  test(
    'raw URL imports verify official bytes and reject altered downloads',
    () async {
      final repo = await ExtensionRepository.fromAssets();
      final row = repo.entries.first;
      final url = row['url'] as String;
      final script = await ExtensionRepository.readScript(row);
      final index = jsonEncode(repo.entries);
      var data = utf8.encode(script);
      final client = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.path.endsWith('index.json')) {
                handler.resolve(
                  Response<String>(requestOptions: options, data: index),
                );
              } else {
                handler.resolve(
                  Response<List<int>>(requestOptions: options, data: data),
                );
              }
            },
          ),
        );
      addTearDown(() => client.close(force: true));
      expect(await ExtensionRepository.importUrl(client, url), script);
      data = utf8.encode('$script ');
      await expectLater(
        ExtensionRepository.importUrl(client, url),
        throwsFormatException,
      );
      await expectLater(
        ExtensionRepository.importUrl(client, '$base/extensions/unknown.js'),
        throwsFormatException,
      );
      final installer = await File('install.sh').readAsString();
      final packages = RegExp(
        r'^active_extensions=\(([^)]+)\)',
        multiLine: true,
      ).firstMatch(installer)!.group(1)!.split(' ');
      expect(packages, unorderedEquals(repo.entries.map((e) => e['package'])));
    },
  );

  test(
    'an old official index uses only checked-in assets, cancellation never falls back',
    () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) => h.resolve(
              Response<String>(
                requestOptions: o,
                statusCode: 200,
                data: '[{"package":"stale"}]',
              ),
            ),
          ),
        );
      addTearDown(() => dio.close(force: true));
      final repository = await ExtensionRepository.load(
        dio,
        base,
        CancelToken(),
      );
      expect(repository.bundled, isTrue);
      expect(
        repository.entries,
        jsonDecode(await rootBundle.loadString('index.json')),
      );
      await expectLater(
        ExtensionRepository.load(dio, base, CancelToken()..cancel()),
        throwsA(isA<DioException>()),
      );
    },
  );
}
