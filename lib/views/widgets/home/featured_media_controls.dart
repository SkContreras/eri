import 'package:flutter/material.dart';

class FeaturedMediaControls extends StatelessWidget {
  const FeaturedMediaControls({super.key, required this.playing, required this.muted,
    required this.onPlayback, required this.onMute, required this.onSkip});
  final bool playing, muted;
  final VoidCallback onPlayback, onMute, onSkip;

  @override
  Widget build(BuildContext context) => Row(children: [
    _round(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      playing ? 'Pausar' : 'Reproducir', onPlayback),
    const SizedBox(width: 10),
    _round(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      muted ? 'Activar sonido' : 'Silenciar', onMute),
    const SizedBox(width: 10),
    _round(Icons.skip_next_rounded, 'Omitir avance', onSkip),
  ]);

  Widget _round(IconData i, String label, VoidCallback f) => Tooltip(
    message: label,
    child: Material(type: MaterialType.transparency, child: InkWell(onTap: f, borderRadius: BorderRadius.circular(23), child: Container(
      width: 46, height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle, color: Colors.black.withOpacity(.45),
        border: Border.all(color: Colors.white.withOpacity(.25)),
      ),
      child: Icon(i, size: 22, color: Colors.white),
    ))),
  );
}
