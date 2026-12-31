import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/metrics/first_install.dart';

void main() {
  late Directory root;
  late Directory parent;
  late List<Map<String, dynamic>> calls;
  String? user;
  late FirstInstall counter;
  setUp(() async {
    parent = await Directory.systemTemp.createTemp('eri-install-test-');
    root = await Directory.fromUri(parent.uri.resolve('jiruhub/')).create();
    user = null;
    calls = [];
    counter = FirstInstall(root, () => user, (owner, event) async {
      calls.add(event);
      return {'status': 'ok'};
    });
  });
  tearDown(() async => parent.delete(recursive: true));
  test(
    'debug builds never offer analytics',
    () => expect(FirstInstall.eligible, isFalse),
  );
  test(
    'no participation, existing profile or update without an event is silent',
    () async {
      await counter.sync();
      user = 'test';
      await counter.sync();
      expect(calls, isEmpty);
    },
  );
  test(
    'relaunch and update keep first version, one event, no profile data',
    () async {
      await FirstInstall.enroll(root, 'windows', '1.0.0');
      await Future.wait([counter.sync(), counter.sync()]);
      await FirstInstall.enroll(root, 'windows', '1.1.0');
      await counter.sync();
      expect(calls, hasLength(1));
      expect(
        calls.single.keys,
        unorderedEquals(['install_token', 'app_version', 'os_name']),
      );
      expect(calls.single['install_token'], matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(calls.single['app_version'], '1.0.0');
    },
  );
  test(
    'offline retry and later authenticated exclusion use the same token',
    () async {
      await FirstInstall.enroll(root, 'android', '1.0.0');
      final offline = FirstInstall(root, () => null, (owner, event) async {
        calls.add(event);
        throw const SocketException('offline');
      });
      await offline.sync();
      await counter.sync();
      user = 'test';
      await counter.sync();
      await counter.sync();
      user = null;
      await counter.sync();
      expect(calls, hasLength(3));
      expect(calls.map((e) => e['install_token']).toSet(), hasLength(1));
    },
  );
  test('marker blocks anonymous testing, including a pending retry', () async {
    await FirstInstall.enroll(root, 'windows', '1.0.0');
    await File.fromUri(parent.uri.resolve(FirstInstall.marker)).create();
    await counter.sync();
    expect(calls, isEmpty);
    final store = await Directory.fromUri(
      parent.uri.resolve('jiruhub-store/'),
    ).create();
    await FirstInstall.enroll(store, 'windows-store', '1.0.0');
    expect(await store.list().isEmpty, isTrue);
  });
}
