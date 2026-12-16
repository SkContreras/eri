import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/custom_source.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/extension_updates.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/utils/url_source_template.dart';

class _Settings extends Fake implements Box<dynamic> {
  final valuesByKey = <dynamic, dynamic>{};
  Future<void> Function(dynamic, dynamic)? saving;
  bool failRead = false;

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) {
    if (failRead) throw StateError('Settings unavailable');
    return valuesByKey.containsKey(key) ? valuesByKey[key] : defaultValue;
  }

  @override
  Future<void> put(dynamic key, dynamic value) async {
    valuesByKey[key] = value;
    await saving?.call(key, value);
  }

  @override
  Future<void> delete(dynamic key) async => valuesByKey.remove(key);
}

class _ExistingRuntime extends ExtensionService {
  bool retired = false;
  @override
  Future<void> retire() async { retired = true; }
}

Matcher failure(String code) => throwsA(isA<UrlSourceImportException>()
    .having((error) => error.code, 'code', code));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final settings = _Settings();
  late Directory temporary;
  final importer = UrlSourceImporter(probe: (_, __, ___) async => [
    ExtensionListItem(title: 'River Adventure', url: 'https://catalogue.example/series/river/'),
  ]);

  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('eri-source-import-');
    await JiruHubDirectory.ensureInitialized(documentsDirectory: temporary, cacheDirectory: temporary);
    JiruHubStorage.settings = settings;
  });
  setUp(() async {
    for (final runtime in ExtensionUtils.runtimes.values.toList()) {
      await runtime.retire();
    }
    ExtensionUtils.runtimes.clear();
    ExtensionUtils.installedExtensions.clear();
    settings.valuesByKey.clear();
    settings.saving = null;
    settings.failRead = false;
    final directory = Directory(ExtensionUtils.extensionsDir);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
    await directory.create(recursive: true);
  });
  tearDownAll(() async {
    for (final runtime in ExtensionUtils.runtimes.values) { await runtime.retire(); }
    ExtensionUtils.runtimes.clear();
    ExtensionUtils.installedExtensions.clear();
    await temporary.delete(recursive: true);
  });

  Future<String> saveLegacy(String url, {String suffix = ''}) async {
    final script = buildUrlSourceScript(url) + suffix;
    final extension = ExtensionUtils.parseExtension(script);
    await File('${ExtensionUtils.extensionsDir}/${extension.package}.js').writeAsString(script);
    ExtensionUtils.installedExtensions[extension.package] = extension;
    return extension.package;
  }

  test('manual drafts coexist with automatic sources and never overwrite files', () async {
    const url = 'https://animeyt.cc/';
    const name = 'Custom "source"\n@package ../test';
    final original = await importer.prepare(url);
    await installUrlSource(original);
    final legacy = await saveLegacy('https://animeyt.cc/series/');
    final source = await importer.prepare(url, name: name, customCode: customSourceTemplate);
    expect(source.package, startsWith('urlsource.custom.'));
    expect(source.package, isNot(original.package));
    expect(source.replaces, isEmpty);
    expect(source.script, contains(customSourceTemplate));
    expect(source.script, contains('class GenericReader extends Extension'));
    expect(ExtensionUtils.parseExtension(source.script).package, source.package);
    expect(source.name, 'Custom "source" ＠package ../test');
    await installUrlSource(source);
    final file = File('${ExtensionUtils.extensionsDir}/${source.package}.js');
    expect(await ExtensionUtils.readInstalledScript(file), source.script);
    expect(ExtensionUtils.runtimes[source.package]?.isAvailable, isTrue);
    expect(ExtensionUtils.installedExtensions.keys, containsAll([original.package, legacy]));
    await expectLater(importer.prepare(url, name: name, customCode: customSourceTemplate),
        failure('duplicate'));
    final different = await importer.prepare(url, name: 'Other', customCode: customSourceTemplate);
    expect(different.package, isNot(source.package));
    final other = File('${ExtensionUtils.extensionsDir}/${different.package}.js');
    await other.writeAsString('Local changes since test');
    await expectLater(installUrlSource(different), failure('duplicate'));
    expect(await other.readAsString(), 'Local changes since test');
    expect(await file.readAsString(), source.script);
    await expectLater(importer.prepare(url, customCode: '   '), failure('invalid_code'));
  });

  test('known legacy readers keep their disabled switches and files', () async {
    for (final home in ['https://animeflv.at/', 'https://cuevana3n.pro/',
        'https://tiohentai.com/', 'https://animeyt.cc/', 'https://animeflv.at',
        'https://tiohentai.com']) {
      final site = Uri.parse(home).host;
      final id = await saveLegacy(home);
      settings.valuesByKey['${SettingKey.extensionEnabledPrefix}$id'] = false;
      final path = '${ExtensionUtils.extensionsDir}/$id.js';
      await ExtensionUtils.installByPath(path, deferRuntime: true);
      final reader = ExtensionUtils.installedExtensions[id]!;
      expect(ExtensionUtils.isEnabled(id), isFalse);
      expect(ExtensionUtils.runtimes.containsKey(id), isFalse);
      expect(await File(path).readAsString(), buildUrlSourceScript(home));
      final current = await ExtensionUtils.readInstalledScript(File(path));
      expect(ExtensionUtils.parseExtension(current).package, id);
      expect(current, isNot(contains('episodeCount: 1 }];')));
      expect(reader.nsfw, site == 'tiohentai.com');
      expect(ExtensionUtils.installedExtensions.containsKey('tiohentai'), isFalse);
    }
  });

  test('updates exact previous releases but preserves custom scripts and direct links', () async {
    for (final address in ['https://animeflv.at/', 'https://cuevana3n.pro/pelicula/example',
        'https://animeflv.at/episode.mp4', 'https://tiohentai.com/']) {
      final original = buildUrlSourceScript(address);
      final ext = ExtensionUtils.parseExtension(original);
      final edited = '$original\n// my changes';
      expect(await installedExtensionScript(ext, edited), edited);
      if (Uri.parse(address).path != '/') {
        expect(await installedExtensionScript(ext, original), original);
      }
    }
  });

  test('new domain imports select the existing provider, including its adult flag', () async {
    final adult = await importer.prepare('https://tiohentai.com/');
    expect(adult.package, 'tiohentai');
    expect(ExtensionUtils.parseExtension(adult.script).nsfw, isTrue);
    expect((await importer.prepare('https://animex.one/')).package, 'animex.one');
  });

  test('installed reader upgrades match the historical bundles including CRLF', () async {
    final previous = Platform.environment['SAMEERI_PREVIOUS_SOURCES'];
    if (previous == null) return;
    for (final id in ['animex.one', 'jkanime.net', 'animeyt.cc']) {
      var script = await File('$previous/$id.js').readAsString();
      if (id == 'animeyt.cc') {
        final imported = ExtensionUtils.parseExtension(buildUrlSourceScript('https://animeyt.cc/'));
        script = script.replaceFirst('// @package      animeyt.cc', '// @package ${imported.package}');
      }
      script = script.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n');
      final original = ExtensionUtils.parseExtension(script);
      final updated = ExtensionUtils.parseExtension(await installedExtensionScript(original, script));
      expect(updated.package, original.package);
      expect(updated.version, isNot(original.version), reason: id);
      expect(await installedExtensionScript(original, '$script// local'), '$script// local');
    }
    final previousTemplate = await File('$previous/template.js').readAsString();
    const home = 'https://animeflv.at/';
    final legacy = buildUrlSourceScript(home);
    final header = legacy.substring(0, legacy.indexOf('const title = '));
    final old = header + previousTemplate.replaceFirst('__ERI_SOURCE_URL__', '"$home"')
        .replaceFirst('__ERI_SOURCE_NAME__', '""');
    final ext = ExtensionUtils.parseExtension(old);
    final upgraded = await installedExtensionScript(ext, old);
    expect(upgraded, contains('function flvEpisodes('));
    expect(upgraded, contains('async probeCatalog()'));
    expect(await installedExtensionScript(ext, '$old// local'), '$old// local');
    const domain = 'https://tiohentai.com/';
    final duplicate = buildUrlSourceScript(domain);
    final label = duplicate.substring(0, duplicate.indexOf('const title = '));
    final generated = label + previousTemplate.replaceFirst('__ERI_SOURCE_URL__', '"$domain"')
        .replaceFirst('__ERI_SOURCE_NAME__', '""');
    final alias = ExtensionUtils.parseExtension(generated);
    final repaired = ExtensionUtils.parseExtension(await installedExtensionScript(alias, generated));
    expect(repaired.package, alias.package);
    expect(repaired.name, alias.name);
    expect(repaired.nsfw, isTrue);
  });

  test('normalizes pasted domains, escaped schemes, fragments and empty paths', () {
    for (final input in ['tioanime.com', ' https://tioanime.com ',
      r'https\://tioanime.com/', 'https://tioanime.com/#latest']) {
      expect(normalizeUrlSource(input).toString(), 'https://tioanime.com/');
    }
    for (final input in ['', 'javascript:alert(1)', 'file:///tmp/show',
      'https://name:secret@example.com/', 'https://example.com/a b']) {
      expect(() => normalizeUrlSource(input), throwsA(isA<UrlSourceImportException>()));
    }
  });

  test('known home, directory and episode URLs use the existing provider package', () async {
    final expected = {'tioanime.com': 'tioanime', 'animeav1.com': 'animeav1.com',
      'jkanime.net': 'jkanime.net'};
    for (final entry in expected.entries) {
      for (final url in ['https://${entry.key}/',
        'http://www.${entry.key}/some/episode/?hl=es#player']) {
        final source = await importer.prepare(url);
        expect(source.package, entry.value);
        expect(source.kind, UrlSourceKind.catalog);
        expect(source.itemCount, 1);
        expect(source.script, isNot(contains('return Number(page) > 1 ? [] : [{ title, url, episodeCount: 1 }];')));
      }
    }
    expect(urlSourceAdapterAsset(Uri.parse('https://tioanime.com.example.org/')), isNull);
    expect(urlSourceAdapterAsset(Uri.parse('https://not.tioanime.com/')), isNull);
  });

  test('unknown catalogues have a stable site identity across paths and query variants', () async {
    final home = await importer.prepare('https://catalogue.example');
    for (final url in ['https://catalogue.example/',
      'https://catalogue.example/library/?lang=es', 'http://catalogue.example/library/']) {
      expect((await importer.prepare(url)).package, home.package);
    }
    expect(home.kind, UrlSourceKind.catalog);
    expect(home.script, contains('publicSource: true'));
  });

  test('site, detail and repository links install exactly the bundled TioAnime file', () async {
    final adapter = await rootBundle.loadString('extensions/tioanime.js');
    for (final url in [
      'TIOANIME.com',
      'https://www.tioanime.com/anime/series?ref=42#season',
      'https://raw.githubusercontent.com/SkContreras/eri/main/extensions/tioanime.js',
      'https://github.com/SkContreras/eri/blob/main/extensions/tioanime.js?raw=true',
    ]) {
      final source = await importer.prepare(url);
      expect(source.script, adapter);
      expect(source.replacesScript, isFalse);
      await installUrlSource(source);
    }
    final files = Directory(ExtensionUtils.extensionsDir).listSync();
    expect(files.single.path, endsWith('tioanime.js'));
    expect(await (files.single as File).readAsString(), adapter);
    expect(ExtensionUtils.installedExtensions.keys, ['tioanime']);
  });

  test('existing scripts need confirmation and subsequent local edits are preserved', () async {
    await installUrlSource(await importer.prepare('tioanime.com'));
    final file = File('${ExtensionUtils.extensionsDir}/tioanime.js');
    await file.writeAsString('// local');
    final update = await importer.prepare('tioanime.com');
    expect(update.replacesScript, isTrue);
    await file.writeAsString('// newer edit');
    await expectLater(installUrlSource(update), failure('install_failed'));
    expect(await file.readAsString(), '// newer edit');
    expect(Directory(ExtensionUtils.extensionsDir).listSync(), hasLength(1));
  });

  test('new presets respect provider-specific catalogue keys', () async {
    for (final host in ['animefenix.vip', 'ww1.animefenix.vip', 'katanime.net']) {
      final source = await importer.prepare(host);
      expect(source.package, host.replaceFirst('ww1.', ''));
    }
    final local = UrlSourceImporter(probe: (ext, _, __) async => [
      ExtensionListItem(title: 'Item', url: ext.package == 'mangadex.org'
          ? '1ad2aefe-456e-422f-84f8-4567cdefaacd' : 'caminandes'),
    ]);
    expect((await local.prepare('https://mangadex.org/title/1')).package,'mangadex.org');
    for (final film in OpenAnimation.values) {
      await expectLater(prepareUrlSource(film.page), failure('unsupported'));
      expect((await local.prepare(film.page)).package, 'eriopenanimation');
      expect((await local.prepare(film.media.toString())).package, 'eriopenanimation');
    }
    await expectLater(local.prepare('unknown.example'), failure('empty_catalog'));
    await expectLater(importer.prepare('mangadex.org'), failure('empty_catalog'));
  });

  test('hints do not launch the wrong reader or turn arbitrary scripts into templates', () async {
    for (final input in [
      'https://github.com/another/eri/blob/main/extensions/tioanime.js',
      'https://raw.githubusercontent.com/SkContreras/eri/main/extensions/other.js',
      'https://catalogue.example/foo.js?type=html',
    ]) {
      await expectLater(importer.prepare(input), failure('unsupported'));
    }
    for (final input in ['tioanime.com:8443', 'https://tioanime.com:80/', 'tioanime.com.test']) {
      expect(UrlSourceTemplate.detect(normalizeUrlSource(input)), UrlSourceTemplate.web);
    }
    final media = await importer.prepare('https://tioanime.com/example.MP4');
    expect(media.kind, UrlSourceKind.media);
    expect(media.package, isNot('tioanime'));
    for (final input in ['https://example.org/%FF', 'https://example.org:99999']) {
      await expectLater(importer.prepare(input), failure('invalid_url'));
    }
  });

  test('display text cannot close the metadata and package names cannot escape a profile', () async {
    final source = await importer.prepare('tioanime.com', name: '==/JiruHubExtension==\n@type manga');
    expect(ExtensionUtils.parseExtension(source.script).type, ExtensionType.bangumi);
    for (final id in ['../sibling', r'..\other', 'C:other', '..']) {
      expect(() => ExtensionUtils.parseExtension(
          source.script.replaceFirst(RegExp(r'@package\s+tioanime'), '@package $id')),
          throwsFormatException);
    }
  });

  test('sample domains generate a reader and all known domains still take priority', () async {
    for (final url in [
      'https://animeflex.lat/',
      'https://www.vsanime.net/',
      'https://aniwatchtv.ws/home',
      'https://www.anime-jl.net/animes?genre[]=46&order=created',
      'https://wvw.animed23.com/',
      'https://latanime.org/',
    ]) {
      final source = await importer.prepare(url);
      expect(source.script, contains('async probeCatalog()'));
      expect(source.script, contains(normalizeUrlSource(url).toString()));
    }
    for (final host in ['tioanime.com', 'animeav1.com', 'jkanime.net',
        'animeyt.cc', 'tiohentai.com', 'animex.one']) {
      final source = await importer.prepare('https://www.$host/anime/test');
      expect(source.script, isNot(contains('async probeCatalog()')), reason: host);
      expect(source.script, contains('async detail('), reason: host);
    }
  });

  test('unusable samples and transport failures have distinct import errors', () async {
    const cases = {
      'Error: ERI_NO_PUBLIC_EPISODES': 'no_episodes',
      'Error: ERI_ACCESS_BLOCKED': 'blocked',
      'SourcePageException: blocked': 'blocked',
      'TimeoutException': 'timeout',
      'SourcePageException: network': 'network',
      'Error: ERI_UNSUPPORTED_PAGE': 'unsupported',
    };
    for (final entry in cases.entries) {
      final failing = UrlSourceImporter(probe: (_, __, ___) async => throw StateError(entry.key));
      await expectLater(failing.prepare('https://catalogue.example/'), failure(entry.value));
    }
    expect(ExtensionUtils.installedExtensions, isEmpty);
    expect(Directory(ExtensionUtils.extensionsDir).listSync(), isEmpty);
  });

  test('template sentinels in URL or display name remain literal data', () async {
    final source = await importer.prepare('https://catalogue.example/__ERI_SOURCE_NAME__',
        name: 'A "quote" __ERI_SOURCE_URL__');
    expect(source.script, contains('const sourceUrl = "https://catalogue.example/__ERI_SOURCE_NAME__";'));
    expect(source.script, contains(r'const sourceName = "A \"quote\" __ERI_SOURCE_URL__";'));
  });

  test('empty or malformed catalogue cannot produce a registered placeholder', () async {
    for (final rows in [<ExtensionListItem>[],
      [ExtensionListItem(title: '', url: 'https://catalogue.example/show')],
      [ExtensionListItem(title: 'Bad', url: 'javascript:alert(1)')]]) {
      final empty = UrlSourceImporter(probe: (_, __, ___) async => rows);
      await expectLater(empty.prepare('https://catalogue.example/'), failure('empty_catalog'));
      expect(ExtensionUtils.installedExtensions, isEmpty);
      expect(Directory(ExtensionUtils.extensionsDir).listSync(), isEmpty);
    }
  });

  test('direct media remains playable without treating its body as HTML or removing a source', () async {
    final legacy = await saveLegacy('https://catalogue.example/');
    final direct = UrlSourceImporter(probe: (_, __, ___) async => throw StateError('Unexpected HTML fetch'));
    final source = await direct.prepare('https://catalogue.example/clip.mp4?token=one');
    expect(source.kind, UrlSourceKind.media);
    expect(source.script, contains('type: "mp4"'));
    expect(source.replaces, isEmpty);
    await installUrlSource(source);
    expect(ExtensionUtils.installedExtensions.containsKey(legacy), isTrue);
  });

  test('cancellation rejects a pending probe and ignores its late result', () async {
    final pending = Completer<List<ExtensionListItem>>(), started = Completer<void>();
    final cancellation = DiscoverCancellation();
    final blocked = UrlSourceImporter(probe: (_, __, token) {
      started.complete();
      return pending.future;
    });
    final work = blocked.prepare('https://catalogue.example/', cancellation: cancellation);
    final observed = expectLater(work, failure('cancelled'));
    await started.future;
    cancellation.cancel();
    await observed;
    pending.complete([ExtensionListItem(title: 'Late', url: 'https://catalogue.example/late')]);
    await Future<void>.delayed(Duration.zero);
    expect(ExtensionUtils.installedExtensions, isEmpty);
  });

  test('timeout cancels the probe without cancelling the dialog token', () async {
    final pending = Completer<List<ExtensionListItem>>();
    final caller = DiscoverCancellation();
    DiscoverCancellation? probeToken;
    final slow = UrlSourceImporter(timeout: const Duration(milliseconds: 20),
      probe: (_, __, token) { probeToken = token; return pending.future; });
    await expectLater(slow.prepare('https://catalogue.example/', cancellation: caller), failure('timeout'));
    expect(caller.cancelled, isFalse);
    expect(probeToken?.cancelled, isTrue);
    pending.completeError(StateError('Late transport error'));
    await Future<void>.delayed(Duration.zero);
  });

  test('re-adding updates and enables one canonical installed source', () async {
    final file = File('${ExtensionUtils.extensionsDir}/tioanime.js');
    await file.writeAsString('old installed content');
    final source = await importer.prepare('https://tioanime.com/');
    expect(source.replacesScript, isTrue);
    final previous = _ExistingRuntime();
    ExtensionUtils.runtimes[source.package] = previous;
    settings.valuesByKey['${SettingKey.extensionEnabledPrefix}${source.package}'] = false;
    await installUrlSource(source);
    expect(await file.readAsString(), source.script);
    expect(ExtensionUtils.isEnabled(source.package), isTrue);
    expect(ExtensionUtils.installedExtensions.keys, [source.package]);
    expect(ExtensionUtils.runtimes[source.package]?.isAvailable, isTrue);
    expect(previous.retired, isTrue);
    await installUrlSource(source);
    expect(ExtensionUtils.installedExtensions.keys, [source.package]);
  });

  test('a file created during installation is not silently replaced', () async {
    final source = await importer.prepare('https://tioanime.com/');
    final file = File('${ExtensionUtils.extensionsDir}/${source.package}.js');
    expect(source.existingDigest, isNull);
    settings.saving = (_, __) async {
      await file.writeAsString('// local work');
    };
    await expectLater(installUrlSource(source), failure('install_failed'));
    expect(await file.readAsString(), '// local work');
    expect(ExtensionUtils.installedExtensions, isEmpty);
    expect(settings.valuesByKey, isEmpty);
    expect((await importer.prepare('https://tioanime.com/')).replacesScript, isTrue);
  });

  test('cancel during preference persistence keeps old file and runtime and restores setting', () async {
    final file = File('${ExtensionUtils.extensionsDir}/tioanime.js');
    await file.writeAsString('previous script');
    final source = await importer.prepare('https://tioanime.com/');
    final previous = _ExistingRuntime();
    ExtensionUtils.runtimes[source.package] = previous;
    final key = '${SettingKey.extensionEnabledPrefix}${source.package}';
    settings.valuesByKey[key] = false;
    final saving = Completer<void>(), release = Completer<void>();
    settings.saving = (storedKey, value) async {
      if (storedKey == key && value == true) { saving.complete(); await release.future; }
    };
    final cancellation = DiscoverCancellation();
    final work = installUrlSource(source, cancellation: cancellation);
    final observed = expectLater(work, failure('cancelled'));
    await saving.future;
    cancellation.cancel();
    release.complete();
    await observed;
    expect(await file.readAsString(), 'previous script');
    expect(ExtensionUtils.runtimes[source.package], same(previous));
    expect(previous.retired, isFalse);
    expect(settings.valuesByKey[key], isFalse);
    expect(Directory(ExtensionUtils.extensionsDir).listSync().length, 1);
    settings.saving = null;
    await installUrlSource(source);
    expect(await file.readAsString(), source.script);
  });

  test('failed settings reads do not leave the package locked', () async {
    final source = await importer.prepare('https://tioanime.com/');
    settings.failRead = true;
    await expectLater(installUrlSource(source), failure('install_failed'));
    settings.failRead = false;
    await installUrlSource(source);
    expect(ExtensionUtils.installedExtensions.containsKey(source.package), isTrue);
  });

  test('only unchanged generated home placeholders are migrated', () async {
    final old = await saveLegacy('https://tioanime.com/');
    final parameterized = await saveLegacy('https://tioanime.com/?episode=7');
    final differentPort = await saveLegacy('https://tioanime.com:8443/');
    final edited = await saveLegacy('http://tioanime.com/', suffix: '\n// User customization\n');
    final source = await importer.prepare('https://tioanime.com/anime/one');
    expect(source.replaces.keys, [old]);
    await installUrlSource(source);
    expect(ExtensionUtils.installedExtensions.containsKey(old), isFalse);
    for (final package in [parameterized, differentPort, edited]) {
      expect(ExtensionUtils.installedExtensions.containsKey(package), isTrue);
      expect(File('${ExtensionUtils.extensionsDir}/$package.js').existsSync(), isTrue);
    }
  });

  test('a placeholder edited after preflight is retained at publication', () async {
    final old = await saveLegacy('https://tioanime.com/');
    final source = await importer.prepare('https://tioanime.com/');
    expect(source.replaces.keys, [old]);
    final file = File('${ExtensionUtils.extensionsDir}/$old.js');
    await file.writeAsString('${await file.readAsString()}\n// An edit after checking\n');
    await installUrlSource(source);
    expect(file.existsSync(), isTrue);
    expect(ExtensionUtils.installedExtensions.containsKey(old), isTrue);
  });
}
