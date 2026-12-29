class DetailWork {
  const DetailWork({
    required this.title,
    this.aliases = const [],
    this.id,
    this.anilistId,
    this.type,
    this.year,
    this.poster,
    this.caption = '',
  });

  final String title, caption;
  final List<String> aliases;
  final int? id, anilistId, year;
  final String? type, poster;

  /// Preserve provider ranking for ties and leave undated entries at the end.
  static Iterable<DetailWork> chronological(List<DetailWork> works) {
    final entries = works.indexed.toList()..sort((a, b) {
      final year = (a.$2.year ?? 9999).compareTo(b.$2.year ?? 9999);
      return year != 0 ? year : a.$1.compareTo(b.$1);
    });
    return entries.map((entry) => entry.$2);
  }

  static List<DetailWork> fromTmdb(
    Object? raw, {
    String? mediaType,
    int limit = 80,
  }) {
    if (raw is! List) return const [];
    final titles = <(String, int), DetailWork>{};
    for (final row in raw.whereType<Map<Object?, Object?>>()) {
      final id = row['id'];
      final type = row['media_type'] ?? mediaType;
      final name = text(row['title'] ?? row['name']);
      if (id is! int ||
          id <= 0 ||
          name.isEmpty ||
          row['adult'] == true ||
          (type != 'tv' && type != 'movie'))
        continue;
      final original = text(row['original_title'] ?? row['original_name']);
      final date = text(row['release_date'] ?? row['first_air_date']);
      final kind = type as String;
      titles.putIfAbsent(
        (kind, id),
        () => DetailWork(
          id: id,
          type: kind,
          title: name,
          aliases: [if (original.isNotEmpty && original != name) original],
          year: int.tryParse(date.split('-').first),
          poster: image(row['poster_path'], size: 'w342'),
          caption: text(row['character']),
        ),
      );
      if (titles.length >= limit) break;
    }
    return titles.values.toList(growable: false);
  }

  static String text(Object? value) => value is String ? value.trim() : '';

  static final _imagePath = RegExp(r'^/[A-Za-z0-9_.-]+$');
  static bool isImagePath(String path) => _imagePath.hasMatch(path);

  static String? image(Object? value, {String size = 'w780'}) {
    if (value is! String || !isImagePath(value)) return null;
    return 'https://image.tmdb.org/t/p/$size$value';
  }
}

class DetailMediaExtras {
  const DetailMediaExtras({
    this.backdrops = const [],
    this.posters = const [],
    this.related = const [],
  });

  final List<String> backdrops, posters;
  final List<DetailWork> related;
}

class DetailPerson {
  const DetailPerson({
    required this.name,
    required this.biography,
    required this.headshot,
    required this.works,
    this.born = '',
    this.birthplace = '',
  });

  final String name, biography, born, birthplace;
  final String? headshot;
  final List<DetailWork> works;
}
