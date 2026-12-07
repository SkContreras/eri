import 'package:media_kit/media_kit.dart';
import 'package:jiruhub/models/home_performance_profile.dart';

/// Select a real available track; null preserves MediaKit's automatic choice.
/// Resolution has precedence over frame rate. Unknown FPS is not a guarantee.
VideoTrack? selectPreviewTrack(Iterable<VideoTrack> tracks,
    HomePerformanceProfile profile) {
  final heightLimit = profile.previewResolution;
  final fpsLimit = profile.previewFps;
  if (heightLimit == null || fpsLimit == null) return null;
  final eligible = tracks.where((track) =>
    track.id != 'auto' && track.id != 'no' &&
    track.image != true && track.albumart != true &&
    (track.h ?? 0) > 0 && track.h! <= heightLimit).toList();
  if (eligible.isEmpty) return null;

  int fpsGroup(VideoTrack track) {
    final fps = track.fps;
    if (fps == null || !fps.isFinite || fps <= 0) return 1;
    return fps <= fpsLimit + 0.01 ? 0 : 2;
  }

  eligible.sort((a, b) {
    final group = fpsGroup(a).compareTo(fpsGroup(b));
    if (group != 0) return group;
    final height = b.h!.compareTo(a.h!);
    if (height != 0) return height;
    // When every known rate is above target, prefer the smaller excess.
    final rate = fpsGroup(a) == 2
      ? a.fps!.compareTo(b.fps!)
      : (b.fps ?? 0).compareTo(a.fps ?? 0);
    if (rate != 0) return rate;
    final preferred = (b.isDefault == true ? 1 : 0)
        .compareTo(a.isDefault == true ? 1 : 0);
    return preferred != 0 ? preferred : a.id.compareTo(b.id);
  });
  return eligible.first;
}
