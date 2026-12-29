import 'package:flutter/material.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/pages/detail_page.dart';

/// Re-evaluate availability at the tap, including after a runtime reload.
Future<void> openFavorite(
  BuildContext context,
  Favorite item,
  FavoriteReleases releases,
) async {
  if (item.package == 'eri.anilist') {
    final id = int.tryParse(
      Uri.tryParse(item.url)?.pathSegments.lastOrNull ?? '',
    );
    await SearchPage.openWork(item.title, type: item.type, mediaId: id);
    return;
  }
  final target = await releases.availableDestination(item);
  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
  if (target != null) {
    await DetailPage.open(context, package: target.package, url: target.url);
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(item.title),
      content: Text('home.saved-season-unavailable'.i18n),
      actions: [
        TextButton(
          autofocus: isTvEdition,
          onPressed: () => Navigator.of(dialog).pop(),
          child: Text('common.close'.i18n),
        ),
      ],
    ),
  );
}
