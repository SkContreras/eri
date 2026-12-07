import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'preview_player.dart';

class MediaKitPreviewPlayer implements PreviewPlayer {
  MediaKitPreviewPlayer() : _player = Player() {
    video = VideoController(_player);
  }
  final Player _player;
  late final VideoController video;
  @override
  bool get playing => _player.state.playing;
  @override
  bool get hasFrame => (_player.state.width ?? 0) > 0;
  @override
  Stream<int?> get widthChanges => _player.stream.width;
  @override
  Stream<bool> get playingChanges => _player.stream.playing;
  @override
  Stream<bool> get completedChanges => _player.stream.completed;
  @override
  Stream<String> get errors => _player.stream.error;
  @override
  Future<void> open(TrailerAsset asset) async {
    if (asset.source != TrailerSource.directVideo) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
    await _player.open(Media(asset.reference));
  }
  @override
  Future<void> setMuted(bool muted) => _player.setVolume(muted ? 0 : 100);
  @override
  Future<void> togglePlayback() => _player.playOrPause();
  @override
  Future<void> dispose() => _player.dispose();
}
