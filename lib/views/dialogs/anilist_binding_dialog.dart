import 'package:flutter/widgets.dart';
import 'package:jiruhub/controllers/binding_search_controller.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';

import 'binding_search_dialog.dart';

class AnilistBindingDialog extends StatelessWidget {
  const AnilistBindingDialog({
    super.key,
    required this.title,
    required this.type,
  });
  final String title;
  final AnilistType type;

  static BindingPage<BindingChoice> readPage(Map<String, dynamic> page) {
    final choices = <BindingChoice>[];
    for (final row in page['media'] as List<Object?>) {
      if (row case {
        'id': final int id,
        'title': final Map<Object?, Object?> labels,
      } when id > 0) {
        final title =
            BindingChoice.text(labels['userPreferred']) ??
            BindingChoice.text(labels['romaji']) ??
            BindingChoice.text(labels['english']) ??
            BindingChoice.text(labels['native']);
        if (title == null) continue;
        final image = row['coverImage'];
        choices.add(
          BindingChoice(
            id,
            title,
            cover: image is Map<Object?, Object?>
                ? BindingChoice.text(image['large'])
                : null,
          ),
        );
      }
    }
    final info = page['pageInfo'];
    final next = info is Map<Object?, Object?> ? info['hasNextPage'] : null;
    return (items: choices, hasMore: next is bool ? next : choices.isNotEmpty);
  }

  @override
  Widget build(BuildContext context) => BindingSearchDialog(
    key: ValueKey((title, type)),
    initialQuery: title,
    heading: 'Anilist binding',
    loadPage: (query, page, token) async => readPage(
      await AniListProvider.bindingPage(
        searchString: query,
        type: type,
        page: page,
        cancelToken: token,
      ),
    ),
  );
}
