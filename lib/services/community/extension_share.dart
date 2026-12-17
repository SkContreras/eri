import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/utils/url_source_template.dart';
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

  // Use an official link only to identify the package locally.
  // Never treat an arbitrary website, JS URL or room invitation as a share.
  static String? _linkedPackage(String text) {
    if (isStoreEdition || text.length > 1000 || !text.startsWith('https://')) {
      return null;
    }
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.hasFragment ||
        (uri.hasQuery && uri.query != 'raw=true')) {
      return null;
    }
    final id = UrlSourceTemplate.repositoryPackage(uri);
    if (id == null) return null;
    return urlSourceAdapterAsset(uri) == null ? null : id;
  }

  static bool isReference(String text) =>
      text.startsWith(prefix) || _linkedPackage(text) != null;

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
    if (isStoreEdition) {
      // A verified installation can be forwarded, but no edited script can.
      final wire = _encode([
        'catalog',
        ext.package,
        ext.version,
        _digest(text),
      ]);
      if (PublishedExtension.read(wire) != null) {
        return ExtensionShare._(ext, wire, text);
      }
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
    // Pin the generic reader shared by both editions. Desktop still checks
    // the exact installed bytes, including its optional local site rules.
    final common = isStoreEdition
        ? page
        : await renderUrlSource(uri, name: alias, includeDesktopRules: false);
    for (final catalog in [false, true]) {
      final script = catalog ? catalogSourceIdentity(uri, page) : page;
      final fingerprint = _digest(
        catalog ? catalogSourceIdentity(uri, common) : common,
      );
      if (hash != fingerprint && hash != _digest(script)) continue;
      final ext = ExtensionUtils.parseExtension(script);
      if (!_allowed(ext)) throw _invalid;
      return ExtensionShare._(
        ext,
        _encode(['site', address, alias, fingerprint]),
        script,
        source: uri,
        alias: alias,
      );
    }
    throw _invalid;
  }

  static List<String>? _decode(String wire) {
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
      return wire == _encode(parts) ? parts : null;
    } on FormatException {
      return null;
    }
  }

  static Future<ExtensionShare?> read(String wire) async {
    try {
      final id = _linkedPackage(wire);
      if (id != null && !isStoreEdition) {
        final repo = await ExtensionRepository.fromAssets();
        final row = repo.entries.where((r) => r['package'] == id).firstOrNull;
        if (row == null) return null;
        return _bundled(row, await ExtensionRepository.readScript(row));
      }
      final parts = _decode(wire);
      if (parts == null) return null;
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

typedef ReleaseReader =
    Future<String> Function(
      String address, {
      DiscoverCancellation? cancellation,
    });

/// Store has no bundled providers. The receipt pins package, version and SHA
/// together. It is not a URL or a signature made by the sender. Only explicit
/// installation may retrieve the matching release file. Never follow main.
class PublishedExtension {
  const PublishedExtension._(this.identifier, this.version, this.digest);

  final String identifier, version, digest;
  static const _release =
      'https://raw.githubusercontent.com/SkContreras/eri/c9a80687905f894855532d6e03fb81f912cf7ac4';
  // Desktop 0.1.18 and 0.1.19 have identical non-adult receipts.
  static const _legacyMessages = {
    '54b06ae1626176fbd596e9bd8005df21ef7e90b531228855b5d2cc8e48d43060',
    '9bccd00a74dd3d198226f36918d1897577e98b6e2a2d50f7c2da5930309802f4',
    '889337bc1ff338ee8a27b7749dc33fe77f970da255a3f1b04a67c80d38da7ddf',
    'ac082b937800c61475b8053640ca6f5d420fa432251145122636ca9476047169',
    '5a6adc176e687a9d826e9495d04c14fe626985b561760031edfbe0e6bf67b23b',
    '81e63b22362295fafca0fce4e7fc45bedfb214997139e45975ba3c12d94bb42f',
    '3d453b775c1b82732d185997c744a58600862e5d03c54c43aed7a4a318fe4bb9',
    '0b4ef9337412ceaf273cd73912230a8ceed7c987550ec53f1503d9407f003501',
  };

  static PublishedExtension? read(String wire) {
    if (!isStoreEdition ||
        wire.length > 1000 ||
        !_legacyMessages.contains(ExtensionShare._digest(wire)))
      return null;
    final parts = ExtensionShare._decode(wire);
    if (parts == null ||
        parts.first != 'catalog' ||
        !ExtensionUtils.validPackage(parts[1]))
      return null;
    return PublishedExtension._(parts[1], parts[2], parts[3]);
  }

  Future<String> verifiedScript(
    DiscoverCancellation cancellation, {
    ReleaseReader fetch = PublicSourcePage.readScript,
  }) async {
    cancellation.throwIfCancelled();
    final script = await fetch(
      '$_release/extensions/$identifier.js',
      cancellation: cancellation,
    );
    cancellation.throwIfCancelled();
    return ExtensionRepository.verifiedScript(
      package: identifier,
      version: version,
      adult: false,
      digest: digest,
      bytes: utf8.encode(script),
    );
  }

  Future<void> install({
    required DiscoverCancellation cancellation,
    ReleaseReader fetch = PublicSourcePage.readScript,
  }) async {
    cancellation.throwIfCancelled();
    if (ExtensionUtils.packageExists(identifier)) {
      throw const ExtensionAlreadyInstalled();
    }
    final script = await verifiedScript(cancellation, fetch: fetch);
    await ExtensionUtils.installValidatedScript(
      script,
      cancellation: cancellation,
      onlyIfAbsent: true,
      expectedDigest: null,
    );
  }

  /// Optional lookup for a manually entered homepage. Only the fixed release
  /// manifest goes over the network. The user's URL stays local and cannot
  /// supply a download path. Never use this for a custom chat source.
  static bool canMatch(Uri site) =>
      isStoreEdition &&
      site.scheme == 'https' &&
      !site.hasPort &&
      !site.authority.contains('@') &&
      !site.hasQuery &&
      !site.hasFragment &&
      site.path == '/' &&
      PublicSourcePage.validUri(site);

  static Future<UrlSourceImport?> forHomepage(
    Uri site,
    DiscoverCancellation cancellation, {
    ReleaseReader fetch = PublicSourcePage.readScript,
  }) async {
    if (!canMatch(site)) return null;
    cancellation.throwIfCancelled();
    final index = await fetch(
      '$_release/index.json',
      cancellation: cancellation,
    );
    cancellation.throwIfCancelled();
    if (ExtensionShare._digest(index) !=
        '755845fecf165a13b3177aeca8686392bec94a5addcfba5ef2916f567b409803') {
      throw const FormatException('Release manifest checksum mismatch');
    }
    bool matches(String address) {
      final uri = Uri.parse(address);
      return uri.scheme == 'https' &&
          !uri.hasPort &&
          (uri.host == site.host || 'www.${uri.host}' == site.host);
    }

    for (final row
        in (jsonDecode(index) as List).cast<Map<String, dynamic>>()) {
      if (!matches(row['webSite'] as String) ||
          row['nsfw'].toString() == 'true')
        continue;
      final receipt = read(
        ExtensionShare._encode([
          'catalog',
          row['package'] as String,
          row['version'] as String,
          row['sha256'] as String,
        ]),
      );
      if (receipt == null) continue;
      final script = await receipt.verifiedScript(cancellation, fetch: fetch);
      final ext = ExtensionUtils.parseExtension(script);
      if (!matches(ext.webSite)) throw ExtensionShare._invalid;
      final existing = await ExtensionUtils.installedDigest(ext.package);
      cancellation.throwIfCancelled();
      return UrlSourceImport(
        script: script,
        name: ext.name,
        package: ext.package,
        kind: UrlSourceKind.catalog,
        itemCount: 0,
        existingDigest: existing,
      );
    }
    return null;
  }
}
