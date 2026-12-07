import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:url_launcher/url_launcher.dart';

/// External fallback. No stream extraction or embedded playback is enabled
/// until a platform-specific host passes the preview probe.
class YouTubePreviewPlayer {
  const YouTubePreviewPlayer();

  static const htmlAsset = 'assets/html/youtube_preview.html';

  Future<bool> openExternal(TrailerAsset asset) {
    if (asset.source != TrailerSource.youtube) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
    return launchUrl(Uri.https('www.youtube.com', '/watch', {'v': asset.reference}),
      mode: LaunchMode.externalApplication);
  }
}
