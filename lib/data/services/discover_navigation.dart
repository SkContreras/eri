/// Destination IDs are opaque to the application. Preserve reserved
/// characters and namespace every detail by the source package.
class DiscoverNavigation {
  static bool valid(String? value) => value != null && value.trim().isNotEmpty;

  static String? detailLocation(String? package, String? url) =>
      !valid(package) || !valid(url) ? null : Uri(path: '/detail',
        queryParameters: {'package': package!, 'url': url!}).toString();

  static String searchLocation(String query, {bool animeOnly = false, int? animeId}) =>
      Uri(path: '/search', queryParameters: {
        'q': query,
        if (animeOnly || animeId != null && animeId > 0) 'type': 'anime',
        if (animeId != null && animeId > 0) 'animeId': animeId.toString(),
      }).toString();

  static String? sourceLocation(String? package, String query,
      {Map<String, List<String>> filters = const {}}) {
    if (!valid(package)) return null;
    return Uri(path: '/search_extension', queryParameters: {
      'package': package!, 'keyWord': query,
      for (final key in ['genre', 'year'])
        if (filters[key]?.length == 1 && valid(filters[key]!.single))
          key: filters[key]!.single,
    }).toString();
  }

  static String detailTag(String package, String url) =>
      detailLocation(package, url) ?? 'invalid-detail';

  static Map<String, List<String>> sourceFilters(Uri uri) => {
    for (final key in ['genre', 'year'])
      if (valid(uri.queryParameters[key])) key: [uri.queryParameters[key]!],
  };
}
