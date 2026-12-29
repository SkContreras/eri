import 'dart:ffi';
import 'dart:io';

import 'package:media_kit_video/media_kit_video.dart';

/// Progress reported by the rendering plugin for one Flutter texture.
/// The playhead and hwdec-current describe other stages of the pipeline.
class VideoOutputStatus {
  const VideoOutputStatus({
    required this.id,
    required this.delivered,
    this.budgetLimited = false,
  });

  final int id;
  final int delivered;
  final bool budgetLimited;

  // An absent entry, a retired ID, an older plugin and a software renderer
  // cannot establish that this output can run GLSL.
  static VideoOutputStatus? decode(int id, int value) {
    if (id <= 0 || value < 2) return null;
    return VideoOutputStatus(
      id: id,
      delivered: (value >> 1) - 1,
      budgetLimited: value.isOdd,
    );
  }

  static final _query = _load();

  static int Function(int)? _load() {
    if (!Platform.isWindows && !Platform.isLinux) return null;
    try {
      final library = Platform.isWindows
          ? DynamicLibrary.open(
              '${File(Platform.resolvedExecutable).parent.path}/media_kit_video_plugin.dll',
            )
          : DynamicLibrary.process();
      return library.lookupFunction<Int64 Function(Int64), int Function(int)>(
        'SameeriVideoOutputState',
      );
    } on ArgumentError {
      return null;
    }
  }

  static VideoOutputStatus? read(VideoController video) {
    final id = video.id.value;
    final query = _query;
    return id == null || id <= 0 || query == null
        ? null
        : decode(id, query(id));
  }
}
