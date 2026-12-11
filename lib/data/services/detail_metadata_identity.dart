import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/models/extension.dart';

/// Reuses a locally corroborated Home identity as lookup evidence. It is still
/// revalidated against the fresh official release before publishing a graph.
abstract final class DetailMetadataIdentity {
  static int? homeId(
    Object? saved,
    ExtensionDetail detail, {
    int? linkedId,
    int? verifiedId,
  }) {
    if (saved is! Map<Object?, Object?>) return null;
    final id = HomeAnimeIdentity.positiveId(saved['id']);
    final aliases = saved['aliases'];
    if (id == null ||
        aliases is! List<Object?> ||
        !HomeAnimeIdentity.matchesTitle(
          detail.title,
          aliases.whereType<String>(),
        )) {
      return null;
    }
    final artworkId = DiscoverIdentityIndex.artworkAniListId(detail.cover);
    if ([
      linkedId,
      verifiedId,
      artworkId,
    ].any((known) => known != null && known > 0 && known != id)) {
      return null;
    }
    return id;
  }
}
