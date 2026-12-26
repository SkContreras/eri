import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/extension_approval.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/utils/custom_source.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/utils/url_source_template.dart';
import 'package:path/path.dart' as path;

/// Plain messages carry only offline references. File cards refer to a
/// separate private attachment which requires an explicit install action.
class ExtensionShare {
  ExtensionShare._(
    this.extension,
    this.message,
    this._script, {
    this.attachment,
    this.source,
    this.alias = '',
  });

  final Extension extension;
  final String message;
  final Uri? source;
  final String alias;
  final String _script;
  late final String scriptDigest = _digest(_script);
  final ExtensionAttachment? attachment;
  String? get attachedScript => attachment == null ? null : _script;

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
    final script = await ExtensionUtils.readInstalledScript(file);
    final ext = ExtensionUtils.parseExtension(script);
    if (ext.package != package ||
        ExtensionUtils.needsReview(package) ||
        !await ExtensionApproval.permits(ext, script)) {
      throw _invalid;
    }
    // A generated reader is always reconstructed locally. Never fall back
    // to uploading a media link, secret query or modified generic template.
    if (package.startsWith('urlsource.') &&
        !package.startsWith('urlsource.custom.')) {
      return fromScript(script);
    }
    final attachment = await ExtensionAttachment.describe(script);
    return ExtensionShare._(
      ext,
      attachment.message,
      script,
      attachment: attachment,
    );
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

  static Uri _publicSite(String address, {bool reader = true}) {
    final uri = normalizeUrlSource(address);
    final labels = uri.host.split('.');
    if (address.length > 420 ||
        uri.toString() != address ||
        uri.scheme != 'https' ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        !PublicSourcePage.validUri(uri) ||
        (reader && urlSourceAdapterAsset(uri) != null) ||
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

  static Future<String?> catalogWire(String reference) async {
    if (isStoreEdition) return null;
    final repo = await ExtensionRepository.fromAssets();
    for (final row in repo.entries) {
      if ("${row['package']}/${row['sha256']}" == reference) {
        return _encode([
          'catalog',
          row['package'] as String,
          row['version'] as String,
          row['sha256'] as String,
        ]);
      }
    }
    return null;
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
    if (attachment != null ||
        ExtensionUtils.alreadyInstalled(extension.package) ||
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

/// The digest binds a message to bytes, not to an author or a trusted origin.
/// No URL, path, icon, settings or executable data are taken from this header.
class ExtensionAttachment {
  ExtensionAttachment._(
    this.identifier,
    this.name,
    this.version,
    this.host,
    this.digest,
    this.size,
  );

  final String identifier, name, version, host, digest;
  final int size;
  static const maxBytes = 512 * 1024;
  static const prefix = 'ERIEXT1:file:';
  static const _invalid = ExtensionShare._invalid;
  static final _unsafe = RegExp(
    r'[\x00-\x1f\x7f-\x9f\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff]',
  );

  String get message {
    final info = jsonEncode([identifier, name, version, host, size]);
    return '$prefix$digest:${base64Url.encode(utf8.encode(info))}';
  }

  static ExtensionAttachment? read(String wire) {
    if (!wire.startsWith(prefix) || wire.length > 1000) return null;
    try {
      final fields = wire.substring(prefix.length).split(':');
      if (fields.length != 2 ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(fields.first)) {
        return null;
      }
      final metadata = jsonDecode(utf8.decode(base64Url.decode(fields.last)));
      if (metadata case [
        String id,
        String name,
        String version,
        String host,
        int size,
      ]) {
        if (!ExtensionUtils.validPackage(id) ||
            ExtensionUtils.internalPackage(id) ||
            (id.toLowerCase().startsWith('urlsource.') &&
                !RegExp(r'^urlsource\.custom\.[0-9a-f]{64}$').hasMatch(id)) ||
            size <= 0 ||
            size > maxBytes ||
            name.length > 120 ||
            version.length > 48 ||
            [
              name,
              version,
            ].any((x) => x.trim() != x || x.isEmpty || _unsafe.hasMatch(x)) ||
            ExtensionShare._publicSite('https://$host/', reader: false).host !=
                host) {
          return null;
        }
        final file = ExtensionAttachment._(
          id,
          name,
          version,
          host,
          fields.first,
          size,
        );
        return file.message == wire ? file : null;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static Future<ExtensionAttachment> describe(String script) async {
    final bytes = utf8.encode(script);
    if (bytes.length > maxBytes ||
        RegExp(
              r'^export default class\s+extends Extension\s*\{',
              multiLine: true,
            ).allMatches(script).length !=
            1 ||
        RegExp(r'[\x00\u202a-\u202e\u2066-\u2069]').hasMatch(script)) {
      throw _invalid;
    }
    final ext = ExtensionUtils.parseExtension(script);
    if (!ExtensionShare._allowed(ext)) throw _invalid;
    final website = ext.webSite.endsWith('/') ? ext.webSite : '${ext.webSite}/';
    final site = ExtensionShare._publicSite(website, reader: false);
    if (ext.package.startsWith('urlsource.custom.')) {
      final matches = RegExp(
        r'^const sourceUrl = ("[^\r\n]+");\r?$',
        multiLine: true,
      ).allMatches(script);
      if (matches.length != 1) throw _invalid;
      final address = jsonDecode(matches.single[1]!);
      if (address is! String ||
          ExtensionShare._publicSite(address, reader: false).origin !=
              site.origin ||
          customSourcePackage(address, ext.name) != ext.package) {
        throw _invalid;
      }
    }
    final file = ExtensionAttachment._(
      ext.package,
      ext.name,
      ext.version,
      site.host,
      sha256.convert(bytes).toString(),
      bytes.length,
    );
    if (read(file.message) == null) throw _invalid;
    // A shared file cannot impersonate a bundled extension on this device.
    final repo = await ExtensionRepository.fromAssets();
    final row = repo.entries
        .where(
          (r) =>
              (r['package'] as String).toLowerCase() ==
              ext.package.toLowerCase(),
        )
        .firstOrNull;
    if (row != null &&
        !await ExtensionApproval.matchesBundled(
          row,
          ext,
          script.replaceAll('\r\n', '\n'),
        )) {
      throw _invalid;
    }
    return file;
  }

  Future<void> install({
    required DiscoverCancellation cancellation,
    required Future<String> Function() download,
    required Future<bool> Function(String script) review,
  }) async {
    cancellation.throwIfCancelled();
    if (ExtensionUtils.packageExists(identifier)) {
      throw const ExtensionAlreadyInstalled();
    }
    final encoded = await download();
    cancellation.throwIfCancelled();
    if (encoded.length != ((size + 2) ~/ 3) * 4) throw _invalid;
    final bytes = base64.decode(encoded);
    if (bytes.length != size) throw _invalid;
    // describe recomputes the digest and every field before any review.
    final script = utf8.decode(bytes);
    try {
      if ((await describe(script)).message != message) throw _invalid;
    } catch (_) {
      throw _invalid;
    }
    cancellation.throwIfCancelled();
    if (!await review(script)) return;
    cancellation.throwIfCancelled();
    if (!ExtensionShare._allowed(ExtensionUtils.parseExtension(script))) {
      throw _invalid;
    }
    await ExtensionUtils.installValidatedScript(
      script,
      cancellation: cancellation,
      publicOnly: true,
      onlyIfAbsent: true,
      expectedDigest: null,
    );
  }
}
