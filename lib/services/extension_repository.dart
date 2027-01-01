import 'package:jiruhub/edition.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Keep the index and the script from the same repository and revision.
/// A bundled fallback must never be mixed with an unverified remote script.
class ExtensionRepository {
  const ExtensionRepository._(
    this.entries, {
    required this.bundled,
    required this.officialIndex,
  });
  final bool officialIndex;
  final List<Map<String, Object?>> entries;
  final bool bundled;

  static const official = JiruHubStorage.extensionRepository;
  static final _digest = RegExp(r'^[a-fA-F0-9]{64}$');

  static bool isOfficial(String url) => !isStoreEdition && url == official;

  static ExtensionRepository parse(
    String json,
    String base, {
    bool bundled = false,
  }) {
    final data = jsonDecode(json);
    if (data is! List) throw const FormatException('Invalid index');
    final entries = data.whereType<Map<String, Object?>>().toList();
    final packages = <String>{};
    if (isOfficial(base) &&
        (entries.isEmpty || data.length != entries.length)) {
      throw const FormatException('Invalid official index');
    }
    for (final row in entries) {
      final package = row['package'], hash = row['sha256'];
      if (isOfficial(base) &&
          (package is! String ||
              !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]*$').hasMatch(package) ||
              !packages.add(package) ||
              row['url'] != '$official/extensions/$package.js' ||
              row['version'] is! String ||
              hash == null)) {
        throw const FormatException('Invalid official extension');
      }
      // Portable third-party indexes may use the same package-relative URLs
      // as UserRepository. Only resolve the exact conventional script path.
      if (!isOfficial(base) && package is String &&
          ExtensionUtils.validPackage(package) &&
          row['url'] == 'extensions/$package.js' &&
          row['sha256'] != null) {
        row['url'] = '${base.replaceFirst(RegExp(r'/$'), '')}/extensions/$package.js';
      }
      if (row.containsKey('sha256') &&
          (hash is! String || !_digest.hasMatch(hash))) {
        throw const FormatException('Invalid digest');
      }
    }
    return ExtensionRepository._(
      entries,
      bundled: bundled,
      officialIndex: isOfficial(base),
    );
  }

  static Future<ExtensionRepository> load(
    Dio client,
    String base,
    CancelToken token,
  ) async {
    if (isStoreEdition) return fromAssets();
    try {
      final res = await client.get<String>(
        '$base/index.json',
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 12),
        ),
        cancelToken: token,
      );
      return parse(res.data!, base);
    } catch (_) {
      if (token.isCancelled || !isOfficial(base)) rethrow;
      // Also covers older installations while the published index still lacks checksums.
      return fromAssets();
    }
  }

  static Future<ExtensionRepository> fromAssets() async =>
      isStoreEdition
      ? const ExtensionRepository._([], bundled: false, officialIndex: false)
      :
      parse(await rootBundle.loadString('index.json'), official, bundled: true);

  /// Without an HTTP client read the packaged script, never a remote copy.
  static Future<String> readScript(
    Map<String, Object?> row, {
    Dio? client,
  }) async {
    final package = row['package'] as String;
    final List<int> bytes;
    if (client == null) {
      final data = await rootBundle.load('extensions/$package.js');
      bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } else {
      final response = await client.get<List<int>>(
        row['url'] as String,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      bytes = response.data!;
    }
    return verifiedScript(
      package: package,
      version: row['version'] as String,
      digest: row['sha256'] as String,
      bytes: bytes,
      adult: row['nsfw'].toString() == 'true',
    );
  }

  /// Pasting the repository's raw URL must use the same verification and
  /// offline fallback as the install button.
  static Future<String> importUrl(Dio client, String url) async {
    final source = url.trim();
    if (!isStoreEdition && source.toLowerCase().startsWith(
      '$official/extensions/'.toLowerCase(),
    )) {
      final repo = await load(client, official, CancelToken());
      final row = repo.entries
          .where(
            (e) => (e['url'] as String).toLowerCase() == source.toLowerCase(),
          )
          .firstOrNull;
      if (row == null) {
        throw const FormatException('Unknown official extension');
      }
      return readScript(row, client: repo.bundled ? null : client);
    }
    return PublicSourcePage.readScript(source);
  }

  static String verifiedScript({
    required String package,
    required String version,
    required String digest,
    required List<int> bytes,
    required bool adult,
  }) {
    if (!_digest.hasMatch(digest) ||
        sha256.convert(bytes).toString() != digest.toLowerCase()) {
      throw const FormatException('Script checksum mismatch');
    }
    final script = utf8.decode(bytes);
    final metadata = ExtensionUtils.parseExtension(script);
    if (metadata.package != package ||
        metadata.version != version ||
        metadata.nsfw != adult ||
        ExtensionUtils.internalPackage(metadata.package)) {
      throw const FormatException('Script metadata mismatch');
    }
    return script;
  }
}
