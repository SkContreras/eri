import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Keep the index and the script from the same repository and revision.
/// A bundled fallback must never be mixed with an unverified remote script.
class ExtensionRepository {
  const ExtensionRepository(this.entries, {this.bundled = false});
  final List<Map<String, Object?>> entries;
  final bool bundled;

  static const official = JiruHubStorage.extensionRepository;
  static final _digest = RegExp(r'^[a-fA-F0-9]{64}$');

  static bool isOfficial(String url) =>
      url.toLowerCase() == official.toLowerCase();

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
      if (row.containsKey('sha256') &&
          (hash is! String || !_digest.hasMatch(hash))) {
        throw const FormatException('Invalid digest');
      }
    }
    return ExtensionRepository(entries, bundled: bundled);
  }

  static Future<ExtensionRepository> load(
    Dio client,
    String base,
    CancelToken token,
  ) async {
    try {
      final res = await client.get<String>(
        '$base/index.json',
        options: Options(responseType: ResponseType.plain),
        cancelToken: token,
      );
      return parse(res.data!, base);
    } catch (_) {
      if (token.isCancelled || !isOfficial(base)) rethrow;
      // Also covers older installations while the published index still lacks checksums.
      return parse(
        await rootBundle.loadString('index.json'),
        official,
        bundled: true,
      );
    }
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
