import 'package:jiruhub/utils/url_reader.dart';
import 'package:jiruhub/edition.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/custom_source.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/url_source_template.dart';

const _animeYtHome = 'https://animeyt.cc/';

String urlSourcePackage(String address) =>
    'urlsource.${sha256.convert(utf8.encode(address))}';

enum UrlSourceKind { catalog, media, page }

class UrlSourceImport {
  const UrlSourceImport({required this.script, required this.name,
    required this.package, required this.kind, required this.itemCount,
    this.replaces = const {}, this.existingDigest});

  final String script, name, package;
  final UrlSourceKind kind;
  final int itemCount;
  final Map<String, String> replaces;
  final String? existingDigest;

  bool get replacesScript => existingDigest != null &&
      existingDigest != sha256.convert(utf8.encode(script)).toString();
}

class UrlSourceImportException implements Exception {
  const UrlSourceImportException(this.code, {this.diagnostic});
  final String code;
  final String? diagnostic;
  @override
  String toString() => 'UrlSourceImportException: $code';
}

/// Recognizes a site independently of the pasted catalogue/detail path.
/// Unknown subdomains are deliberately not treated as official adapters.
String? urlSourceAdapterAsset(Uri uri) => UrlSourceTemplate.detect(uri).asset;

Uri normalizeUrlSource(String value) {
  var input = value.trim();
  if (input.length > 8192) {
    throw const UrlSourceImportException('invalid_url');
  }
  input = input.replaceFirstMapped(RegExp(r'^(https?)\\://', caseSensitive: false),
      (match) => '${match[1]}://');
  if (!input.contains('://') &&
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9.-]*\.[a-zA-Z]{2,}(?::\d+)?(?:[/?#]|$)').hasMatch(input)) {
    input = 'https://$input';
  }
  final uri = Uri.tryParse(input);
  if (uri == null || !const {'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty || uri.userInfo.isNotEmpty || uri.authority.contains('@') ||
      RegExp(r'[\s\\\x00-\x1F\x7F]').hasMatch(input)) {
    throw const UrlSourceImportException('invalid_url');
  }
  try {
    // Validate encoded UTF-8 before looking at template names or filenames.
    uri.pathSegments;
    if (uri.port <= 0 || uri.port > 65535) throw const FormatException();
    return uri.removeFragment().replace(path: uri.path.isEmpty ? '/' : uri.path);
  } on FormatException {
    throw const UrlSourceImportException('invalid_url');
  }
}

Future<String> resolveUrlSourceScript(String url, String fallback) async {
  if (isStoreEdition) return fallback;
  final uri = normalizeUrlSource(url);
  final template = UrlSourceTemplate.detect(uri);
  final asset = template.asset;
  if (asset == null) return fallback;
  final adapter = await rootBundle.loadString(asset);
  // Keep the identifier used by the previously supported AnimeYT importer.
  return template == UrlSourceTemplate.animeYt
      ? adapter.replaceFirst(
          RegExp(r'^// @package\s+animeyt\.cc(?=\r?$)', multiLine: true),
          '// @package ${urlSourcePackage(_animeYtHome)}')
      : adapter;
}

typedef UrlSourceProbe = Future<List<ExtensionListItem>> Function(
    Extension extension, String script, DiscoverCancellation cancellation);

bool _unchangedLegacyPlaceholder(String script) {
  final match = RegExp(r'^const url = ("[^\r\n]+");$', multiLine: true).firstMatch(script);
  if (match == null) return false;
  try {
    final address = jsonDecode(match[1]!) as String;
    return script == buildUrlSourceScript(address,
        name: ExtensionUtils.parseExtension(script).name);
  } catch (_) { return false; }
}

/// Builds the local adapter without visiting a site or running any code.
/// Callers must still preflight a public catalog before installation.
Future<String> renderUrlSource(Uri uri, {String name = '', String? customCode,
    bool includeDesktopRules = true}) async {
    final custom = customCode != null;
    final choice = custom ? UrlSourceTemplate.web : UrlSourceTemplate.detect(uri);
    final direct = choice.direct;
    final asset = choice.asset;
    final fallback = buildUrlSourceScript(uri.toString(), name: name);
    var script = asset == null || direct ? fallback : await resolveUrlSourceScript(uri.toString(), fallback);
    if (!direct && asset == null) {
      // Creator files are portable and never embed unrelated desktop site rules.
      final template = await loadUrlReader(includeDesktopRules: !custom && includeDesktopRules);
      final metadata = ExtensionUtils.parseExtension(fallback);
      final values = <String, String>{
        '__ERI_SOURCE_URL__': uri.toString(),
        '__ERI_SOURCE_NAME__': name.trim().isEmpty ? '' : metadata.name,
      };
      final header = fallback.substring(0,
          fallback.indexOf('// ==/JiruHubExtension==') + '// ==/JiruHubExtension=='.length);
      final reader = template.replaceAllMapped(RegExp(r'__ERI_SOURCE_(?:URL|NAME)__'),
          (match) => jsonEncode(values[match[0]]!).replaceAll('@', r'\u0040'));
      if (custom) {
        final package = customSourcePackage(uri.toString(), metadata.name);
        if (ExtensionUtils.packageExists(package)) {
          throw const UrlSourceImportException('duplicate');
        }
        try {
          script = composeCustomSource(
              header.replaceFirst('// @package ${metadata.package}', '// @package $package'),
              reader, customCode);
        } on FormatException {
          throw const UrlSourceImportException('invalid_code');
        }
      } else {
        script = '$header\n\n$reader';
      }
    } else if (!direct && name.trim().isNotEmpty) {
      final display = ExtensionUtils.parseExtension(fallback).name;
      script = script.replaceFirst(RegExp(r'^// @name\s+[^\r\n]+', multiLine: true),
          '// @name $display');
    }
    return script;
}

String catalogSourceIdentity(Uri uri, String script) {
    final canonical = Uri(scheme: 'https', host: uri.host,
        port: uri.hasPort ? uri.port : null, path: '/').toString();
    return script.replaceFirst(RegExp(r'^// @package\s+[^\r\n]+', multiLine: true),
        '// @package ${urlSourcePackage(canonical)}');
}

/// The injectable probe lets import decisions be tested without a network or
/// native VM. Production uses the same runtime as Search and the detail page.
class UrlSourceImporter {
  const UrlSourceImporter({this.probe,
    this.timeout = const Duration(seconds: 20)});
  final UrlSourceProbe? probe;
  final Duration timeout;

  Future<UrlSourceImport> prepare(String url, {String name = '', String? customCode,
      DiscoverCancellation? cancellation}) async {
    final caller = cancellation ?? DiscoverCancellation();
    if (caller.cancelled) throw const UrlSourceImportException('cancelled');
    final uri = normalizeUrlSource(url);
    // A manual draft must test exactly the code shown by the editor.
    final custom = customCode != null;
    final choice = custom ? UrlSourceTemplate.web : UrlSourceTemplate.detect(uri);
    // The open-animation fixture is reserved for tests in the desktop edition.
    if (!isStoreEdition && choice == UrlSourceTemplate.openAnimation && probe == null) {
      throw const UrlSourceImportException('unsupported');
    }
    final direct = choice.direct;
    final asset = choice.asset;
    if (asset == null && RegExp(r'\.[cm]?js$', caseSensitive: false).hasMatch(uri.path)) {
      throw const UrlSourceImportException('unsupported');
    }
    var script = await renderUrlSource(uri, name: name, customCode: customCode);
    var extension = ExtensionUtils.parseExtension(script);
    final operation = DiscoverCancellation();
    var timedOut = false;
    final detach = caller.onCancel(operation.cancel);
    final timer = Timer(timeout, () {
      timedOut = true;
      operation.cancel(const UrlSourceImportException('timeout'));
    });
    try {
      final interrupted = Completer<List<ExtensionListItem>>();
      final cancelProbe = operation.onCancel((_) {
        if (!interrupted.isCompleted) {
          interrupted.completeError(UrlSourceImportException(timedOut ? 'timeout' : 'cancelled'));
        }
      });
      late final List<ExtensionListItem> items;
      try {
        items = direct
            ? [ExtensionListItem(title: extension.name, url: uri.toString())]
            : await Future.any([
                probe?.call(extension, script, operation) ??
                    _probeUrlSource(extension, script, operation, generic: asset == null, custom: custom),
                interrupted.future,
              ]);
      } finally { cancelProbe(); }
      if (caller.cancelled) throw const UrlSourceImportException('cancelled');
      if (timedOut) throw const UrlSourceImportException('timeout');
      final valid = items.where((item) =>
          item.title.trim().isNotEmpty && choice.acceptsItem(item.url)).toList(growable: false);
      if (valid.isEmpty) throw const UrlSourceImportException('empty_catalog');
      if (custom) {
        return UrlSourceImport(script: script, name: extension.name,
            package: extension.package, kind: UrlSourceKind.catalog, itemCount: valid.length);
      }
      final kind = direct ? UrlSourceKind.media :
          asset == null && valid.length == 1 && valid.single.url == uri.toString()
              ? UrlSourceKind.page : UrlSourceKind.catalog;
      if (kind == UrlSourceKind.catalog && asset == null) {
        // Different catalogue paths/locale queries update one site integration.
        // This identifier is independent of the URL actually requested.
        script = catalogSourceIdentity(uri, script);
        extension = ExtensionUtils.parseExtension(script);
      }
      // A link to GitHub or Commons must never migrate an unrelated saved
      // homepage there. Only aliases of the actual provider are eligible.
      final origins = asset == null ? {uri.origin} : {
        for (final host in choice.hosts)
          for (final scheme in ['https', 'http']) ...[
            '$scheme://$host',
            if (host == choice.hosts.first) '$scheme://www.$host',
          ],
      };
      final replaces = kind == UrlSourceKind.catalog
          ? await ExtensionUtils.legacyUrlSourcesFor(uri,
              except: extension.package, origins: origins,
              isGenerated: _unchangedLegacyPlaceholder)
          : const <String, String>{};
      final String? digest;
      try {
        digest = await ExtensionUtils.installedDigest(extension.package);
      } on FileSystemException {
        throw const UrlSourceImportException('install_failed');
      }
      if (caller.cancelled) throw const UrlSourceImportException('cancelled');
      if (timedOut) throw const UrlSourceImportException('timeout');
      return UrlSourceImport(script: script, name: extension.name, existingDigest: digest,
          package: extension.package, kind: kind, itemCount: valid.length,
          replaces: replaces);
    } on UrlSourceImportException { rethrow;
    } catch (error) {
      if (caller.cancelled) throw const UrlSourceImportException('cancelled');
      if (timedOut || error is TimeoutException) throw const UrlSourceImportException('timeout');
      final message = error.toString();
      if (message.contains('TimeoutException')) throw const UrlSourceImportException('timeout');
      if (message.contains('ERI_NO_PUBLIC_EPISODES')) {
        throw const UrlSourceImportException('no_episodes');
      }
      if (message.contains('SourcePageException: blocked') ||
          message.contains('ERI_ACCESS_BLOCKED') ||
          RegExp(r'\b(?:401|403|429)\b').hasMatch(message)) {
        throw const UrlSourceImportException('blocked');
      }
      if (message.contains('SourcePageException: unsupported') ||
          message.contains('ERI_UNSUPPORTED_PAGE')) {
        throw const UrlSourceImportException('unsupported');
      }
      if (custom && !message.contains('SourcePageException: network')) {
        // Offer the editor the first JS diagnostic, without a stack dump.
        final diagnostic = RegExp(r'\b(?:Syntax|Type|Reference|Range)?Error: [^\r\n]{1,200}')
            .firstMatch(message)?[0];
        if (diagnostic != null || message.contains('ERI_INVALID_METHODS') ||
            message.contains('Extension initialization failed')) {
          throw UrlSourceImportException('invalid_code',
              diagnostic: message.contains('ERI_INVALID_METHODS') ? null : diagnostic);
        }
      }
      throw const UrlSourceImportException('network');
    } finally { timer.cancel(); detach(); }
  }
}

Future<List<ExtensionListItem>> _probeUrlSource(Extension extension, String script,
    DiscoverCancellation cancellation, {required bool generic, required bool custom}) async {
  final runtime = ExtensionService.deferred(extension, script: script, publicOnly: custom);
  try {
    return await DiscoverRequestScheduler.shared.schedule(runtime, cancellation,
        () => generic ? runtime.probeUrlCatalog(custom: custom) : runtime.latest(1));
  } finally { unawaited(runtime.retire()); }
}

Future<UrlSourceImport> prepareUrlSource(String url, {String name = '',
    DiscoverCancellation? cancellation}) =>
    const UrlSourceImporter().prepare(url, name: name, cancellation: cancellation);

Future<void> installUrlSource(UrlSourceImport source,
    {DiscoverCancellation? cancellation}) async {
  if (cancellation?.cancelled == true) throw const UrlSourceImportException('cancelled');
  try {
    await ExtensionUtils.installValidatedScript(source.script,
        cancellation: cancellation, replaceLegacy: source.replaces,
        expectedDigest: source.existingDigest,
        publicOnly: source.package.startsWith('urlsource.custom.'),
        onlyIfAbsent: source.package.startsWith('urlsource.custom.'));
  } on ExtensionAlreadyInstalled {
    throw const UrlSourceImportException('duplicate');
  } catch (_) {
    throw UrlSourceImportException(cancellation?.cancelled == true ? 'cancelled' : 'install_failed');
  }
}

/// Keeps the persisted direct-link format stable. HTML registration must use
/// prepareUrlSource so a homepage is never accepted without catalog preflight.
String buildUrlSourceScript(String url, {String name = ''}) {
  final input = url.trim();
  final uri = Uri.tryParse(input);
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      RegExp(r'[\s\\\x00-\x1F\x7F]').hasMatch(input)) {
    throw const FormatException('Expected an HTTP or HTTPS URL.');
  }

  final origin = Uri(scheme: uri.scheme, host: uri.host, port: uri.port);
  final segment = uri.pathSegments.lastWhere(
    (part) => part.isNotEmpty,
    orElse: () => '',
  );
  final suggestedName = segment
      .replaceFirst(RegExp(r'\.(mp4|m3u8|html?)$', caseSensitive: false), '')
      .replaceAll(RegExp(r'[-_]+'), ' ');
  // Metadata is parsed as text, independently of the JavaScript runtime.
  final cleanedName = (name.trim().isEmpty ? suggestedName : name)
      .replaceAll('@', '＠')
      .replaceAll('==/', '＝＝/')
      .replaceAll(RegExp(r'[\x00-\x1F\x7F-\x9F\u2028\u2029]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final title = cleanedName.isEmpty
      ? uri.host
      : String.fromCharCodes(cleanedName.runes.take(100));

  final address = uri.toString();
  final package = urlSourcePackage(address);
  final extension = uri.path.toLowerCase().split('.').last;
  final type = switch (extension) {
    'mp4' => 'mp4',
    'm3u8' => 'hls',
    _ => 'browser',
  };
  String jsString(String value) => jsonEncode(value).replaceAll('@', r'\u0040');

  return '''
// ==JiruHubExtension==
// @name $title
// @package $package
// @version v0.1.0
// @author ERI
// @lang all
// @type bangumi
// @license MIT
// @webSite $origin
// ==/JiruHubExtension==

const title = ${jsString(title)};
const url = ${jsString(address)};

export default class extends Extension {
  async latest(page) {
    return Number(page) > 1 ? [] : [{ title, url, episodeCount: 1 }];
  }

  async search(query, page) {
    const words = query.trim().toLowerCase().split(/\\s+/);
    const text = (title + " " + url).toLowerCase();
    return words.every(word => text.includes(word)) ? this.latest(page) : [];
  }

  async detail() {
    return { title, episodes: [{ title: "URL", urls: [{ name: "1", url }] }] };
  }

  async watch() {
    return { type: "$type", url, headers: {} };
  }
}
''';
}
