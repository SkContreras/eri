import 'package:jiruhub/services/media/tv_playback.dart';
import 'package:jiruhub/edition.dart';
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
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/services/extension_approval.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/data/services/imported_extension.dart';
import 'package:jiruhub/views/dialogs/review_extension_import.dart';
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

class ExtensionAlreadyInstalled extends FileSystemException {
  const ExtensionAlreadyInstalled() : super('Extension already installed');
}

class ExtensionUtils {
  // Bundled for CI only. Ignore legacy installations without deleting files.
  static bool internalPackage(String package) =>
      package.trim().toLowerCase() == 'eriopenanimation' ||
      (isTvEdition && (TvPlayback.browserOnly.contains(package.trim().toLowerCase()) ||
          package.toLowerCase() == 'mangadex.org'));

  /// Package IDs are filenames on all platforms, never relative paths.
  static bool validPackage(String value) =>
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$').hasMatch(value) &&
      !value.contains('..') && !value.endsWith('.') &&
      !RegExp(r'^(?:con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\.|$)',
              caseSensitive: false).hasMatch(value);

  static bool alreadyInstalled(String package) =>
      installedExtensions.keys.any((k) => k.toLowerCase() == package.toLowerCase());

  /// Compare with the indexed local script without reading files during build.
  static bool matchesInstalledScript(String package, String digest) =>
      installedExtensions.containsKey(package) && _scriptDigests[package]?.toString() == digest;

  static Map<String, ExtensionService> runtimes = {};
  static final installedExtensions = <String, Extension>{};
  static final runtimeChanges = ValueNotifier<int>(0);
  static final _adultPackages = <String>{};
  static bool _initialScanComplete = false;

  /// Saved entries can outlive their runtime. Until the first local scan
  /// finishes, an unclassified package is not safe to show on the home screen.
  static bool? savedSourceIsAdult(String package) {
    final installed = installedExtensions[package];
    final active = runtimes[package]?.extension;
    if (installed?.nsfw == true || active?.nsfw == true ||
        _adultPackages.contains(package.toLowerCase())) {
      return true;
    }
    if (!_initialScanComplete && installed == null && active == null) return null;
    return false;
  }
  static Map<String, String> extensionErrorMap = {};
  static final _scriptDigests = <String, Digest>{};
  static final _fileChanges = ExtensionFileDebouncer(_applyFileChange);

  static String get extensionsDir => path.join(
        JiruHubDirectory.root,
        'extensions',
      );

  // 初始化扩展
  static Future<void> ensureInitialized() async {
    // 创建目录
    await Directory(extensionsDir).create(recursive: true);
    if (isTvEdition) {
      // Migrate the previous build without deleting any user-edited source.
      final old = File(path.join(extensionsDir, 'animex.one.js'));
      if (await FileSystemEntity.type(old.path, followLinks: false) == FileSystemEntityType.file &&
          await old.length() == 7325 &&
          sha256.convert(await old.readAsBytes()).toString() ==
              'f789f8b0a916e9249de838540dfaaa2c4d329c0e2154051d2a876ee36ffc4bd3') {
        await old.delete();
      }
    }
    if (!isStoreEdition && (Platform.isWindows || isTvEdition)) await _seedPackagedExtensions();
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
      _pendingReview.remove(package);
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
    if (isStoreEdition) return;
    const key = isTvEdition ? 'eri.tv.packagedExtensionsInstalled' : 'sameeri.windows.packagedExtensionsInstalled';
    if (JiruHubStorage.getSetting(key) == true) return;
    final repo = await ExtensionRepository.fromAssets();
    for (final row in repo.entries) {
      if (isTvEdition && (row['type'] != 'bangumi' || internalPackage(row['package'] as String))) continue;
      final file = File(path.join(extensionsDir, '${row['package']}.js'));
      if (await file.exists()) continue;
      final script = await ExtensionRepository.readScript(row);
      // Additional reading providers stay opt-in on first installation.
      if (row['type'] == 'manga' && row['package'] != 'mangadex.org') {
        await JiruHubStorage.setSetting(_enabledKey(row['package'] as String), false);
      }
      await file.writeAsString(script, flush: true);
    }
    await JiruHubStorage.setSetting(key, true);
  }

  static Future<void> _loadExtensions() async {
    // Synced history may refer to a bundled source that is not installed on
    // this device. Classify it from the local index without starting a runtime.
    if (!isStoreEdition) {
      try {
        final repo = await ExtensionRepository.fromAssets();
        for (final row in repo.entries) {
          if (row['nsfw'].toString() == 'true') {
            _adultPackages.add((row['package'] as String).toLowerCase());
          }
        }
      } catch (_) {
        // Locally installed metadata is still available without the index.
      }
    }
    // 获取扩展列表
    final extensionsList = await Directory(extensionsDir).list().toList();
    // 遍历扩展列表
    for (final extension in extensionsList) {
      await installByPath(extension.path, deferRuntime: true);
    }

    _initialScanComplete = true;
    _reloadPage();
  }

  static Future<void> uninstall(String package) async {
    if (!validPackage(package)) throw const FormatException('Invalid package');
    final file = File(path.join(extensionsDir, '$package.js'));
    if (await file.exists()) {
      await file.delete();
    }
    await JiruHubStorage.settings.delete(ExtensionApproval.key(package));
  }

  static String _enabledKey(String package) =>
      '${SettingKey.extensionEnabledPrefix}$package';

  static final _pendingReview = <String>{};
  static bool needsReview(String package) => _pendingReview.contains(package);

  static bool isEnabled(String package) =>
      !needsReview(package) && JiruHubStorage.getSetting(_enabledKey(package)) != false;

  static Future<void> setEnabled(String package, bool enabled, {BuildContext? context}) async {
    final extension = installedExtensions[package];
    if (extension == null || isEnabled(package) == enabled) return;
    if (!_loading.add(package)) {
      throw StateError('The extension is being updated.');
    }
    try {
      String? script;
      if (enabled) {
        final file = File(path.join(extensionsDir, '$package.js'));
        script = await readInstalledScript(file);
        final digest = sha256.convert(utf8.encode(script));
        if (digest != _scriptDigests[package]) {
          _fileChanges.schedule(file.path);
          throw StateError('Extension changed while enabling');
        }
        if (!await ExtensionApproval.permits(extension, script)) {
          if (context == null || !context.mounted ||
              !await reviewExtensionImport(context, package: package,
                script: script, installed: false, activation: true)) return;
          // The user reviewed this exact value. Never load a different file
          // from disk after they approve it.
          if (!context.mounted || script != await readInstalledScript(file)) {
            throw StateError('Extension changed while reviewing');
          }
          ImportedExtension.validateSource(extension);
          await JiruHubStorage.setSetting(ExtensionApproval.key(package),
              ExtensionApproval.publicApproval(digest.toString()));
        }
      }
      await JiruHubStorage.setSetting(_enabledKey(package), enabled);
      if (!identical(installedExtensions[package], extension)) return;
      _retireRuntime(package);
      if (script != null) {
        _pendingReview.remove(package);
        runtimes[package] = ExtensionService.deferred(extension, script: script, publicOnly: ExtensionApproval.publicOnly(package));
      }
      _safeReloadPage();
    } finally {
      _loading.remove(package);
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
    final approved = await ExtensionApproval.permits(extension, script);
    ExtensionService? service;
    if (approved && JiruHubStorage.getSetting(_enabledKey(package)) != false) {
      service = deferRuntime
          ? ExtensionService.deferred(extension, script: script, publicOnly: ExtensionApproval.publicOnly(package))
          : await ExtensionService(publicOnly: ExtensionApproval.publicOnly(package)).initRuntime(extension, script: script);
    }
    // A new or changed file may be listed for review but has no runtime
    // and cannot run a startup hook until its contents are approved.
    if (approved) {
      _pendingReview.remove(package);
    } else {
      _pendingReview.add(package);
    }
    _retireRuntime(package);
    if (service != null) runtimes[package] = service;
    installedExtensions[package] = extension;
    _scriptDigests[package] = digest;
  }

  static Future<bool> install(String url, BuildContext context) async {
    try {
      final script = await ExtensionRepository.importUrl(dio, url);
      if (!context.mounted) return false;
      // importUrl only returns a verified index entry for this prefix.
      final official = !isStoreEdition && url.trim().toLowerCase().startsWith(
          '${ExtensionRepository.official}/extensions/'.toLowerCase());
      return await _reviewAndInstall(script, context,
          officialIndex: official, origin: Uri.tryParse(url.trim()));
    } catch (error) {
      _importError(context, error);
      return false;
    }
  }

  static Future<bool> installFile(String fileName, BuildContext context) async {
    try {
      final file = File(fileName);
      if (path.extension(file.path).toLowerCase() != '.js' ||
          await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file || await file.length() > PublicSourcePage.maxBytes) {
        throw const FormatException('Invalid JavaScript file');
      }
      final script = await file.readAsString();
      if (!context.mounted) return false;
      return await _reviewAndInstall(script, context);
    } catch (error) {
      _importError(context, error);
      return false;
    }
  }

  static Future<bool> installByScript(String script, BuildContext context, {
    Uri? origin, bool officialIndex = false,
  }) async {
    try {
      return await _reviewAndInstall(script, context,
          origin: origin, officialIndex: officialIndex);
    } catch (error) {
      _importError(context, error);
      return false;
    }
  }

  static Future<bool> saveEdited(Extension previous, String script, BuildContext context) async {
    if (!identical(installedExtensions[previous.package], previous) ||
        needsReview(previous.package)) return false;
    try {
      return await _reviewAndInstall(script, context, editing: previous);
    } catch (error) {
      _importError(context, error);
      return false;
    }
  }

  static Future<bool> _reviewAndInstall(String script, BuildContext context, {
    Uri? origin, bool officialIndex = false, Extension? editing,
  }) async {
    if (script.length > PublicSourcePage.maxBytes ||
        RegExp(r'[\x00\u202a-\u202e\u2066-\u2069]').hasMatch(script)) {
      throw const FormatException('Invalid extension');
    }
    final ext = parseExtension(script);
    if (internalPackage(ext.package)) return false;
    final installed = alreadyInstalled(ext.package);
    if (editing != null && editing.package != ext.package) {
      throw const FormatException('An edit cannot replace a different package');
    }
    final snapshot = installed ? await installedDigest(ext.package) : null;
    if (!context.mounted) return false;
    if (!officialIndex && !await reviewExtensionImport(context,
        package: ext.package, script: script, installed: installed, origin: origin,
        editing: editing != null)) {
      return false;
    }
    if (!context.mounted) return false;
    if (editing != null && !identical(installedExtensions[ext.package], editing)) return false;
    if (installed && !installedExtensions.containsKey(ext.package)) {
      throw const FormatException('A package with this name already exists');
    }
    await installValidatedScript(script, onlyIfAbsent: !installed, preserveEnabled: true,
        expectedDigest: snapshot, publicOnly: !officialIndex);
    return true;
  }

  static void _importError(BuildContext context, Object error) {
    if (!context.mounted) return;
    showPlatformDialog(
      context: context,
      title: 'extension-install-error'.i18n,
      content: Text(error is FormatException || error is SourcePageException
          ? 'extension-repo.verification-error'.i18n : 'extension-repo.error-tips'.i18n),
      actions: [
        PlatformButton(
          child: Text('common.close'.i18n),
          onPressed: () => RouterUtils.pop(),
        ),
      ],
    );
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

  static bool packageExists(String package) =>
      alreadyInstalled(package) ||
      FileSystemEntity.typeSync(path.join(extensionsDir, '$package.js'),
          followLinks: false) != FileSystemEntityType.notFound;

  /// Publishes a preflighted source only after its file and enabled preference
  /// are ready. Until the synchronous commit, the old file/runtime stay intact.
  static Future<void> installValidatedScript(String script, {
    DiscoverCancellation? cancellation, Map<String, String> replaceLegacy = const {},
    bool onlyIfAbsent = false, bool preserveEnabled = false, bool publicOnly = false,
    required String? expectedDigest,
  }) async {
    cancellation?.throwIfCancelled();
    final extension = parseExtension(script);
    final package = extension.package;
    if (internalPackage(package)) throw StateError('Reserved test provider');
    if (publicOnly) ImportedExtension.validateSource(extension);
    if (onlyIfAbsent && (packageExists(package) || replaceLegacy.isNotEmpty)) {
      throw const ExtensionAlreadyInstalled();
    }
    final enabledKey = _enabledKey(package);
    final previousEnabled = JiruHubStorage.settings.get(enabledKey);
    final approvalKey = ExtensionApproval.key(package);
    final previousApproval = JiruHubStorage.settings.get(approvalKey);
    final digest = ExtensionApproval.digest(script);
    if (!_loading.add(package)) throw StateError('The extension is being updated.');
    File? temporary;
    var enabledChanged = false, approvalChanged = false;
    var committed = false;
    try {
      await Directory(extensionsDir).create(recursive: true);
      temporary = File(path.join(extensionsDir,
          '.$package.import-${DateTime.now().microsecondsSinceEpoch}.tmp'));
      await temporary.writeAsString(script, flush: true);
      cancellation?.throwIfCancelled();
      if (!preserveEnabled && previousEnabled != true) {
        enabledChanged = true;
        await JiruHubStorage.setSetting(enabledKey, true);
      }
      cancellation?.throwIfCancelled();
      final approval = publicOnly ? ExtensionApproval.publicApproval(digest) : digest;
      if (previousApproval != approval) {
        approvalChanged = true;
        await JiruHubStorage.setSetting(approvalKey, approval);
      }
      cancellation?.throwIfCancelled();
      final destination = File(path.join(extensionsDir, '$package.js'));
      // Consent only covers the snapshot shown to the user. Guard a newly
      // created file too, including edits while the preference was saving.
      final type = FileSystemEntity.typeSync(destination.path, followLinks: false);
      if (type != FileSystemEntityType.file && type != FileSystemEntityType.notFound) {
        throw const FileSystemException('Expected a regular extension file');
      }
      if (onlyIfAbsent && type != FileSystemEntityType.notFound) {
        throw const ExtensionAlreadyInstalled();
      }
      final current = type == FileSystemEntityType.file
          ? sha256.convert(destination.readAsBytesSync()).toString() : null;
      if (current != expectedDigest && current != digest) {
        throw StateError('Source changed while importing');
      }
      final runtime = preserveEnabled && previousEnabled == false
          ? null : ExtensionService.deferred(extension, script: script, publicOnly: publicOnly);
      // No awaits from the last cancellation check through publication. The
      // source cannot be installed later by an abandoned dialog continuation.
      if (onlyIfAbsent) {
        if (alreadyInstalled(package)) throw const ExtensionAlreadyInstalled();
        // Atomically reserve the filename. This rejects existing files, even
        // unregistered or disabled copies, and dangling symbolic links.
        destination.createSync(exclusive: true);
      }
      try {
        temporary.renameSync(destination.path);
      } catch (_) {
        if (onlyIfAbsent) {
          try { destination.deleteSync(); } catch (_) {}
        }
        rethrow;
      }
      _retireRuntime(package);
      _pendingReview.remove(package);
      installedExtensions[package] = extension;
      if (runtime != null) runtimes[package] = runtime;
      _scriptDigests[package] = sha256.convert(utf8.encode(script));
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
          _pendingReview.remove(oldPackage);
          _scriptDigests.remove(oldPackage);
        } catch (_) { /* A legacy file may have been edited during preflight. */ }
      }
      _safeReloadPage();
    } finally {
      try {
        if (!committed && approvalChanged) {
          if (previousApproval == null) {
            await JiruHubStorage.settings.delete(approvalKey);
          } else {
            await JiruHubStorage.setSetting(approvalKey, previousApproval);
          }
        }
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
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file || await file.length() > PublicSourcePage.maxBytes) {
      throw const FormatException('Invalid extension file');
    }
    final original = await file.readAsString();
    if (RegExp(r'[\x00\u202a-\u202e\u2066-\u2069]').hasMatch(original)) {
      throw const FormatException('Invalid extension text');
    }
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
    if (path.extension(p) != '.js' || internalPackage(path.basenameWithoutExtension(p))) return false;
    try {
      final content = await readInstalledScript(File(p));
      final ext = ExtensionUtils.parseExtension(content);
      final package = ext.package;
      if (internalPackage(package)) return false;
      if (package != path.basenameWithoutExtension(p) ||
          alreadyInstalled(package) && !installedExtensions.containsKey(package)) {
        throw const FormatException('Extension filename and package must match');
      }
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
    // Removing a source must not make its old thumbnails public.
    for (final source in installedExtensions.values) {
      if (source.nsfw) _adultPackages.add(source.package.toLowerCase());
    }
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
    if (!validPackage(result['package'] as String? ?? '')) {
      throw const FormatException('Invalid extension package');
    }
    if (isStoreEdition && result['nsfw']?.toString().toLowerCase() == 'true') {
      throw const FormatException('Adult sources are unavailable in this edition.');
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
