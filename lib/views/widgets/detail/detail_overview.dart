import 'package:flutter/material.dart';
import 'package:jiruhub/utils/anime_synopsis.dart';
import 'package:jiruhub/utils/catalog_labels.dart';
import 'package:get/get.dart';
import 'package:jiruhub/views/widgets/detail/detail_artwork.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/utils/i18n.dart';

class DetailOverView extends StatelessWidget {
  const DetailOverView({
    super.key,
    this.tag,
  });

  final String? tag;

  @override
  Widget build(BuildContext context) {
    final c = Get.find<DetailPageController>(tag: tag);
    return Padding(
      padding: const EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Obx(() {
              final paths = DetailArtwork.backdrops(c.tmdbDetail);
              if (paths.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'tmdb.backdrops'.i18n,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontSize: 18,
                    ),
                  ),
                  const SizedBox(height: 20),
                  DetailBackdropStrip(paths: paths, height: 160),
                  const SizedBox(height: 20),
                ],
              );
            }),
            Obx(
              () => SelectableText(
                AnimeSynopsis.select([c.tmdbDetail?.overview, c.detail?.desc], spanish: Localizations.localeOf(context).languageCode == 'es'),
                style: const TextStyle(
                  height: 2,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Obx(
              () {
                if (c.tmdbDetail == null) {
                  return const SizedBox();
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'detail.additional-info'.i18n,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      "${'tmdb.status'.i18n}: ${CatalogLabels.status(c.tmdbDetail!.status, Localizations.localeOf(context).languageCode == 'es')}",
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "${'tmdb.genres'.i18n}: ${CatalogLabels.genres(c.tmdbDetail!.genres, Localizations.localeOf(context).languageCode == 'es')}",
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "${'tmdb.languages'.i18n}: ${c.tmdbDetail!.languages.join(', ')}",
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "${'tmdb.release-date'.i18n}: ${c.tmdbDetail!.releaseDate}",
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "${'tmdb.original-title'.i18n}: ${c.tmdbDetail!.originalTitle}",
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "${'tmdb.runtime'.i18n}: ${c.tmdbDetail!.runtime}",
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                );
              },
            )
          ],
        ),
      ),
    );
  }
}
