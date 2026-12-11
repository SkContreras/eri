import 'dart:async';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/main.dart' as application;
import 'package:jiruhub/utils/linux_updater.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _ExitTestBinding extends AutomatedTestWidgetsFlutterBinding {
  final exitRequests = <({AppExitType type, int exitCode})>[];
  void Function()? onExitRequest;

  @override
  Future<AppExitResponse> exitApplication(
    AppExitType exitType, [
    int exitCode = 0,
  ]) async {
    exitRequests.add((type: exitType, exitCode: exitCode));
    onExitRequest?.call();
    return AppExitResponse.exit;
  }
}

void main() {
  final binding = _ExitTestBinding();

  setUp(() {
    binding.exitRequests.clear();
    binding.onExitRequest = null;
  });

  test('--version prints metadata and requests native engine exit', () async {
    PackageInfo.setMockInitialValues(
      appName: 'ERI',
      packageName: 'com.skcontreras.sameeri',
      version: '1.2.3',
      buildNumber: '1',
      buildSignature: '',
    );
    final output = <String>[];
    final requested = Completer<void>();
    binding.onExitRequest = requested.complete;

    runZoned(
      () => application.main(['--version']),
      zoneSpecification: ZoneSpecification(
        print: (_, __, ___, line) => output.add(line),
      ),
    );
    await requested.future;
    await Future<void>.delayed(Duration.zero);

    expect(output, contains('サメeri v1.2.3'));
    expect(binding.exitRequests, [(type: AppExitType.required, exitCode: 0)]);
  });

  test(
    'update starts its helper only after cancelable cleanup completes',
    () async {
      final cleanup = Completer<AppExitResponse>();
      final listener = AppLifecycleListener(
        onExitRequested: () => cleanup.future,
      );
      addTearDown(listener.dispose);
      var started = false;

      final installation = LinuxUpdater.finishInstallation(() async {
        started = true;
        expect(binding.exitRequests, isEmpty);
      });
      await Future<void>.delayed(Duration.zero);
      expect(started, isFalse);
      expect(binding.exitRequests, isEmpty);

      cleanup.complete(AppExitResponse.exit);
      await installation;
      expect(started, isTrue);
      expect(binding.exitRequests, [(type: AppExitType.required, exitCode: 0)]);
    },
  );

  test(
    'cancelled cleanup neither starts update helper nor requests native exit',
    () async {
      final listener = AppLifecycleListener(
        onExitRequested: () async => AppExitResponse.cancel,
      );
      addTearDown(listener.dispose);
      var started = false;

      await expectLater(
        LinuxUpdater.finishInstallation(() async {
          started = true;
        }),
        throwsStateError,
      );
      expect(started, isFalse);
      expect(binding.exitRequests, isEmpty);
    },
  );

  test(
    'a helper launch failure leaves the native application running',
    () async {
      final failure = StateError('helper unavailable');
      await expectLater(
        LinuxUpdater.finishInstallation(() async {
          throw failure;
        }),
        throwsA(same(failure)),
      );
      expect(binding.exitRequests, isEmpty);
    },
  );
}
