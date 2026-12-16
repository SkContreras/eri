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

  Future<void> _change(
    BuildContext context, {
    bool? enabled,
    bool? advance,
  }) async {
    if (enabled == true) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t('Activar AniSkip', 'Enable AniSkip')),
          content: Text(
            t(
              'Para localizar la introducción y los créditos, Eri enviará a AniSkip el identificador de MyAnimeList, el número y la duración del episodio. Puedes desactivarlo aquí en cualquier momento.',
              'To find the introduction and credits, Eri will send the MyAnimeList ID, episode number and runtime to AniSkip. You can disable this here at any time.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t('Cancelar', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('Activar', 'Enable')),
            ),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
    }
    try {
      await controller.configureSkipping(enabled: enabled, advance: advance);
    } catch (_) {
      if (context.mounted)
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              t('No se pudo guardar el ajuste.', 'Could not save the setting.'),
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.runtime.extension.nsfw || c.segmented) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: c.cues,
      builder: (context, _) => Obx(() {
        final enabled = c.skipEnabled.value;
        final web = c.browserPlaybackUrl.value != null;
        final status = web
            ? t(
                'Disponible con el reproductor integrado',
                'Available with the built-in player',
              )
            : switch (c.cues.status) {
                CueStatus.off => t(
                  'Saltar introducción y créditos',
                  'Skip intro and credits',
                ),
                CueStatus.waiting => t(
                  'Esperando la duración del video',
                  'Waiting for video duration',
                ),
                CueStatus.unidentified => t(
                  'Episodio sin identificar en MyAnimeList',
                  'No matching MyAnimeList episode',
                ),
                CueStatus.loading => t(
                  'Buscando intervalos…',
                  'Looking up timestamps…',
                ),
                CueStatus.ready => t('Saltos disponibles', 'Skips available'),
                CueStatus.missing => t(
                  'Sin intervalos para esta versión',
                  'No timestamps for this version',
                ),
                CueStatus.unavailable => t(
                  'AniSkip no disponible',
                  'AniSkip is unavailable',
                ),
              };
        return Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
              key: const ValueKey('episode-aniskip'),
              avatar: const Icon(Icons.fast_forward_rounded, size: 19),
              label: const Text('AniSkip'),
              selected: enabled,
              onSelected: web && !enabled
                  ? null
                  : (v) => _change(context, enabled: v),
            ),
            if (enabled && !web)
              FilterChip(
                key: const ValueKey('episode-auto-next'),
                selected: c.creditsAutoNext.value,
                label: Text(t('Siguiente en 5 s', 'Next in 5 s')),
                onSelected: (v) => _change(context, advance: v),
              ),
            Text(
              status,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: const Color(0xffb7c5ce)),
            ),
            if (c.cues.status == CueStatus.unavailable && !web)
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
                          label: Text(label),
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
                          if (remaining != null)
                            IconButton(
                              key: const ValueKey('episode-stay'),
                              onPressed: cues.cancelNext,
                              color: Colors.white,
                              tooltip: es
                                  ? 'Cancelar y seguir viendo'
                                  : 'Cancel and keep watching',
                              icon: const Icon(Icons.close_rounded),
                            ),
                        ],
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
