import 'package:jiruhub/models/extension.dart';

/// Destination IDs are opaque to the application. Preserve reserved
/// characters and namespace every detail by the source package.
class DiscoverNavigation {
  static bool valid(String? value) => value != null && value.trim().isNotEmpty;

  static String? detailLocation(String? package, String? url) =>
      !valid(package) || !valid(url)
      ? null
      : Uri(
          path: '/detail',
          queryParameters: {'package': package!, 'url': url!},
        ).toString();

  static String searchLocation(
    String query, {
    ExtensionType? type,
    int? mediaId,
  }) {
    final category = switch (type) {
      ExtensionType.bangumi => 'anime',
      ExtensionType.manga => 'manga',
      _ => null,
    };
    return Uri(
      path: '/search',
      queryParameters: {
        'q': query,
        if (category != null) 'type': category,
        if (category != null && mediaId != null && mediaId > 0)
          (type == ExtensionType.bangumi ? 'animeId' : 'mediaId'): mediaId
              .toString(),
      },
    ).toString();
  }

  static ({ExtensionType? type, int? mediaId}) searchTarget(Uri uri) {
    final params = uri.queryParameters;
    final animeId = int.tryParse(params['animeId'] ?? '');
    final type = switch (params['type']) {
      'anime' => ExtensionType.bangumi,
      'manga' => ExtensionType.manga,
      _ => animeId != null && animeId > 0 ? ExtensionType.bangumi : null,
    };
    final id = type == ExtensionType.manga
        ? int.tryParse(params['mediaId'] ?? '')
        : animeId;
    return (type: type, mediaId: id != null && id > 0 ? id : null);
  }

  static String? sourceLocation(
    String? package,
    String query, {
    Map<String, List<String>> filters = const {},
  }) {
    if (!valid(package)) return null;
    return Uri(
      path: '/search_extension',
      queryParameters: {
        'package': package!,
        'keyWord': query,
        for (final key in ['genre', 'year'])
          if (filters[key]?.length == 1 && valid(filters[key]!.single))
            key: filters[key]!.single,
      },
    ).toString();
  }

  static String detailTag(String package, String url) =>
      detailLocation(package, url) ?? 'invalid-detail';

  static Map<String, List<String>> sourceFilters(Uri uri) => {
    for (final key in ['genre', 'year'])
      if (valid(uri.queryParameters[key])) key: [uri.queryParameters[key]!],
  };
}
