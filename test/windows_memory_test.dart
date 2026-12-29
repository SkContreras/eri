import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';
import 'package:jiruhub/services/app_resources.dart';
import 'package:jiruhub/services/windows_memory.dart';

void main() {
  test('this process can query Windows memory status', () {
    expect(lowWindowsMemory(false), Platform.isWindows ? isNotNull : isNull);
  });

  test('RAM and commit limits are independent and have hysteresis', () {
    bool? pressure(
      int free,
      int commit, {
      bool active = false,
      int ram = 32768,
    }) => lowMemorySample(
      total: ram << 20,
      available: free << 20,
      remainingCommit: commit << 20,
      restricted: active,
    );
    expect(pressure(900, 4096), isTrue);
    expect(pressure(4096, 450), isTrue);
    expect(pressure(1400, 900), isFalse);
    expect(pressure(1400, 900, active: true), isTrue);
    expect(pressure(2200, 1220, active: true), isFalse);
    expect(pressure(450, 4096, ram: 4096), isFalse);
    expect(pressure(100, 4096, ram: 4096), isTrue);
    expect(pressure(100, 4096, ram: 0), isNull);
  });

  testWidgets('sustained pressure keeps caches small until stable recovery', (
    tester,
  ) async {
    var low = true;
    var samples = 0;
    final images = ImageCache()..maximumSizeBytes = 96 << 20;
    final pool = ExtensionParsePool(workers: 2);
    final resources = AppResources(
      const ResourceBudget(72, 2),
      pool: pool,
      images: images,
      memoryLow: (active) {
        samples++;
        return low;
      },
    );
    resources.start();
    resources.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(images.maximumSizeBytes, 16 << 20);
    await tester.pump(const Duration(seconds: 60));
    expect(images.maximumSizeBytes, 16 << 20);
    low = false;
    await tester.pump(const Duration(seconds: 40));
    expect(images.maximumSizeBytes, 16 << 20);
    await tester.pump(const Duration(seconds: 6));
    expect(images.maximumSizeBytes, 72 << 20);
    resources.dispose();
    final before = samples;
    await tester.pump(const Duration(minutes: 1));
    expect(samples, before);
    expect(images.maximumSizeBytes, 96 << 20);
    pool.closeIdle();
  });
}
