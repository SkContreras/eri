import 'package:flutter/material.dart';
import 'package:get/get.dart' show Obx;
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/data/providers/aniskip_provider.dart';
import 'package:jiruhub/services/media/episode_cues.dart';

class EpisodeCueControls extends StatelessWidget {
  const EpisodeCueControls({
    super.key,
    required this.controller,
    required this.es,
  });
  final VideoPlayerController controller;
  final bool es;

  String t(String a, String b) => es ? a : b;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.runtime.extension.nsfw || c.segmented) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: c.cues,
      builder: (context, _) => Obx(() {
        if (!c.skipEnabled.value || c.browserPlaybackUrl.value != null) {
          return const SizedBox.shrink();
        }
        final status = switch (c.cues.status) {
          CueStatus.off || CueStatus.waiting || CueStatus.loading => null,
          CueStatus.ready => t('Saltos disponibles', 'Skips available'),
          CueStatus.unidentified => t(
            'No se pudo identificar el episodio',
            'No matching episode',
          ),
          CueStatus.missing => t(
            'No hay marcas para este episodio',
            'No timestamps for this episode',
          ),
          CueStatus.unavailable => t(
            'Servicio no disponible',
            'Service unavailable',
          ),
        };
        if (status == null) return const SizedBox.shrink();
        return Row(
          children: [
            const Icon(
              Icons.fast_forward_rounded,
              size: 17,
              color: Color(0xff8ba9be),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'AniSkip · $status',
                style: const TextStyle(fontSize: 12, color: Color(0xffb7c5ce)),
              ),
            ),
            if (c.cues.status == CueStatus.unavailable)
              TextButton(
                onPressed: c.retrySkips,
                child: Text(t('Reintentar', 'Retry')),
              ),
          ],
        );
      }),
    );
  }
}

/// Kept outside the player's fading controls so a first-time viewer can
/// discover both the skip action and how to stay for a post-credit scene.
class EpisodeSkipOverlay extends StatelessWidget {
  const EpisodeSkipOverlay({
    super.key,
    required this.cues,
    required this.es,
    required this.onSkip,
    required this.onNext,
  });
  final EpisodeCues cues;
  final bool es;
  final VoidCallback onSkip, onNext;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: cues,
    builder: (context, _) {
      final active = cues.active;
      if (active == null) return const SizedBox.shrink();
      final intro = active.kind == SkipKind.opening;
      final remaining = cues.remaining;
      final suffix = remaining == null ? '' : ' · $remaining s';
      final label = intro
          ? (es ? 'Saltar introducción' : 'Skip intro')
          : (es ? 'Saltar créditos' : 'Skip credits');
      return LayoutBuilder(
        builder: (context, size) {
          final compact = size.maxHeight < 340;
          return Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                8,
                0,
                compact ? 8 : 20,
                compact ? 58 : 100,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Material(
                  elevation: 6,
                  borderRadius: BorderRadius.circular(15),
                  color: const Color(0xe909121c),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          key: const ValueKey('episode-skip'),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                          ),
                          onPressed: onSkip,
                          icon: const Icon(Icons.fast_forward_rounded),
                          label: Text(intro ? label + suffix : label),
                        ),
                        if (!intro && cues.nextAvailable) ...[
                          const SizedBox(width: 4),
                          FilledButton.icon(
                            key: const ValueKey('episode-next-cue'),
                            onPressed: onNext,
                            icon: const Icon(Icons.skip_next_rounded),
                            label: Text(
                              (es ? 'Capítulo siguiente' : 'Next episode') +
                                  suffix,
                            ),
                          ),
                        ],
                        if (remaining != null &&
                            size.maxWidth >= (intro ? 375 : 575))
                          TextButton.icon(
                            key: const ValueKey('episode-stay'),
                            onPressed: cues.stay,
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.close_rounded, size: 18),
                            label: Text(es ? 'Cancelar' : 'Cancel'),
                          )
                        else if (remaining != null)
                          IconButton(
                            key: const ValueKey('episode-stay'),
                            onPressed: cues.stay,
                            color: Colors.white,
                            tooltip: es
                                ? 'Cancelar y seguir viendo'
                                : 'Cancel and keep watching',
                            icon: const Icon(Icons.close_rounded),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}
