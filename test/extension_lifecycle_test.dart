import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/extension/extension_repo_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/services/extension_approval.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart' as network;

class _Settings extends Fake implements Box<dynamic> {
  bool allowAdult = false;
  final approved = <String, String>{};
  void approve(String package, String script) {
    approved[ExtensionApproval.key(package)] = ExtensionApproval.digest(script);
  }

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => switch (key) {
    SettingKey.enableNSFW => allowAdult,
    SettingKey.jiruhubRepoUrl => 'https://example.invalid',
    _ => approved[key] ?? defaultValue,
  };
}

String script({String version = '1', String body = ''}) => '''
// ==MiruExtension==
// @name Test source
// @package lifecycle.test
// @version $version
// @author Test
// @lang en
// @license MIT
// @type bangumi
// @webSite https://example.invalid
// ==/MiruExtension==
$body
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final settings = _Settings();
  setUpAll(() {
    JiruHubStorage.settings = settings;
  });

  test('repository refresh handles Boolean and string adult flags', () async {
    const index = '[{"name":"Public"},{"name":"A","nsfw":true},{"name":"B","nsfw":"true"}]';
    network.dio = Dio()..interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) => handler.resolve(Response<String>(
        requestOptions: options, data: index, statusCode: 200,
      )),
    ));
    addTearDown(() {
      settings.allowAdult = false;
      network.dio.close(force: true);
    });
    final controller = ExtensionRepoPageController();
    await controller.onRefresh();
    expect(controller.isError.value, isFalse);
    expect(controller.extensions.map((row) => row['name']), ['Public']);
    settings.allowAdult = true;
    await controller.onRefresh();
    expect(controller.extensions.map((row) => row['name']), ['Public', 'A', 'B']);
    expect(controller.extensions.skip(1).map((row) => row['nsfw']), ['true', 'true']);
  });

  test('only metadata in the MiruExtension block is parsed', () {
    final ext = ExtensionUtils.parseExtension(
      '// @version wrong\n' + script(body: '''
/**
 * @name Wrong
 * @version 99
 * @type manga
 * @discoverFilters true
 * @param something
 */
'''),
    );
    expect(ext.name, 'Test source');
    expect(ext.version, '1');
    expect(ext.type, ExtensionType.bangumi);
    expect(ext.discoverFilters, isFalse);
    expect(
      () => ExtensionUtils.parseExtension('// @name No header'),
      throwsFormatException,
    );
    expect(
      () => ExtensionUtils.parseExtension(script().replaceFirst('==/MiruExtension==', '')),
      throwsFormatException,
    );
  });

  test('reads JiruHub metadata from the bundled MangaDex extension', () async {
    final text = await File('extensions/mangadex.org.js').readAsString();
    final extension = ExtensionUtils.parseExtension(text);
    expect(extension.package, 'mangadex.org');
    expect(extension.discoverFilters, isTrue);
    expect(
      () => ExtensionUtils.parseExtension(text.replaceFirst('==/JiruHubExtension==', '==/MiruExtension==')),
      throwsFormatException,
    );
  });

  testWidgets('file notifications are debounced independently by package', (tester) async {
    final calls = <String>[];
    final watcher = ExtensionFileDebouncer((file) async { calls.add(file); });
    addTearDown(watcher.dispose);

    watcher.schedule('/extensions/a.js');
    watcher.schedule('/extensions/b.js');
    watcher.schedule('/extensions/ignored.txt');
    await tester.pump(const Duration(milliseconds: 200));
    watcher.schedule('/extensions/a.js');
    await tester.pump(const Duration(milliseconds: 100));
    expect(calls, ['/extensions/b.js']);
    await tester.pump(const Duration(milliseconds: 199));
    expect(calls, ['/extensions/b.js']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, ['/extensions/b.js', '/extensions/a.js']);
  });

  test('startup registration is cold and duplicate writes keep the same service', () async {
    final directory = await Directory.systemTemp.createTemp('extension-lifecycle-');
    const package = 'lifecycle.test';
    final file = File('${directory.path}/$package.js');
    addTearDown(() async {
      await ExtensionUtils.runtimes.remove(package)?.retire();
      ExtensionUtils.installedExtensions.remove(package);
      ExtensionUtils.extensionErrorMap.remove(file.path);
      await directory.delete(recursive: true);
    });

    settings.approve(package, script());
    await file.writeAsString(script());
    expect(await ExtensionUtils.installByPath(file.path, deferRuntime: true), isTrue);
    final original = ExtensionUtils.runtimes[package]!;
    expect(original.isinit, isFalse);
    expect(original.isAvailable, isTrue);
    expect(ExtensionUtils.installedExtensions[package]?.version, '1');
    expect(await ExtensionUtils.installByPath(file.path), isFalse);
    expect(ExtensionUtils.runtimes[package], same(original));

    // The in-app editor can change code without bumping @version.
    settings.approve(package, script(body: '// Edited'));
    await file.writeAsString(script(body: '// Edited'));
    expect(await ExtensionUtils.installByPath(file.path), isTrue);
    final edited = ExtensionUtils.runtimes[package]!;
    expect(edited, isNot(same(original)));
    expect(original.isAvailable, isFalse);
    expect(edited.isinit, isFalse);

    settings.approve(package, script(version: '2'));
    await file.writeAsString(script(version: '2'));
    expect(await ExtensionUtils.installByPath(file.path), isTrue);
    expect(ExtensionUtils.installedExtensions[package]?.version, '2');
    expect(ExtensionUtils.runtimes[package]!.isinit, isFalse);
    expect(edited.isAvailable, isFalse);
  });

  test('retiring a never-used extension does not instantiate QuickJS', () async {
    final service = ExtensionService.deferred(
      ExtensionUtils.parseExtension(script()), script: script());
    expect(service.isAvailable, isTrue);
    expect(service.isinit, isFalse);
    await service.retire();
    expect(service.isAvailable, isFalse);
    await expectLater(service.ensureReady(), throwsStateError);
  });
}
