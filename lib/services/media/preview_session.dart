import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'mediakit_preview_player.dart';
import 'preview_player.dart';
import 'webview_core_youtube_host.dart';
import 'youtube_preview_player.dart';

/// The UI surface is separate from the playback contract.
class PreviewSession {
  const PreviewSession(this.player, {this.surface});
  final PreviewPlayer player;
  final Widget? surface;
}

typedef PreviewSessionFactory = FutureOr<PreviewSession?> Function(TrailerSource source, HomePerformanceProfile profile);

// A validation build must explicitly provide its installed desktop identity.
const _applicationId = String.fromEnvironment('SAMEERI_YOUTUBE_APP_ID');
bool get embeddedYouTubeAvailable =>
    (Platform.isLinux || Platform.isWindows) &&
    _applicationId == 'com.skcontreras.sameeri';

FutureOr<PreviewSession?> createDesktopPreviewSession(
    TrailerSource source, HomePerformanceProfile profile) {
  if (source == TrailerSource.youtube && profile.autoplay && embeddedYouTubeAvailable) {
    return WebViewCoreYouTubeHost.prepare(
      origin: 'https://$_applicationId', profile: profile,
    ).then((host) => PreviewSession(YouTubePreviewPlayer(host), surface: host.surface));
  }
  return createPreviewSession(source, profile);
}

PreviewSession? createPreviewSession(TrailerSource source, HomePerformanceProfile profile) {
  if (!profile.autoplay || source != TrailerSource.directVideo) return null;
  final player = MediaKitPreviewPlayer(profile: profile);
  return PreviewSession(player, surface: Video(
    controller: player.video, controls: NoVideoControls, fit: BoxFit.cover));
}
