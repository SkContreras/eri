import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/url_source.dart';

/// An approval covers one script on this device. A filename, package, version
/// or digest from another user cannot confer that approval.
abstract final class ExtensionApproval {
  static String key(String package) => 'ExtensionApprovalV1:$package';

  static String digest(String script) =>
      sha256.convert(utf8.encode(script)).toString();

  // Keep the network policy bound to the same bytes across restarts and
  // activation changes. Older clients fail closed on this approval format.
  static String publicApproval(String digest) => 'public:$digest';

  static bool publicOnly(String package) {
    final value = JiruHubStorage.settings.get(key(package));
    return value is String && value.startsWith('public:');
  }

  /// A local approval never grants a modified script a bundled identity.
  /// Only the display name may differ from the verified asset.
  static Future<bool> matchesBundled(
    Map<String, Object?> row,
    Extension extension,
    String normalized,
  ) async {
    if (row['package'] != extension.package) return false;
    if (row['sha256'] == digest(normalized)) return true;
    // The built-in URL importer permits a single local display name.
    if (RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029@]').hasMatch(extension.name)) {
      return false;
    }
    final original = await ExtensionRepository.readScript(row);
    return normalized ==
        original.replaceFirst(
          RegExp(r'^// @name[ \t]+[^\r\n]+', multiLine: true),
          '// @name ${extension.name}',
        );
  }

  static Future<bool> permits(Extension extension, String script) async {
    final package = extension.package;
    final approved = JiruHubStorage.settings.get(key(package));
    if (approved is String) {
      final hash = digest(script);
      if (approved == hash || approved == publicApproval(hash)) return true;
    }

    // Known historical versions have already been upgraded in memory by
    // readInstalledScript. Compare the complete result, including its header.
    final normalized = script.replaceAll('\r\n', '\n');
    final assets = await ExtensionRepository.fromAssets();
    final row = assets.entries
        .where((item) => item['package'] == package)
        .firstOrNull;
    if (row != null) {
      return matchesBundled(row, extension, normalized);
    }
    if (!package.startsWith('urlsource.')) return false;
    // Rebuild existing sources from the app's own templates, offline.
    // This also recognizes direct media and old site-only placeholders.
    try {
      final match = RegExp(
        r'^const (?:sourceUrl|url) = ("[^\r\n]+");$',
        multiLine: true,
      ).firstMatch(normalized);
      if (match != null) {
        final address = jsonDecode(match[1]!) as String;
        final uri = normalizeUrlSource(address);
        if (normalized == buildUrlSourceScript(address, name: extension.name)) {
          return true;
        }
        final alias = RegExp(
          r'^const sourceName = ("[^\r\n]*");$',
          multiLine: true,
        ).firstMatch(normalized);
        if (alias == null) return false;
        final template = await renderUrlSource(
          uri,
          name: jsonDecode(alias[1]!) as String,
        );
        return normalized == template ||
            normalized == catalogSourceIdentity(uri, template);
      }
      // An older importer stored selected bundled readers with a generated ID.
      final uri = normalizeUrlSource(extension.webSite);
      if (urlSourceAdapterAsset(uri) == null ||
          package != 'urlsource.${digest(uri.toString())}') {
        return false;
      }
      final original = await renderUrlSource(uri);
      final replaced = original.replaceFirst(
        RegExp(r'^// @package[ \t]+[^\r\n]+', multiLine: true),
        '// @package $package',
      );
      return normalized == original ||
          normalized == replaced ||
          normalized == await renderUrlSource(uri, name: extension.name);
    } catch (_) {
      return false;
    }
  }
}
