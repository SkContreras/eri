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
