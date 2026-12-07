import 'dart:convert';

/// Personal, locally imported ratings. Never scrapes IMDb or sends user titles.
class ImdbRatingProvider {
  static const attribution = 'Information courtesy of IMDb (https://www.imdb.com). Used with permission.';

  static Map<int, double> parse(String json) {
    final data = jsonDecode(json);
    if (data is! List || data.length > 5000) {
      throw const FormatException('Expected at most 5000 explicitly mapped ratings.');
    }
    final result = <int, double>{};
    final imdbIds = <String>{};
    for (final row in data) {
      if (row is! Map) throw const FormatException('Invalid rating row.');
      final id = row['anilistId'];
      final imdb = row['imdbId'];
      final rating = row['rating'];
      if (id is! int || id <= 0 || imdb is! String ||
          !RegExp(r'^tt[0-9]{7,}$').hasMatch(imdb) ||
          rating is! num || !rating.isFinite || rating < 1 || rating > 10 ||
          result.containsKey(id) || !imdbIds.add(imdb)) {
        throw const FormatException('Invalid or ambiguous IMDb mapping.');
      }
      result[id] = rating.toDouble();
    }
    return result;
  }
}
