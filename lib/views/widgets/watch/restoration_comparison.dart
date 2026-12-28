import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/episode_video_viewport.dart';

/// Both episode players compare against the same live stream. A paused
/// frame stays paused and the saved profile does not change.
class RestorationComparison extends StatelessWidget {
  const RestorationComparison({super.key, required this.viewport});

  final EpisodeViewport viewport;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: viewport.comparison,
    builder: (context, value, _) {
      if (value == null) return const SizedBox.shrink();
      final es = Localizations.localeOf(context).languageCode == 'es';
      final label = value.original
          ? (es
                ? 'Original · Volver a ${value.effect}'
                : 'Original · Restore ${value.effect}')
          : (es
                ? '${value.effect} · Ver original'
                : '${value.effect} · View original');
      return IconButton(
        key: const ValueKey('episode-compare'),
        tooltip: [
          label,
          if (value.renderMs case final ms?)
            '${es ? 'Renderizado' : 'Rendering'} · ${ms.toStringAsFixed(1)} ms',
          if (value.dropped case final count?)
            '${es ? 'Fotogramas descartados' : 'Dropped frames'} · $count',
        ].join('\n'),
        color: Colors.white,
        icon: Icon(
          value.original ? Icons.visibility_off_outlined : Icons.compare,
          size: 20,
        ),
        onPressed: viewport.compare,
      );
    },
  );
}
