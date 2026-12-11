import 'dart:convert';

import 'package:crypto/crypto.dart';

/// extended_image ignores headers unless an explicit cache key is supplied.
/// Hash the actual request context for both memory and disk caches; credentials
/// used by the separate reader loader must never appear in cache filenames.
/// Public artwork callers sanitize their headers before reaching this helper.
String imageRequestCacheKey(String url, Map<String, String>? headers) {
  final normalized = <String, List<String>>{};
  for (final entry in headers?.entries ?? const <MapEntry<String, String>>[]) {
    // HttpHeaders.add retains both values when keys differ only in case.
    // Preserve that ordering instead of collapsing different reader requests.
    (normalized[entry.key.toLowerCase()] ??= []).add(entry.value);
  }
  final names = normalized.keys.toList()..sort();
  final request = jsonEncode([
    url,
    for (final name in names) [name, normalized[name]],
  ]);
  return 'image-request-v2-${sha256.convert(utf8.encode(request))}';
}
