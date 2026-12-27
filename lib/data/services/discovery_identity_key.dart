import 'dart:convert';

import 'package:crypto/crypto.dart';

const discoveryIdentityPrefix = 'sameeri.discovery.v3.rec.identity.';

/// Hive 2 stores a string key's UTF-8 byte count in one byte. Preserve valid
/// existing keys and the prefix used to revoke recommendation consent.
String discoveryIdentityKey(String package, String url) {
  final key = discoveryIdentityPrefix + jsonEncode([package, url]);
  final bytes = utf8.encode(key);
  if (bytes.length <= 255) return key;
  return '${discoveryIdentityPrefix}sha256.${sha256.convert(bytes)}';
}
