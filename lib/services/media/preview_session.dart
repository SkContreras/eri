import 'package:flutter/widgets.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'mediakit_preview_player.dart';
import 'preview_player.dart';

/// The UI surface is separate from the playback contract.
class PreviewSession {
  const PreviewSession(this.player, {this.surface});
  final PreviewPlayer player;
  final Widget? surface;
}

typedef PreviewSessionFactory = PreviewSession? Function(TrailerSource source);

/// No embedded YouTube host has been validated yet; keep external fallback.
PreviewSession? createPreviewSession(TrailerSource source) {
  if (source != TrailerSource.directVideo) return null;
  final player = MediaKitPreviewPlayer();
  return PreviewSession(player, surface: Video(
    controller: player.video, controls: NoVideoControls, fit: BoxFit.cover));
}
