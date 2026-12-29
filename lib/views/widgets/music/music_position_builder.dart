import 'package:flutter/widgets.dart';
import 'package:jiruhub/controllers/music_controller.dart';

/// Only the position-dependent controls follow playback ticks. A local drag
/// temporarily takes precedence so playback cannot move the thumb mid-seek.
class MusicPositionBuilder extends StatelessWidget {
  const MusicPositionBuilder({
    super.key,
    required this.player,
    required this.builder,
    this.preview,
  });

  final MusicController player;
  final ValueNotifier<double?>? preview;
  final Widget Function(double milliseconds) builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preview == null
        ? player.positionChanges
        : Listenable.merge([player.positionChanges, preview]),
    builder: (context, _) {
      final ms = preview?.value ?? player.position.inMilliseconds.toDouble();
      return builder(
        ms.clamp(0.0, player.duration.inMilliseconds.toDouble()).toDouble(),
      );
    },
  );
}
