import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/shell/guide_topics.dart';

class HomePrivacyChoice extends StatelessWidget {
  const HomePrivacyChoice({
    super.key,
    required this.onChoice,
    required this.busy,
  });
  final ValueChanged<bool> onChoice;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final es = eriSpanish(context);
    final primary = Theme.of(context).colorScheme.primary;
    final review = OutlinedButton(
      onPressed: busy
          ? null
          : () async {
              final choice = await showDialog<bool>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: Text(
                    es
                        ? 'Recomendaciones y avances'
                        : 'Recommendations and previews',
                  ),
                  scrollable: true,
                  content: SizedBox(
                    width: 490,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          es
                              ? 'Al activar, permites el catálogo de AniList, los metadatos, los avances de YouTube y las imágenes de TMDB. Por defecto, los avances de Inicio y de las fichas se reproducen automáticamente con sonido.'
                              : 'Enabling allows the AniList catalog, metadata, YouTube previews and TMDB artwork. Home and detail previews autoplay with sound by default.',
                        ),
                        const SizedBox(height: 12),
                        Text(
                          es
                              ? 'AniList puede recibir hasta veinte títulos de tu historial y biblioteca, consultas de metadatos de identificadores conocidos y hasta tres géneros o etiquetas. Las recomendaciones usan hasta cinco títulos representativos, que cambian al renovar. Tus notas, progreso y contadores de clics se quedan en tu equipo.'
                              : 'AniList may receive up to twenty titles from your history and library, metadata requests for known IDs, and up to three genres or tags. Recommendations use up to five representative titles that change on refresh. Ratings, progress and click counts stay on this device.',
                        ),
                        const SizedBox(height: 12),
                        Text(
                          es
                              ? 'Jikan ayuda a encontrar avances. Si has configurado una credencial válida de TMDB, se consultan imágenes, logotipos y sinopsis por título y año.'
                              : 'Jikan helps find previews. With a valid TMDB key, artwork, logos and summaries are requested by title and year.',
                        ),
                        const SizedBox(height: 12),
                        Text(
                          es
                              ? 'Puedes cambiarlo en Ajustes → General → Avances y sonido. El perfil Económico desactiva los avances integrados. Si eliges «Ahora no», conservas tus preferencias actuales.'
                              : 'Change this under Settings → General → Previews and sound. Economy mode disables embedded previews. Choosing “Not now” keeps your current preferences.',
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(es ? 'Ahora no' : 'Not now'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(es ? 'Activar' : 'Enable'),
                    ),
                  ],
                ),
              );
              if (context.mounted && choice != null) onChoice(choice);
            },
      child: Text(es ? 'Ver opciones' : 'Review options'),
    );
    final buttons = Wrap(
      spacing: 6,
      children: [
        TextButton(
          onPressed: busy ? null : () => onChoice(false),
          child: Text(es ? 'Ahora no' : 'Not now'),
        ),
        review,
      ],
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          es ? 'Recomendaciones y avances' : 'Recommendations and previews',
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: Colors.white,
            fontSize: 15,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          es
              ? 'Tú decides si quieres compartir títulos con servicios externos.'
              : 'You choose whether to share titles with external services.',
          style: const TextStyle(
            color: Color(0xffbdc4da),
            fontSize: 13.5,
            height: 1.35,
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth < 810 ||
            MediaQuery.textScalerOf(context).scale(14) > 17;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
          decoration: BoxDecoration(
            color: const Color(0xff14192b),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (box.maxWidth > 450) ...[
                Icon(Icons.shield_outlined, color: primary, size: 24),
                const SizedBox(width: 14),
              ],
              if (compact)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [info, const SizedBox(height: 8), buttons],
                  ),
                )
              else ...[
                Expanded(child: info),
                const SizedBox(width: 12),
                buttons,
              ],
            ],
          ),
        );
      },
    );
  }
}
