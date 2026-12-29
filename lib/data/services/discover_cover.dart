import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

typedef CoverSource = ({String url, Map<String, String>? headers});

/// Plan one thumbnail request before mounting the image. Other candidates must
/// belong to the same verified release. Never probe images or open detail pages.
class DiscoverCover {
  const DiscoverCover(this.primary, this.fallback);

  final CoverSource primary;
  final CoverSource? fallback;

  static final _aniListSize = RegExp(
    r'/cover/(small|medium|large|extraLarge)/',
  );
  // Standard b/n artwork can have the same medium URL for both API sizes.
  // Only upgrade bx/nx files, or keep a large URL the source already gave us.
  static final _standardAniList = RegExp(r'/cover/(?:small|medium)/[bn][0-9]');
  static const _uuid = r'[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}';
  static final _mangaDex = RegExp(
    '^/covers/$_uuid/$_uuid'
    r'\.(?:png|jpg|jpeg|webp)\.(?:256|512)\.jpg$',
    caseSensitive: false,
  );
  static final _mangaDexSize = RegExp(r'\.(?:256|512)\.jpg$');
  static final _thumbnail = RegExp(
    r'-([0-9]{2,4})x[0-9]{2,4}\.(?:jpe?g|png|webp)$',
  );

  static DiscoverCover? select(
    Iterable<ExtensionListItem> items, {
    required int pixelWidth,
    required bool economy,
    String? verifiedCover,
  }) {
    CoverSource? original;
    CoverSource? alternate;
    for (final item in items) {
      final url = PublicCoverRequest.url(item.cover);
      if (url == null || url == original?.url) continue;
      final source = (
        url: url,
        headers: PublicCoverRequest.headers(url, item.headers),
      );
      if (original == null) {
        original = source;
      } else {
        alternate = source;
        break;
      }
    }

    // A size in the path is only used on known public CDNs. Preserve query
    // strings, signatures, and the original URL used by details and playback.
    CoverSource sized(CoverSource source) {
      final uri = Uri.parse(source.url);
      if (uri.scheme != 'https' ||
          uri.port != 443 ||
          uri.hasQuery ||
          uri.hasFragment) {
        return source;
      }
      var url = source.url;
      if (DiscoverIdentityIndex.artworkAniListId(url) != null) {
        final size = pixelWidth <= 100
            ? 'small'
            : economy ||
                  pixelWidth <= 230 ||
                  _standardAniList.hasMatch(uri.path)
            ? 'medium'
            : 'large';
        url = url.replaceFirst(_aniListSize, '/cover/$size/');
      } else if (!isStoreEdition &&
          uri.host == 'uploads.mangadex.org' &&
          _mangaDex.hasMatch(uri.path)) {
        final size = economy || pixelWidth <= 256 ? 256 : 512;
        url = url.replaceFirst(_mangaDexSize, '.$size.jpg');
      }
      return (url: url, headers: source.headers);
    }

    // Metadata can arrive after the first frame. Keep an existing full cover
    // stable unless the source explicitly advertises an undersized thumbnail.
    // Never forward a source's headers to a different provider.
    final official =
        verifiedCover != null &&
            DiscoverIdentityIndex.artworkAniListId(verifiedCover) != null
        ? (url: verifiedCover, headers: null)
        : null;
    if (original == null) {
      if (official == null) return null;
      final primary = sized(official);
      return DiscoverCover(
        primary,
        primary.url != official.url ? official : null,
      );
    }
    final primary = sized(original);
    if (primary.url != original.url) return DiscoverCover(primary, original);
    final other = official ?? alternate;
    if (other == null) return DiscoverCover(primary, null);
    final backup = sized(other);
    if (backup.url == primary.url) return DiscoverCover(primary, null);
    final pixels = _thumbnail.firstMatch(original.url)?.group(1);
    if (!economy && pixels != null && int.parse(pixels) < pixelWidth) {
      return DiscoverCover(backup, original);
    }
    return DiscoverCover(primary, backup);
  }
}
