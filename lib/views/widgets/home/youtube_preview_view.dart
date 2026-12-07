import 'package:flutter/material.dart';

/// Existing external trailer action; embedding is intentionally not enabled.
class YouTubePreviewView extends StatelessWidget {
  const YouTubePreviewView({super.key, required this.opening, required this.onOpen});
  final bool opening;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    onPressed: opening ? null : onOpen,
    icon: const Icon(Icons.ondemand_video_rounded, color: Colors.white),
    label: Text(opening ? 'Buscando avance…' : 'Tráiler',
      style: const TextStyle(color: Colors.white)),
  );
}
