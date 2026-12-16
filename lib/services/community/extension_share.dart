import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:path/path.dart' as path;

/// Chat may describe an extension, but never supplies an executable, an icon,
/// an update repository or a filename. No OS link handler accepts this format.
/// A card can be rendered offline, before a user opts in to visiting a site.
class ExtensionShare {
  ExtensionShare._(
    this.extension,
    this.message,
    this._script, {
    this.source,
    this.alias = '',
  });

  final Extension extension;
  final String message;
  final Uri? source;
  final String alias;
  final String _script;

  static const prefix = 'ERIEXT1:';
  static const _invalid = FormatException('Unsupported extension reference');
  static String _digest(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  static String _encode(List<String> parts) {
    final wire = '$prefix${base64Url.encode(utf8.encode(jsonEncode(parts)))}';
    if (wire.length > 1000) throw _invalid;
    return wire;
  }

  static bool _allowed(Extension ext) => SearchSourceAccess.allows(
    ext,
    adultAllowed: SearchSourceAccess.adultAllowed(),
  );

  static Future<ExtensionShare> fromInstalled(String package) async {
    if (!ExtensionUtils.validPackage(package) ||
        ExtensionUtils.internalPackage(package)) {
      throw _invalid;
    }
    final file = File(path.join(ExtensionUtils.extensionsDir, '$package.js'));
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() > 512 * 1024) {
      throw _invalid;
    }
    final item = await fromScript(
      await ExtensionUtils.readInstalledScript(file),
    );
    if (item.extension.package != package) throw _invalid;
    return item;
  }

  /// An edited script cannot inherit the identity of its original package.
  /// Even generated source code must match the local template in full.
  static Future<ExtensionShare> fromScript(String original) async {
    final text = original.replaceAll('\r\n', '\n');
    final ext = ExtensionUtils.parseExtension(text);
    if (!_allowed(ext)) throw _invalid;
    final repo = await ExtensionRepository.fromAssets();
    for (final row in repo.entries) {
      if (row['package'] != ext.package) continue;
      final pinned = await ExtensionRepository.readScript(row);
      final renamed = pinned.replaceFirst(
        RegExp(r'^// @name\s+[^\r\n]+', multiLine: true),
        '// @name ${ext.name}',
      );
      if (pinned != text && renamed != text) throw _invalid;
      return _bundled(row, pinned);
    }
    if (!ext.package.startsWith('urlsource.')) throw _invalid;
    final header = RegExp(
      r'^const sourceUrl = ("[^\r\n]+");\nconst sourceName = ("[^\r\n]*");',
      multiLine: true,
    ).firstMatch(text);
    if (header == null) throw _invalid;
    final source = jsonDecode(header[1]!) as String;
    final alias = jsonDecode(header[2]!) as String;
    final item = await _custom(source, alias, _digest(text));
    if (item._script != text) throw _invalid;
    return item;
  }

  static ExtensionShare _bundled(Map<String, Object?> row, String script) {
    final ext = ExtensionUtils.parseExtension(script);
    if (!_allowed(ext)) throw _invalid;
    return ExtensionShare._(
      ext,
      _encode(['catalog', ext.package, ext.version, row['sha256'] as String]),
      script,
    );
  }

  static Uri _publicSite(String address) {
    final uri = normalizeUrlSource(address);
    final labels = uri.host.split('.');
    if (address.length > 420 ||
        uri.toString() != address ||
        uri.scheme != 'https' ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        !PublicSourcePage.validUri(uri) ||
        urlSourceAdapterAsset(uri) != null ||
        labels.length < 2 ||
        uri.host.length > 253 ||
        !RegExp(r'^[a-z]{2,63}$').hasMatch(labels.last) ||
        const {
          'invalid',
          'example',
          'test',
          'localhost',
          'lan',
          'home',
          'arpa',
          'onion',
        }.contains(labels.last) ||
        labels.any(
          (v) => !RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(v),
        ) ||
        !RegExp(r'^/[a-zA-Z0-9_./~-]*$').hasMatch(uri.path) ||
        uri.path.contains('//') ||
        RegExp(
          r'\.(?:js|mjs|cjs|apk|exe|msi|com|bat|ps1|sh|zip|rar|dmg|mp4|m3u8|so|dll)/?$',
          caseSensitive: false,
        ).hasMatch(uri.path)) {
      throw _invalid;
    }
    return uri;
  }

  static Future<ExtensionShare> _custom(
    String address,
    String alias,
    String hash,
  ) async {
    final uri = _publicSite(address);
    if (alias.length > 100 ||
        alias.trim() != alias ||
        RegExp(
          r'[\x00-\x1f\x7f-\x9f\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff@<>\\]',
        ).hasMatch(alias) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      throw _invalid;
    }
    final page = await renderUrlSource(uri, name: alias);
    final catalog = catalogSourceIdentity(uri, page);
    final script = _digest(catalog) == hash ? catalog : page;
    if (_digest(script) != hash) throw _invalid;
    final ext = ExtensionUtils.parseExtension(script);
    if (!_allowed(ext)) throw _invalid;
    return ExtensionShare._(
      ext,
      _encode(['site', address, alias, hash]),
      script,
      source: uri,
      alias: alias,
    );
  }

  static Future<ExtensionShare?> read(String wire) async {
    if (!wire.startsWith(prefix) || wire.length > 1000) return null;
    try {
      final fields = jsonDecode(
        utf8.decode(base64Url.decode(wire.substring(prefix.length))),
      );
      if (fields is! List ||
          fields.length != 4 ||
          !fields.every((s) => s is String)) {
        return null;
      }
      final parts = fields.cast<String>();
      if (wire != _encode(parts)) return null;
      if (parts[0] == 'site') {
        return await _custom(parts[1], parts[2], parts[3]);
      }
      if (parts[0] != 'catalog' || !ExtensionUtils.validPackage(parts[1])) {
        return null;
      }
      final repo = await ExtensionRepository.fromAssets();
      final row = repo.entries
          .where(
            (r) =>
                r['package'] == parts[1] &&
                r['version'] == parts[2] &&
                r['sha256'] == parts[3],
          )
          .firstOrNull;
      if (row == null) return null;
      return _bundled(row, await ExtensionRepository.readScript(row));
    } catch (_) {
      return null;
    }
  }

  Future<void> install({
    required DiscoverCancellation cancellation,
    UrlSourceImporter importer = const UrlSourceImporter(),
  }) async {
    cancellation.throwIfCancelled();
    if (ExtensionUtils.alreadyInstalled(extension.package) ||
        !_allowed(extension)) {
      throw _invalid;
    }
    if (source != null) {
      // This is the first possible network access. The public reader checks
      // DNS and redirects and uses no account cookies or sender headers.
      final checked = await importer.prepare(
        source.toString(),
        name: alias,
        cancellation: cancellation,
      );
      if (checked.script != _script || checked.package != extension.package) {
        throw _invalid;
      }
    }
    cancellation.throwIfCancelled();
    if (!_allowed(extension)) throw _invalid;
    await ExtensionUtils.installValidatedScript(
      _script,
      cancellation: cancellation,
      onlyIfAbsent: true,
      expectedDigest: null,
    );
  }
}
