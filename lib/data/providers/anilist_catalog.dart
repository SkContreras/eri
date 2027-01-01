import 'package:dio/dio.dart';
import 'package:jiruhub/models/extension.dart';

/// The local reader still has a separate comic catalogue and novel sources.
/// An AniList work has no extension destination until the user opens it.
enum DiscoverSection {
  all(null),
  anime(ExtensionType.bangumi),
  manga(ExtensionType.manga),
  comic(ExtensionType.manga),
  novel(ExtensionType.fikushon),
  movies(ExtensionType.bangumi);

  const DiscoverSection(this.type);
  final ExtensionType? type;
  bool get online => this != comic && this != novel;
  static DiscoverSection forType(ExtensionType? type) => switch (type) {
    ExtensionType.bangumi => anime,
    ExtensionType.manga => comic,
    ExtensionType.fikushon => novel,
    null => all,
  };
}

typedef DiscoverView = ({DiscoverSection section, bool bySource});
typedef AniListFilter = ({
  DiscoverSection section,
  int? id,
  String query,
  String? genre,
  int? year,
  String order,
  String? status,
  String? season,
});
typedef AniListWork = Map<dynamic, dynamic>;
typedef AniListPage = ({List<AniListWork> items, bool more});
typedef AniListLoader =
    Future<AniListPage> Function(AniListFilter, int, CancelToken);

abstract final class AniListCatalog {
  static const genres = [
    'Action',
    'Adventure',
    'Comedy',
    'Drama',
    'Ecchi',
    'Fantasy',
    'Horror',
    'Mahou Shoujo',
    'Mecha',
    'Music',
    'Mystery',
    'Psychological',
    'Romance',
    'Sci-Fi',
    'Slice of Life',
    'Sports',
    'Supernatural',
    'Thriller',
  ];
  static const query = r'''
query Discover($page:Int!, $type:MediaType, $formats:[MediaFormat], $search:String, $id:Int, $genre:String, $after:FuzzyDateInt, $before:FuzzyDateInt, $sort:[MediaSort], $status:MediaStatus, $season:MediaSeason) {
  Page(page:$page, perPage:30) {
    pageInfo { hasNextPage }
    media(type:$type, format_in:$formats, search:$search, id:$id, isAdult:false,
      genre:$genre, startDate_greater:$after, startDate_lesser:$before,
      sort:$sort, status:$status, season:$season) {
      id idMal type format isAdult status seasonYear episodes chapters
      title { romaji english native } synonyms startDate { year month day }
      bannerImage coverImage { extraLarge large }
    }
  }
}
''';

  static Map<String, dynamic> variables(AniListFilter filter, int page) {
    final term = filter.query.trim();
    final id = filter.id;
    final year = filter.year;
    final genre = filter.genre;
    final sort = switch (filter.order) {
      'popular' => 'POPULARITY_DESC',
      'newest' => 'START_DATE_DESC',
      'oldest' => 'START_DATE',
      _ => term.isEmpty ? 'TRENDING_DESC' : 'SEARCH_MATCH',
    };
    return {
      'page': page,
      if (filter.section.type == ExtensionType.bangumi) 'type': 'ANIME',
      if (filter.section == DiscoverSection.movies) 'formats': ['MOVIE'],
      if (filter.section == DiscoverSection.manga)
        'formats': ['MANGA', 'ONE_SHOT'],
      if (id != null) 'id': id else if (term.isNotEmpty) 'search': term,
      if (genre != null) 'genre': genre,
      if (year != null) ...{
        'after': year * 10000 - 1,
        'before': (year + 1) * 10000,
      },
      if (filter.status != null) 'status': filter.status,
      if (filter.season != null) 'season': filter.season,
      'sort': [if (id == null) sort, 'ID'],
    };
  }

  static String title(AniListWork item) {
    final names = item['title'];
    if (names is Map) {
      for (final key in ['romaji', 'english', 'native']) {
        final title = names[key];
        if (title is String && title.trim().isNotEmpty) return title.trim();
      }
    }
    return '';
  }

  static AniListPage parse(Object? data) {
    if (data is! Map ||
        data['media'] is! List ||
        data['pageInfo'] is! Map ||
        data['pageInfo']['hasNextPage'] is! bool) {
      throw const FormatException('Invalid AniList page');
    }
    final items = (data['media'] as List)
        .whereType<AniListWork>()
        .where(
          (row) =>
              row['id'] is int &&
              (row['id'] as int) > 0 &&
              row['isAdult'] == false &&
              (row['type'] == 'ANIME' || row['type'] == 'MANGA') &&
              title(row).isNotEmpty,
        )
        .toList();
    return (items: items, more: data['pageInfo']['hasNextPage'] as bool);
  }
}
