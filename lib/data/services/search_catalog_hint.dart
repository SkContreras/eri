import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/extension.dart';

/// Transient evidence from DiscoverIdentityIndex, not a tracking binding.
/// The current source version and official release must still be verified.
class SearchCatalogHint {
  SearchCatalogHint({required Extension source,required ExtensionListItem item,
    required this.releaseId,this.rootId,this.sourceIdentityConfirmed=true,
    Iterable<SearchCatalogHint> alternatives=const []})
    : package=source.package,version=source.version,url=item.url,
      listedTitle=item.title,releaseDate=item.releaseDate,
      reportedCount=item.episodeCount,reportedId=item.anilistId,
      artworkId=DiscoverIdentityIndex.artworkAniListId(item.cover),
      alternatives=List.unmodifiable(alternatives.take(24));

  final String package,version,url,listedTitle;
  final String? releaseDate;
  final int releaseId;
  final int? rootId,reportedCount,reportedId,artworkId;
  /// Discover supplies independent source evidence. A Home navigation hint
  /// may select an ID to look up, but must still corroborate the fresh playlist.
  final bool sourceIdentityConfirmed;
  final List<SearchCatalogHint> alternatives;

  bool applies(Extension? source,String destination,ExtensionDetail detail,
      {Iterable<int?> knownIds=const []}) {
    if(source==null||source.package!=package||source.version!=version||
        source.nsfw||source.type!=ExtensionType.bangumi||url!=destination||
        url.trim().isEmpty||releaseId<=0||listedTitle.trim().isEmpty)return false;
    final ids=[reportedId,artworkId,DiscoverIdentityIndex.artworkAniListId(detail.cover),...knownIds];
    return !ids.any((id)=>id!=null&&id>0&&id!=releaseId);
  }

  bool confirms(OfficialInstallment release,ExtensionDetail detail) =>
    release.id==releaseId&&release.regular&&release.exactTitle(listedTitle)&&
    release.exactTitle(detail.title)&&release.agreesWithDate(releaseDate)&&
    release.agreesWithCount(reportedCount);
}
