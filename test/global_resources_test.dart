import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/app_resources.dart';
import 'package:jiruhub/services/extension_diagnostics.dart';

void main() {
  final source = Extension(
    name: 'Demo', package: 'test', version: '1', author: 'Test', license: '',
    webSite: 'https://example.invalid', lang: 'es', type: ExtensionType.bangumi,
  );

  test('budget adapts without exceeding the processor limit', () {
    expect(ResourceBudget.linuxMiB('MemTotal:  8388608 kB\nMemFree: 2 kB'), 8192);
    expect(ResourceBudget.linuxMiB('unavailable'), isNull);
    ResourceBudget device(int memory) =>
        ResourceBudget.forDevice(processors: 8, memoryMiB: memory);
    expect(device(4096).imageMiB, 24);
    expect(device(8192).imageMiB, 48);
    expect(device(32768).imageMiB, 100);
    expect(ResourceBudget.forDevice(processors: 2).workers, 1);
    expect(ResourceBudget.forDevice(processors: 8, lowRam: true).workers, 1);
  });

  testWidgets('hiding, pressure and recovery respect one another', (tester) async {
    final images = ImageCache()..maximumSizeBytes = 64 << 20;
    final pool = ExtensionParsePool(workers: 2);
    final owner = AppResources(const ResourceBudget(48, 2), images: images, pool: pool);
    owner.start();
    owner.didChangeAppLifecycleState(AppLifecycleState.resumed);
    owner.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 9));
    owner.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 2));
    expect(images.maximumSizeBytes, 48 << 20);
    final pages = CatalogPageCache.shared.revision;
    final details = CatalogDetailCache.shared.revision;
    owner.didHaveMemoryPressure();
    expect(CatalogPageCache.shared.revision, pages + 1);
    expect(CatalogDetailCache.shared.revision, details + 1);
    expect(pool.scheduler.concurrency, 1);
    owner.didChangeAppLifecycleState(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 46));
    expect(images.maximumSizeBytes, 16 << 20);
    owner.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(images.maximumSizeBytes, 48 << 20);
    expect(pool.scheduler.concurrency, 2);
    owner.didHaveMemoryPressure();
    owner.dispose();
    await tester.pump(const Duration(minutes: 1));
    expect(images.maximumSizeBytes, 64 << 20);
    expect(pool.scheduler.concurrency, 2);
  });

  testWidgets('retained tabs do not wake up in the background', (tester) async {
    var calls = 0;
    final timer = VisibleRefresh(() => calls++);
    timer.show(true);
    timer.show(true);
    await tester.pump(const Duration(minutes: 2));
    expect(calls, 1);
    timer.show(false);
    await tester.pump(const Duration(hours: 1));
    expect(calls, 1);
    timer.show(true);
    await tester.pump(const Duration(minutes: 2));
    timer.dispose();
    timer.show(true);
    expect(timer.active, isFalse);
    expect(calls, 2);
  });

  test('shared report contains only anonymous, bounded diagnostic fields', () {
    final input = ExtensionNetworkLog(
      extension: source, url: 'https://secret.invalid/private?id=secret',
      method: 'SECRET', failure: 'secret', requestBody: 'secret', responseBody: 'secret',
      requestHeaders: {'Cookie': 'secret'}, responseHeaders: {'Custom': 'secret'},
      statusCode: 403, durationUs: 87,
    );
    final output = ExtensionDiagnostics.report(List.filled(90, input));
    expect(output.toLowerCase(), isNot(contains('secret')));
    expect(output, isNot(contains(source.package)));
    final rows = jsonDecode(output)['requests'] as List;
    expect(rows, hasLength(ExtensionDiagnostics.maxRequests));
    expect(rows.first['source'], 1);
    expect(rows.first['method'], 'OTHER');
    expect(rows.first['status'], 403);
    expect(rows.first['failed'], isTrue);
    expect(rows.first['durationUs'], 87);
  });

  test('the inspector retains bounded copies and preserves the source response', () {
    final history = ExtensionDiagnostics();
    final body = '📺' * 40000;
    final original = ExtensionNetworkLog(
      extension: source, url: '/demo', method: 'GET', responseBody: body,
      requestHeaders: {'Authorization': 'secret', 'Cookie': 'private'},
      responseHeaders: {'Set-Cookie': 'private'},
    );
    final row = ExtensionDiagnostics.snapshot(original);
    expect(original.responseBody, body);
    expect(original.requestHeaders!['Cookie'], 'private');
    expect(row.responseBody!.length, lessThanOrEqualTo(ExtensionDiagnostics.maxBody));
    expect(row.responseBody, endsWith('[truncated]'));
    expect(row.requestHeaders!.values, everyElement('[redacted]'));
    expect(row.responseHeaders!['Set-Cookie'], '[redacted]');
    for (var i = 0; i < 1000; i++) {
      history.add(ExtensionLog(extension: source, content: '$i',
          time: DateTime.utc(2026), level: ExtensionLogLevel.info));
      history.update('$i', row);
    }
    expect(history.logs.length, ExtensionDiagnostics.maxLogs);
    expect(history.requests.length, ExtensionDiagnostics.maxRequests);
    expect(history.requests.keys.first, '936');
    history.update('999', original);
    expect(history.requests.keys.first, '936');
    expect(history.logs.first.content, '800');
  });

  testWidgets('inspector drops duplicate, expired, late and abandoned calls', (tester) async {
    final calls = InspectorCalls(timeout: const Duration(seconds: 1));
    final first = calls.call('debugExecute');
    final key = calls.take().single['key'];
    expect(await calls.call('debugExecute'), isNull);
    calls.resolve(key, 'ok');
    calls.resolve(key, 'duplicate');
    expect(await first, 'ok');
    final second = calls.call('debugExecute');
    await tester.pump(const Duration(seconds: 2));
    expect(await second, isNull);
    expect(calls.take(), isEmpty);
    final pending = calls.call('getInstalledExtensions');
    calls.close();
    expect(await pending, isNull);
    expect(await calls.call('debugExecute'), isNull);
  });
}
