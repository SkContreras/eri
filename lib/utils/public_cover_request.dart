import 'package:jiruhub/utils/image_request_identity.dart';

/// Browsing artwork is a public request, not an authenticated episode request.
/// A strict allowlist also prevents credentials being forwarded on redirects.
/// Authenticated/credentialed image requests require a separate scoped loader.
class PublicCoverRequest {
  static Uri? _httpUri(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme) ||
        !uri.hasAuthority || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    return uri;
  }

  static String? url(String? value) =>
      _httpUri(value) == null ? null : value!.trim();

  /// One identity for the image, fallback list and sampled palette. Header
  /// spelling/order and rejected credentials cannot create duplicate requests.
  static String? cacheKey(String? target, Map<String, String>? source) {
    final address = url(target);
    if (address == null) return null;
    return imageRequestCacheKey(address, headers(address, source));
  }

  static Map<String, String>? headers(String? target, Map<String, String>? source) {
    final destination = _httpUri(target);
    if (destination == null || source == null || source.isEmpty) return null;
    final result = <String, String>{};
    for (final entry in source.entries) {
      final name = entry.key.toLowerCase().trim();
      final value = entry.value.trim();
      if (value.isEmpty || value.contains('\r') || value.contains('\n') ||
          value.contains('\u0000')) continue;
      switch (name) {
        case 'user-agent':
          result['User-Agent'] = value;
        case 'accept':
          result['Accept'] = value;
        case 'accept-language':
          result['Accept-Language'] = value;
        case 'referer':
        case 'origin':
          final origin = _httpUri(value);
          if (origin == null ||
              (origin.scheme == 'https' && destination.scheme == 'http')) continue;
          // Never send a page path, fragment, query string or embedded secret.
          result[name == 'origin' ? 'Origin' : 'Referer'] = origin.origin;
      }
    }
    return result.isEmpty ? null : result;
  }
}
