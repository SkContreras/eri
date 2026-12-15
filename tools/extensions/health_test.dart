import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_socks_proxy/socks_proxy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/utils/request.dart';

/// Exercise the same JS, transport, settings and parsers as Discover. Never
/// start playback, fetch images, or include catalogue data in the report.
class _Health {
  String? network;
  bool blocked = false;
  bool failed = false;
  final results = <String>[];

  void noteFailure(DioException error) {
    final code = error.response?.statusCode;
    network = error.type == DioExceptionType.cancel
        ? 'tiempo agotado'
        : code != null
        ? 'HTTP $code'
        : switch (error.error) {
            HandshakeException() => 'TLS',
            SocketException() => 'conexión',
            _ => error.type.name,
          };
    if (code == 401 || code == 403 || code == 429) blocked = true;
  }

  Future<T?> check<T>(Future<T> Function() task, bool Function(T) valid) async {
    if (blocked) {
      results.add('omitida por bloqueo');
      return null;
    }
    final scope = DiscoverCancellation();
    final clock = Stopwatch()..start();
    network = null;
    try {
      final data = await scope
          .run(task)
          .timeout(
            const Duration(seconds: 20),
            onTimeout: () {
              scope.cancel();
              throw TimeoutException('source');
            },
          );
      if (valid(data) && !blocked) {
        results.add('OK · ${clock.elapsedMilliseconds} ms');
        return data;
      }
      results.add(network ?? 'datos incompletos');
    } on TimeoutException {
      results.add('tiempo agotado');
    } catch (_) {
      results.add(network ?? 'error de lectura');
    }
    failed = true;
    return null;
  }

  static bool cards(List<ExtensionListItem> entries) =>
      entries.isNotEmpty &&
      entries.every(
        (e) => e.title.trim().isNotEmpty && e.url.trim().isNotEmpty,
      ) &&
      entries.any((e) => PublicCoverRequest.url(e.cover) != null);

  static bool chapters(ExtensionDetail detail) =>
      detail.title.trim().isNotEmpty &&
      (detail.episodes?.any(
            (g) => g.urls.any(
              (e) => e.name.trim().isNotEmpty && e.url.trim().isNotEmpty,
            ),
          ) ??
          false);

  Future<void> run(ExtensionService service) async {
    final fresh = await check(() => service.latest(1), cards);
    final name = fresh?.first.title ?? 'Naruto';
    final word = RegExp(
      r'[\p{L}\p{N}]{4,24}',
      unicode: true,
    ).firstMatch(name)?.group(0);
    final hits = await check(() => service.search(word ?? 'Naruto', 1), cards);
    final item = fresh?.firstOrNull ?? hits?.firstOrNull;
    if (item == null) {
      results.add('sin ficha');
      failed = true;
    } else {
      await check(() => service.detail(item.url), chapters);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'health distinguishes empty responses, chapter IDs and missing covers',
    () async {
      expect(_Health.cards([]), isFalse);
      final item = ExtensionListItem(title: 'Test', url: 'opaque-id');
      expect(_Health.cards([item]), isFalse);
      expect(_Health.chapters(ExtensionDetail(title: 'Test')), isFalse);
      expect(
        _Health.chapters(
          ExtensionDetail(
            title: 'Test',
            episodes: [
              ExtensionEpisodeGroup(
                title: 'S1',
                urls: [ExtensionEpisode(name: '1', url: 'opaque-id')],
              ),
            ],
          ),
        ),
        isTrue,
      );
      final check = _Health();
      final request = RequestOptions(path: '/test');
      await check.check<List<ExtensionListItem>>(() async {
        check.noteFailure(
          DioException(
            requestOptions: request,
            response: Response<void>(requestOptions: request, statusCode: 429),
          ),
        );
        return [];
      }, _Health.cards);
      var called = false;
      await check.check(() async {
        called = true;
        return [item];
      }, _Health.cards);
      expect(called, isFalse);
      expect(check.failed, isTrue);
      expect(check.results, ['HTTP 429', 'omitida por bloqueo']);
    },
  );

  test(
    'check official catalogues on an isolated Linux profile',
    () async {
      final temp = await Directory.systemTemp.createTemp('sameeri-health-');
      addTearDown(() => temp.delete(recursive: true));
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: temp,
        cacheDirectory: temp,
      );
      Hive.init(temp.path);
      addTearDown(Hive.close);
      JiruHubStorage.settings = await Hive.openBox<dynamic>('settings');
      await JiruHubStorage.initializeDefaults();
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: File('app/lib/libisar.so').absolute.path},
      );
      final db = JiruHubStorage.database = await Isar.open([
        ExtensionSettingSchema,
        JiruHubDetailSchema,
      ], directory: temp.path);
      addTearDown(() async {
        await db.close();
      });
      await MiruRequest.ensureInitialized();
      // The test profile is independent of the runner's network configuration.
      // Honor its normal proxy and trust store without disabling TLS checks.
      if (Platform.environment.containsKey('HTTPS_PROXY') ||
          Platform.environment.containsKey('https_proxy')) {
        SocksProxy.initProxy(findProxy: HttpClient.findProxyFromEnvironment);
      }
      final ca = Platform.environment['SSL_CERT_FILE'];
      if (ca != null && ca.isNotEmpty) {
        SecurityContext.defaultContext.setTrustedCertificates(ca);
      }
      addTearDown(() async {
        dio.close(force: true);
        await MiruRequest.flushCookies();
      });
      final entries = ExtensionRepository.parse(
        await File('index.json').readAsString(),
        ExtensionRepository.official,
      ).entries;
      final target = Platform.environment['SAMEERI_SOURCE'];
      if (target != null) {
        expect(
          entries.any((row) => row['package'] == target),
          isTrue,
          reason: 'Fuente no registrada',
        );
      }
      final problems = <String>[];
      final report = File('build/extension-health.md')
        ..createSync(recursive: true);
      report.writeAsStringSync(
        '## Fuentes de Sameeri\n\n| Fuente | Novedades | Búsqueda | Episodios o capítulos |\n|---|---|---|---|\n',
      );
      for (final row in entries) {
        final id = row['package'] as String;
        if (target != null && id != target) continue;
        final health = _Health();
        final listener = InterceptorsWrapper(
          onError: (e, h) {
            health.noteFailure(e);
            h.next(e);
          },
        );
        dio.interceptors.add(listener);
        ExtensionService? service;
        try {
          final script = ExtensionRepository.verifiedScript(
            package: id,
            version: row['version'] as String,
            digest: row['sha256'] as String,
            bytes: await File('extensions/$id.js').readAsBytes(),
            adult: row['nsfw'].toString() == 'true',
          );
          service = ExtensionService.deferred(
            ExtensionUtils.parseExtension(script),
            script: script,
          );
          await health.run(service);
        } catch (_) {
          health.failed = true;
          while (health.results.length < 3) {
            health.results.add('no disponible');
          }
        } finally {
          dio.interceptors.remove(listener);
          await service?.retire();
        }
        report.writeAsStringSync(
          '| $id | ${health.results.join(' | ')} |\n',
          mode: FileMode.append,
        );
        stdout.writeln('$id · ${health.results.join(' · ')}');
        if (health.failed) {
          problems.add(id);
          if (Platform.environment['GITHUB_ACTIONS'] == 'true') {
            stdout.writeln(
              '::warning file=extensions/$id.js::${health.results.join(' / ')}',
            );
          }
        }
      }
      expect(
        problems,
        isEmpty,
        reason: 'Revisar las fuentes indicadas en el resumen',
      );
    },
    skip: Platform.environment['SAMEERI_CHECK_SOURCES'] != '1',
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
