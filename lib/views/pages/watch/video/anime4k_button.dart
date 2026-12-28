import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';

/// A compact inline control, including in the narrow episode layout.
class Anime4KButton extends StatelessWidget {
  const Anime4KButton({super.key, required this.control, this.compact = false});

  final Anime4KControl control;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    return ListenableBuilder(
      listenable: control,
      builder: (context, _) {
        final active = control.active;
        final state = control.state;
        final size = control.rendered;
        final uhd = size == (width: 3840, height: 2160);
        final resolution = size == null ? '' : ' · ${size.width}×${size.height}';
        final pending =
            state == Anime4KState.preparing || state == Anime4KState.waiting;
        final hint = switch (state) {
          Anime4KState.off =>
            es
                ? 'Vídeo original · Activar Anime4K'
                : 'Original video · Enable Anime4K',
          Anime4KState.preparing =>
            es ? 'Preparando Anime4K' : 'Preparing Anime4K',
          Anime4KState.waiting =>
            es
                ? 'Esperando la textura · Volver al original'
                : 'Waiting for texture · Show original',
          Anime4KState.restore =>
            es
                ? 'Anime4K · Solo restauración · Volver al original'
                : 'Anime4K · Restore only · Show original',
          Anime4KState.upscale =>
            es
                ? 'Anime4K · Reescalado$resolution · Volver al original'
                : 'Anime4K · Upscaling$resolution · Show original',
          Anime4KState.unavailable =>
            es ? control.reason!.es : control.reason!.en,
        };
        final foreground = active ? const Color(0xff10212b) : Colors.white;
        final radius = BorderRadius.circular(6);
        return Tooltip(
          message: hint,
          waitDuration: const Duration(milliseconds: 400),
          child: Semantics(
            label: hint,
            button: true,
            toggled: active,
            enabled: control.canToggle,
            child: Material(
              color: active ? const Color(0xff75d9ea) : const Color(0x55000000),
              shape: RoundedRectangleBorder(
                borderRadius: radius,
                side: const BorderSide(color: Colors.white30),
              ),
              child: InkWell(
                borderRadius: radius,
                onTap: control.canToggle ? control.toggle : null,
                child: SizedBox(
                  width: compact ? 55 : 92,
                  height: 32,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: FittedBox(
                          child: Text(
                            compact ? '4K' : uhd ? '4K UHD' : 'Anime4K',
                            style: TextStyle(
                              color: foreground,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (pending)
                        const SizedBox.square(
                          dimension: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: Colors.white,
                          ),
                        )
                      else if (state == Anime4KState.unavailable)
                        const Text('×', style: TextStyle(color: Colors.white))
                      else
                        Container(
                          width: 19,
                          height: 11,
                          padding: const EdgeInsets.all(2),
                          alignment: active
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          decoration: BoxDecoration(
                            color: active ? foreground : Colors.white38,
                            borderRadius: radius,
                          ),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white,
                            ),
                            child: SizedBox.square(dimension: 7),
                          ),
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
  }
}
