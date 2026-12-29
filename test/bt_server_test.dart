import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/providers/bt_server_provider.dart';
import 'package:jiruhub/utils/bt_server.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/request.dart' as network;
import 'package:path/path.dart' as path;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File binary;
  late MainController owner;
  late String tag;
  late List<int> response;
  late int expectedSize;
  late int downloads;
  late int probes;
  late Completer<String> version;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('eri-bt-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: root,
      cacheDirectory: root,
    );
    binary = File(
      path.join(
        JiruHubDirectory.getDirectory,
        Platform.isWindows ? 'btserver.exe' : 'btserver',
      ),
    );
    network.dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.endsWith('/releases/latest')) {
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: options,
                  statusCode: 200,
                  data: {'tag_name': tag},
                ),
              );
              return;
            }
            downloads++;
            final headers = <String, List<String>>{
              Headers.contentLengthHeader: ['$expectedSize'],
            };
            handler.resolve(
              Response<ResponseBody>(
                requestOptions: options,
                statusCode: 200,
                headers: Headers.fromMap(headers),
                data: ResponseBody.fromBytes(response, 200, headers: headers),
              ),
            );
          },
        ),
      );
    BTServerApi.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          probes++;
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: await version.future,
            ),
          );
        },
      ),
    );
  });

  tearDownAll(() async {
    network.dio.close();
    BTServerApi.dio.close();
    await root.delete(recursive: true);
  });

  setUp(() async {
    if (await binary.exists()) await binary.delete();
    owner = Get.put(MainController());
    version = Completer<String>();
    tag = 'v1.2.3';
    response = [1, 2, 3];
    expectedSize = response.length;
    downloads = 0;
    probes = 0;
  });

  tearDown(() async {
    BTServerUtils.stopMonitoring();
    if (!version.isCompleted) version.complete('1.2.3');
    await Get.delete<MainController>(force: true);
  });

  test(
    'no server installed means no background timer or network probe',
    () async {
      await BTServerUtils.checkServer();
      expect(BTServerUtils.timer?.isActive, isNot(true));
      expect(probes, 0);
    },
  );

  test(
    'overlapping checks finish together and ignore retired controllers',
    () async {
      await binary.writeAsString('original');
      final first = BTServerUtils.checkServer();
      var finished = false;
      final next = BTServerUtils.checkServer().then((_) => finished = true);
      for (var i = 0; i < 100 && probes == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(probes, 1);
      expect(finished, isFalse);
      BTServerUtils.stopMonitoring(owner);
      version.complete('1.2.3');
      await Future.wait([first, next]);
      expect(owner.btServerisRunning.value, isFalse);
      expect(owner.btServerVersion.value, isEmpty);
      expect(BTServerUtils.timer?.isActive, isNot(true));
    },
  );

  test('a malformed release never reaches the binary downloader', () async {
    tag = '';
    await expectLater(
      BTServerUtils.downloadLatestBTServer(),
      throwsFormatException,
    );
    expect(downloads, 0);
  });

  test('an empty or truncated update keeps the previous executable', () async {
    await binary.writeAsString('original');
    for (final bytes in <List<int>>[
      [],
      [1, 2],
    ]) {
      response = bytes;
      await expectLater(
        BTServerUtils.downloadLatestBTServer(),
        throwsA(isA<Exception>()),
      );
      expect(await binary.readAsString(), 'original');
      expect(
        await binary.parent
            .list()
            .where((f) => path.basename(f.path).startsWith('.bt-update-'))
            .isEmpty,
        isTrue,
      );
    }
  }, skip: !Platform.isLinux && !Platform.isWindows);

  test(
    'a complete local response replaces the file and reports its version',
    () async {
      expect(await BTServerUtils.getRemoteVersion(), '1.2.3');
      await binary.writeAsString('original');
      await BTServerUtils.downloadLatestBTServer();
      expect(downloads, 1);
      expect(await binary.readAsBytes(), response);
      version.complete('1.2.3');
      await BTServerUtils.checkServer();
      expect(probes, 1);
      expect(owner.btServerVersion.value, '1.2.3');
      expect(owner.btServerisRunning.value, isTrue);
      expect(BTServerUtils.timer?.isActive, isTrue);
    },
    skip: !Platform.isLinux && !Platform.isWindows,
  );
}
