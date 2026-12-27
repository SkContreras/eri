import 'package:jiruhub/services/media/preview_recovery.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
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
    !VanguardGuard.shared.protected &&
    !PreviewRecovery.shared.safeMode && (Platform.isLinux || Platform.isWindows) &&
    _applicationId == 'com.skcontreras.sameeri';

FutureOr<PreviewSession?> createDesktopPreviewSession(
    TrailerSource source, HomePerformanceProfile profile) {
  if (source == TrailerSource.youtube && profile.autoplay && embeddedYouTubeAvailable) {
    return WebViewCoreYouTubeHost.prepare(
      origin: 'https://$_applicationId', profile: profile,
    ).then((host) => PreviewSession(YouTubePreviewPlayer(host), surface: host.surface));
  }
  return null;
}

Future<PreviewSession> createDesktopMusicYouTubeSession() async {
  if (!embeddedYouTubeAvailable) throw UnsupportedError('YouTube player');
  final host = await WebViewCoreYouTubeHost.prepare(
    origin: 'https://$_applicationId',
    profile: HomePerformanceProfile.balanced,
    music: true,
  );
  return PreviewSession(YouTubePreviewPlayer(host), surface: host.surface);
}
