import 'package:jiruhub/services/extension_diagnostics.dart';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/controllers/extension/extension_controller.dart';
import 'package:jiruhub/controllers/settings_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/extension_updates.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/utils/router.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:path/path.dart' as path;

class ExtensionUtils {
  static Map<String, ExtensionService> runtimes = {};
  static final installedExtensions = <String, Extension>{};
  static final runtimeChanges = ValueNotifier<int>(0);
  static Map<String, String> extensionErrorMap = {};
  static final _scriptDigests = <String, Digest>{};
  static final _fileChanges = ExtensionFileDebouncer(_applyFileChange);

  static String get extensionsDir => path.join(
        JiruHubDirectory.getDirectory,
        'extensions',
      );

  // 初始化扩展
  static Future<void> ensureInitialized() async {
    // 创建目录
    await Directory(extensionsDir).create(recursive: true);
    if (Platform.isWindows) await _seedPackagedExtensions();
    await _loadExtensions();
    // 监听目录变化
    Directory(extensionsDir).watch().listen((event) {
      _fileChanges.schedule(event.path);
      if (event is FileSystemMoveEvent && event.destination != null) {
        _fileChanges.schedule(event.destination!);
      }
    });
  }

  static Future<void> _applyFileChange(String filePath) async {
    final package = path.basenameWithoutExtension(filePath);
    if (_loading.contains(package)) {
      // A write from install()/setEnabled() may still be in progress.
      _fileChanges.schedule(filePath);
      return;
    }
    final file = File(filePath);
    if (!await file.exists()) {
      if (_loading.contains(package)) {
        _fileChanges.schedule(filePath);
        return;
      }
      final removed = installedExtensions.remove(package);
      _scriptDigests.remove(package);
      final hadRuntime = runtimes.containsKey(package);
      _retireRuntime(package);
      final hadError = extensionErrorMap.remove(filePath) != null;
      if (removed != null || hadRuntime || hadError) _safeReloadPage();
      return;
    }
    // installByPath compares the parsed version and script before replacing
    // anything. A delete/create burst from an atomic save is one update.
    if (await installByPath(filePath)) _safeReloadPage();
  }

  static Future<void> _seedPackagedExtensions() async {
    const key = 'sameeri.windows.packagedExtensionsInstalled';
    if (JiruHubStorage.getSetting(key) == true) return;
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    for (final asset in manifest.listAssets()) {
      if (!asset.startsWith('extensions/') || !asset.endsWith('.js') ||
          asset == 'extensions/animeyt.cc.js' ||
          asset == 'extensions/eriopenanimation.js') continue;
      final file = File(path.join(extensionsDir, path.basename(asset)));
      if (await file.exists()) continue;
      await file.writeAsString(await rootBundle.loadString(asset), flush: true);
    }
    await JiruHubStorage.setSetting(key, true);
  }

  static Future<void> _loadExtensions() async {
    // 获取扩展列表
    final extensionsList = await Directory(extensionsDir).list().toList();
    // 遍历扩展列表
    for (final extension in extensionsList) {
      await installByPath(extension.path, deferRuntime: true);
    }

    _reloadPage();
  }

  static Future<void> uninstall(String package) async {
    final file = File(path.join(extensionsDir, '$package.js'));
    if (await file.exists()) {
      await file.delete();
    }
  }

  static String _enabledKey(String package) =>
      '${SettingKey.extensionEnabledPrefix}$package';

  static bool isEnabled(String package) =>
      JiruHubStorage.getSetting(_enabledKey(package)) != false;

  static Future<void> setEnabled(String package, bool enabled) async {
    final extension = installedExtensions[package];
    if (extension == null || isEnabled(package) == enabled) return;
    if (!_loading.add(package)) {
      throw StateError('The extension is being updated.');
    }
    ExtensionService? started;
    try {
      if (enabled) {
        started = await ExtensionService().initRuntime(extension);
        if (!identical(installedExtensions[package], extension)) return;
      }
      await JiruHubStorage.setSetting(_enabledKey(package), enabled);
      if (started != null && identical(installedExtensions[package], extension)) {
        runtimes[package] = started;
        started = null;
      } else {
        _retireRuntime(package);
      }
      _safeReloadPage();
    } finally {
      _loading.remove(package);
      if (started != null) await started.retire();
    }
  }

  static void _retireRuntime(String package) {
    final runtime = runtimes.remove(package);
    CatalogPageCache.shared.invalidatePackage(package);
    CatalogDetailCache.shared.invalidatePackage(package);
    if (runtime != null) unawaited(runtime.retire());
  }

  static Future<void> _loadInstalled(Extension extension, {
    required String script, bool deferRuntime = false,
  }) async {
    final package = extension.package;
    final digest = sha256.convert(utf8.encode(script));
    ExtensionService? service;
    if (isEnabled(package)) {
      service = deferRuntime
          ? ExtensionService.deferred(extension, script: script)
          : await ExtensionService().initRuntime(extension, script: script);
    }
    // Preserve the old runtime until the replacement has been prepared.
    _retireRuntime(package);
    if (service != null) runtimes[package] = service;
    installedExtensions[package] = extension;
    _scriptDigests[package] = digest;
  }

  static Future<void> install(String url, BuildContext context) async {
    try {
      final res = await dio.get<String>(url);
      if (res.data == null) {
        throw Exception("Does not seem to be an extension");
      }
      final ext = ExtensionUtils.parseExtension(res.data!);
      final savePath = path.join(extensionsDir, '${ext.package}.js');
      // Guard before writing so the file watcher skips this package
      if (!_loading.add(ext.package)) {
        throw StateError('The extension is being updated.');
      }
      try {
        await File(savePath).writeAsString(res.data!);
        await _loadInstalled(ext, script: res.data!);
      } finally {
        _loading.remove(ext.package);
      }
      _safeReloadPage();
    } catch (e) {
      if (context.mounted) {
        showPlatformDialog(
          context: context,
          title: 'extension-install-error'.i18n,
          content: Text(e.toString()),
          actions: [
            PlatformButton(
              child: Text('common.close'.i18n),
              onPressed: () {
                RouterUtils.pop();
              },
            )
          ],
        );
      }
      rethrow;
    }
  }

  static Future<void> installByScript(String script, BuildContext context) async {
    try {
      final ext = ExtensionUtils.parseExtension(script);
      final savePath = path.join(extensionsDir, '${ext.package}.js');
      // Mark as loading BEFORE writing the file so the file watcher skips this package
      if (!_loading.add(ext.package)) {
        throw StateError('The extension is being updated.');
      }
      try {
        await File(savePath).writeAsString(script);
        await _loadInstalled(ext, script: script);
      } finally {
        _loading.remove(ext.package);
      }
      _reloadPage();
    } catch (e) {
      if (context.mounted) {
        showPlatformDialog(
          context: context,
          title: 'extension-install-error'.i18n,
          content: Text(e.toString()),
          actions: [
            PlatformButton(
              child: Text('common.close'.i18n),
              onPressed: () {
                RouterUtils.pop();
              },
            )
          ],
        );
      }
      rethrow;
    }
  }

  static bool _legacyUrlPlaceholder(String script) =>
      script.contains('// @author ERI') &&
      script.contains('// @version v0.1.0') &&
      script.contains('return Number(page) > 1 ? [] : [{ title, url, episodeCount: 1 }];') &&
      script.contains('return { type: "browser", url, headers: {} };');

  static Future<String?> installedDigest(String package) async {
    // An edited file can exist before the directory watcher indexes it, or
    // after parsing failed. Protect it even when it has no running reader.
    final file = File(path.join(extensionsDir, '$package.js'));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const FileSystemException('Expected a regular extension file');
    }
    return (await sha256.bind(file.openRead()).first).toString();
  }

  /// Only obsolete, generated homepage placeholders are replaced. Handwritten
  /// extensions and individual media/page links retain their own identities.
  static Future<Map<String, String>> legacyUrlSourcesFor(Uri uri,
      {required String except, Set<String>? origins,
      required bool Function(String) isGenerated}) async {
    final matches = <String, String>{};
    for (final extension in installedExtensions.values.toList(growable: false)) {
      if (extension.package == except || !extension.package.startsWith('urlsource.')) continue;
      try {
        final file = File(path.join(extensionsDir, '${extension.package}.js'));
        if (!await file.exists() || await file.length() > 16384) continue;
        final script = await file.readAsString();
        if (!_legacyUrlPlaceholder(script) || !isGenerated(script)) continue;
        final match = RegExp(r'^const url = ("[^\r\n]+");$', multiLine: true).firstMatch(script);
        if (match == null) continue;
        final value = jsonDecode(match[1]!) as String;
        final old = Uri.tryParse(value);
        if (old == null || !old.hasAuthority || old.hasQuery || old.hasFragment ||
            !(origins ?? {uri.origin}).contains(old.origin) ||
            !const {'', '/', '/tv', '/tv/'}.contains(old.path)) continue;
        final expected = 'urlsource.${sha256.convert(utf8.encode(value))}';
        if (extension.package == expected) matches[extension.package] = sha256.convert(utf8.encode(script)).toString();
      } catch (_) { /* Never remove an unreadable or user-edited source. */ }
    }
    return Map.unmodifiable(matches);
  }

  /// Publishes a preflighted source only after its file and enabled preference
  /// are ready. Until the synchronous commit, the old file/runtime stay intact.
  static Future<void> installValidatedScript(String script, {
    DiscoverCancellation? cancellation, Map<String, String> replaceLegacy = const {},
    required String? expectedDigest,
  }) async {
    cancellation?.throwIfCancelled();
    final extension = parseExtension(script);
    final package = extension.package;
    final enabledKey = _enabledKey(package);
    final previousEnabled = JiruHubStorage.settings.get(enabledKey);
    if (!_loading.add(package)) throw StateError('The extension is being updated.');
    File? temporary;
    var enabledChanged = false;
    var committed = false;
    try {
      await Directory(extensionsDir).create(recursive: true);
      temporary = File(path.join(extensionsDir,
          '.$package.import-${DateTime.now().microsecondsSinceEpoch}.tmp'));
      await temporary.writeAsString(script, flush: true);
      cancellation?.throwIfCancelled();
      if (previousEnabled != true) {
        enabledChanged = true;
        await JiruHubStorage.setSetting(enabledKey, true);
      }
      cancellation?.throwIfCancelled();
      final destination = File(path.join(extensionsDir, '$package.js'));
      // Consent only covers the snapshot shown to the user. Guard a newly
      // created file too, including edits while the preference was saving.
      final type = FileSystemEntity.typeSync(destination.path, followLinks: false);
      if (type != FileSystemEntityType.file && type != FileSystemEntityType.notFound) {
        throw const FileSystemException('Expected a regular extension file');
      }
      final current = type == FileSystemEntityType.file
          ? sha256.convert(destination.readAsBytesSync()).toString() : null;
      final digest = sha256.convert(utf8.encode(script));
      if (current != expectedDigest && current != digest.toString()) {
        throw StateError('Source changed while importing');
      }
      final runtime = ExtensionService.deferred(extension, script: script);
      // No awaits from the last cancellation check through publication. The
      // source cannot be installed later by an abandoned dialog continuation.
      temporary.renameSync(destination.path);
      _retireRuntime(package);
      installedExtensions[package] = extension;
      runtimes[package] = runtime;
      _scriptDigests[package] = digest;
      extensionErrorMap.remove(path.join(extensionsDir, '$package.js'));
      committed = true;
      for (final entry in replaceLegacy.entries) {
        final oldPackage = entry.key;
        if (oldPackage == package || !oldPackage.startsWith('urlsource.') ||
            _loading.contains(oldPackage)) continue;
        try {
          final file = File(path.join(extensionsDir, '$oldPackage.js'));
          if (!file.existsSync()) continue;
          final previousScript = file.readAsStringSync();
          if (!_legacyUrlPlaceholder(previousScript) ||
              sha256.convert(utf8.encode(previousScript)).toString() != entry.value) continue;
          file.deleteSync();
          _retireRuntime(oldPackage);
          installedExtensions.remove(oldPackage);
          _scriptDigests.remove(oldPackage);
        } catch (_) { /* A legacy file may have been edited during preflight. */ }
      }
      _safeReloadPage();
    } finally {
      try {
        if (!committed && enabledChanged) {
          if (previousEnabled == null) {
            await JiruHubStorage.settings.delete(enabledKey);
          } else {
            await JiruHubStorage.setSetting(enabledKey, previousEnabled);
          }
        }
      } finally {
        try { if (temporary?.existsSync() == true) temporary!.deleteSync(); } catch (_) {}
        _loading.remove(package);
      }
    }
  }

  static final Set<String> _loading = {};

  static Future<String> readInstalledScript(File file) async {
    final original = await file.readAsString();
    final ext = parseExtension(original);
    try {
      return await installedExtensionScript(ext, original);
    } catch (error) {
      debugPrint('Keeping installed extension ${ext.package}: $error');
      return original;
    }
  }

  /// Returns true only when the installed state or visible error changed.
  static Future<bool> installByPath(String p, {bool deferRuntime = false}) async {
    if (path.extension(p) != '.js') return false;
    try {
      final content = await readInstalledScript(File(p));
      final ext = ExtensionUtils.parseExtension(content);
      final package = ext.package;
      if (_loading.contains(package)) {
        _fileChanges.schedule(p);
        return false;
      }
      final digest = sha256.convert(utf8.encode(content));
      if (installedExtensions[package]?.version == ext.version &&
          _scriptDigests[package] == digest) {
        return extensionErrorMap.remove(p) != null;
      }
      _loading.add(package);
      try {
        // Cold sources stay cold after a file update. An already active source
        // is validated before replacing its runtime.
        final previous = runtimes[package];
        await _loadInstalled(ext, script: content,
          deferRuntime: deferRuntime || previous == null || !previous.isinit);
        extensionErrorMap.remove(p);
        return true;
      } finally {
        _loading.remove(package);
      }
    } catch (e) {
      final message = e.toString();
      final changed = extensionErrorMap[p] != message;
      extensionErrorMap[p] = message;
      return changed;
    }
  }

  static void _safeReloadPage() {
    try {
      _reloadPage();
    } catch (_) {}
  }

  static void _reloadPage() {
    runtimeChanges.value++;
    // 重载扩展页面
    if (Get.isRegistered<ExtensionPageController>()) {
      Get.find<ExtensionPageController>().callRefresh();
    }
  }

  static String typeToString(ExtensionType type) {
    switch (type) {
      case ExtensionType.bangumi:
        return 'extension-type.video'.i18n;
      case ExtensionType.fikushon:
        return 'extension-type.novel'.i18n;
      case ExtensionType.manga:
        return 'extension-type.comic'.i18n;
    }
  }

  static int get _debugWindow => Get.isRegistered<SettingsController>()
      ? Get.find<SettingsController>().extensionLogWindowId.value
      : -1;

  static Future<void> _sendDiagnostic(
    int window, String method, Map<String, dynamic> row,
  ) async {
    try {
      await DesktopMultiWindow.invokeMethod(window, method, jsonEncode(row))
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // Closing the inspector must never fail an extension request.
    }
  }

  static void addLog(Extension ext, ExtensionLogLevel level, String content) {
    final window = _debugWindow;
    if (window < 0) return;
    unawaited(_sendDiagnostic(window, 'addLog', ExtensionLog(
      extension: ext,
      content: ExtensionDiagnostics.preview(content),
      time: DateTime.now(),
      level: level,
    ).toJson()));
  }

  static int _networkSequence = 0;

  static void Function(ExtensionNetworkLog)? networkObserver() {
    final window = _debugWindow;
    if (window < 0) return null;
    final key = '${++_networkSequence}';
    return (log) {
      if (_debugWindow != window) return;
      unawaited(_sendDiagnostic(window, 'addNetworkLog', {
        'key': key,
        'log': ExtensionDiagnostics.snapshot(log).toJson(),
      }));
    };
  }

  // ==MiruExtension==
  // @name         Enime
  // @version      v0.0.1
  // @author       MiaoMint
  // @lang         all
  // @license      MIT
  // @icon         https://avatars.githubusercontent.com/u/74993083?s=200&v=4
  // @package      moe.enime
  // @type         bangumi
  // @webSite      https://api.enime.moe/
  // @description  Enime API is an open source API service for developers to access anime info (as well as their video sources) https://github.com/Enime-Project/api.enime.moe
  // ==/MiruExtension==

  // 解析扩展为元数据
  static Extension parseExtension(String extension) {
    final opening = RegExp(r'==(MiruExtension|JiruHubExtension)==').firstMatch(extension);
    if (opening == null) {
      throw const FormatException('Missing extension metadata block');
    }
    final end = extension.indexOf('==/${opening[1]}==', opening.end);
    if (end < 0) {
      throw const FormatException('Unclosed extension metadata block');
    }
    final header = extension.substring(opening.end, end);
    final result = <String, dynamic>{};
    final exp = RegExp(r'@(\w+)[ \t]+([^\r\n]*)');
    final matches = exp.allMatches(header);
    for (RegExpMatch match in matches) {
      result[match.group(1)!] = match.group(2)!.trim();
    }
    result['nsfw'] = result['nsfw'] == "true";
    result['discoverFilters'] = result['discoverFilters'] == "true";
    final id = result['package'];
    if (id is! String || id.isEmpty || id == '.' || id == '..' ||
        RegExp(r'[/\\:\x00-\x1f]').hasMatch(id)) {
      throw const FormatException('Invalid extension package name');
    }
    return Extension.fromJson(result);
  }
}

/// Coalesce file system notifications per package, including atomic saves.
class ExtensionFileDebouncer {
  ExtensionFileDebouncer(this.onChange, {
    this.delay = const Duration(milliseconds: 300),
  });

  final Future<void> Function(String) onChange;
  final Duration delay;
  final _timers = <String, Timer>{};
  final _running = <String>{};

  void schedule(String filePath) {
    if (path.extension(filePath) != '.js') return;
    final package = path.basenameWithoutExtension(filePath);
    _timers.remove(package)?.cancel();
    _timers[package] = Timer(delay, () async {
      _timers.remove(package);
      if (!_running.add(package)) {
        schedule(filePath);
        return;
      }
      try {
        await onChange(filePath);
      } catch (error) {
        debugPrint('Extension file update failed: $error');
      } finally {
        _running.remove(package);
      }
    });
  }

  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }
}
