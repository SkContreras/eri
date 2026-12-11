import 'package:html/parser.dart' as html;
import 'package:jiruhub/data/providers/anime_discovery.dart';

class HomeCatalogPresentation {
  static Map<String, Uri> streamingLinks(Map media) {
    final streaming = <String, Uri>{};
    final links = media['externalLinks'];
    if (links is List) {
      for (final link in links.whereType<Map>()) {
        if (link['type'] != 'STREAMING') continue;
        final name = link['site'];
        final address = link['url'];
        if (name is! String || name.trim().isEmpty || address is! String) continue;
        final url = Uri.tryParse(address);
        if (url == null || url.scheme != 'https' || url.host.isEmpty ||
            url.userInfo.isNotEmpty) continue;
        streaming.putIfAbsent(name, () => url);
      }
    }
    return Map.unmodifiable(streaming);
  }

  /// AniList labels English, not Spanish, aliases. Prefer explicitly localized
  /// names when present, then English; do not guess the language of synonyms.
  static String title(Map media, Object? locale) {
    final language = (locale is String ? locale : '').toLowerCase().split(RegExp('[-_]')).first;
    final titles = media['title'];
    if (titles is Map) {
      final keys = switch (language) {
        'es' => ['spanish', 'es', 'english', 'userPreferred', 'romaji', 'native'],
        'en' => ['english', 'userPreferred', 'romaji', 'native'],
        'ja' => ['native', 'romaji', 'userPreferred', 'english'],
        _ => ['userPreferred', 'english', 'romaji', 'native'],
      };
      for (final key in keys) {
        final value = titles[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
    }
    return AnimeDiscovery.titles(media).firstOrNull ?? '';
  }

  static String overview(Object? value) {
    if (value is! String || value.isEmpty) return '';
    final spaced = value.replaceAll(RegExp(
      r'<\s*/?\s*(?:br|p|div|li|ul|ol|blockquote|h[1-6])\b[^>]*>',
      caseSensitive: false), ' ');
    final fragment = html.parseFragment(spaced);
    return fragment.nodes.map((node) => node.text ?? '').join()
        .replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}
