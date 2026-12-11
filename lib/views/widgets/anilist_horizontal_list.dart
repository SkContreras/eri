import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/views/widgets/horizontal_list.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/views/pages/tracking/anilist_more_page.dart';

class AnilistHorizontalList extends StatefulWidget {
  const AnilistHorizontalList({
    super.key,
    required this.anilistType,
    required this.data,
  });
  final AnilistType anilistType;
  final Map<dynamic, dynamic> data;

  @override
  State<AnilistHorizontalList> createState() => _AnilistHorizontalListState();
}

class _AnilistHorizontalListState extends State<AnilistHorizontalList> {
  @override
  Widget build(BuildContext context) {
    final type = widget.anilistType;
    final Object? current = widget.data["CURRENT"];
    final entries = current is List<Object?> ? current : const <Object?>[];

    return HorizontalList(
      title: (type == AnilistType.anime)
          ? "common.anime".i18n
          : "common.manga".i18n,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final media = entry is Map<String, Object?> ? entry['media'] : null;
        if (media is! Map<String, Object?>) return null;
        final titles = media['title'];
        final title = titles is Map<String, Object?> ? titles['userPreferred'] : null;
        if (title is! String) return null;
        final artwork = media['coverImage'];
        final cover = artwork is Map<String, Object?> ? artwork['large'] : null;

        return GridItemTile(
          onTap: () {
            if (Platform.isAndroid) {
              Get.to(() => const SearchPage());
            } else {
              router.push("/search");
            }
            final c = Get.put(SearchPageController());
            c.search.value = title;
          },
          title: title,
          cover: cover is String ? cover : null,
        );
      },
      itemCount: entries.length,
      onClickMore: () {
        if (Platform.isAndroid) {
          Get.to(
            () => AnilistMorePage(
              anilistType: type,
            ),
          );
        } else {
          router.push(Uri(
            path: '/settings/anilist_more',
            queryParameters: {
              'type': type.index.toString(),
            },
          ).toString());
        }
      },
    );
  }
}
