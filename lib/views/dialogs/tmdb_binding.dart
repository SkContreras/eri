import 'package:flutter/widgets.dart';
import 'package:jiruhub/controllers/binding_search_controller.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:tmdb_api/tmdb_api.dart';

import 'binding_search_dialog.dart';

class TMDBBinding extends StatelessWidget {
  const TMDBBinding({super.key, required this.title});
  final String title;

  static BindingPage<BindingChoice> readPage(
    Map<String, dynamic> page,
    int number,
  ) {
    final choices = <BindingChoice>[];
    for (final row in page['results'] as List<Object?>) {
      if (row case {
        'id': final int id,
        'media_type': final String kind,
      } when id > 0 && (kind == 'tv' || kind == 'movie')) {
        final label =
            BindingChoice.text(row['name']) ??
            BindingChoice.text(row['title']) ??
            BindingChoice.text(row['original_title']) ??
            BindingChoice.text(row['original_name']);
        if (label == null) continue;
        final poster = BindingChoice.text(row['poster_path']);
        choices.add(
          BindingChoice(
            id,
            label,
            mediaType: kind,
            cover: poster == null
                ? null
                : TmdbApi.getImageUrl(
                    poster,
                    size: ImageSizes.POSTER_SIZE_HIGH,
                  ),
          ),
        );
      }
    }
    final total = page['total_pages'];
    return (
      items: choices,
      hasMore: total is int ? number < total : choices.isNotEmpty,
    );
  }

  @override
  Widget build(BuildContext context) => BindingSearchDialog(
    key: ValueKey(title),
    initialQuery: title,
    heading: 'detail.modify-tmdb-binding',
    loadPage: (query, page, token) async => readPage(
      await TmdbApi.search(query, page: page, cancelToken: token),
      page,
    ),
  );
}
