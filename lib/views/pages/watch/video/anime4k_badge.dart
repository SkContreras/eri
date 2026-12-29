import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';

class Anime4KOutput extends StatelessWidget {
  const Anime4KOutput(this.control, {super.key});
  final Anime4KControl control;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: control,
    builder: (_, _) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 210),
      child: Anime4KBadge(status: control.status),
    ),
  );
}

/// Visible with the player controls, independently of the transient messages.
class Anime4KBadge extends StatelessWidget {
  const Anime4KBadge({super.key, required this.status});

  final Anime4KStatus status;

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final label = switch (status.mode) {
      Anime4KMode.off => es ? 'Desactivado' : 'Off',
      Anime4KMode.checking => es ? 'Preparando' : 'Preparing',
      Anime4KMode.restore => es ? 'Restauración' : 'Restore',
      Anime4KMode.detail => es ? 'Nitidez' : 'Detail',
      Anime4KMode.upscale => es ? 'Reescalado' : 'Upscale',
      Anime4KMode.noGpu => es ? 'Sin aceleración' : 'No acceleration',
      Anime4KMode.paused =>
        es ? 'Pausa por rendimiento' : 'Paused for performance',
      Anime4KMode.unavailable => es ? 'No disponible' : 'Unavailable',
    };
    final enabled = switch (status.mode) {
      Anime4KMode.restore || Anime4KMode.detail || Anime4KMode.upscale => true,
      _ => false,
    };
    final color = enabled ? const Color(0xff85f3e0) : Colors.white70;
    final resolution = enabled && status.height != null
        ? ' ${status.height}p'
        : '';
    final text = 'Anime4K · $label$resolution';
    return Tooltip(
      message: text,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xc4141b26),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: .45)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
