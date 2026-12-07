import 'package:flutter/widgets.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'mediakit_preview_player.dart';
import 'preview_player.dart';

/// The UI surface is separate from the playback contract.
class PreviewSession {
  const PreviewSession(this.player, {this.surface});
  final PreviewPlayer player;
  final Widget? surface;
}

typedef PreviewSessionFactory = PreviewSession? Function(TrailerSource source, HomePerformanceProfile profile);

/// Safety gate: user permission alone must not enable an unvalidated native host.
const embeddedYouTubeAvailable = false;

/// No embedded YouTube host has been validated yet; keep external fallback.
PreviewSession? createPreviewSession(TrailerSource source, HomePerformanceProfile profile) {
  if (!profile.autoplay || source != TrailerSource.directVideo) return null;
  final player = MediaKitPreviewPlayer(profile: profile);
  return PreviewSession(player, surface: Video(
    controller: player.video, controls: NoVideoControls, fit: BoxFit.cover));
}
