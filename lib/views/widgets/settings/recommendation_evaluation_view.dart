import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/recommendation_diagnostics.dart';
import 'package:jiruhub/data/services/recommendation_evaluation.dart';

class RecommendationEvaluationView extends StatelessWidget {
  const RecommendationEvaluationView({
    super.key,
    required this.snapshot,
    required this.report,
    required this.interactions,
    this.spanish = true,
  });
  final RecommendationDiagnosticSnapshot snapshot;
  final RecommendationHoldoutReport report;
  final Map<Object?, Object?> interactions;
  final bool spanish;

  String t(String es, String en) => spanish ? es : en;
  String metric(double? value) =>
      value == null ? '—' : value.toStringAsFixed(3);

  @override
  Widget build(BuildContext context) {
    Widget cell(String text, {bool heading = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
      child: Text(
        text,
        style: heading ? const TextStyle(fontWeight: FontWeight.bold) : null,
      ),
    );
    final reasonLabels = {
      'liked_seed': t('Porque te gustó…', 'Because you liked…'),
      'interest_seed': t('Por tu interés…', 'Based on your interest…'),
      'discover': t('Para descubrir', 'To discover'),
      'sequel': t('Siguiente temporada', 'Next season'),
      'recent': t('Estreno reciente', 'Recent release'),
      'trending': t('En tendencia', 'Trending'),
    };
    int counter(Object? row, String action) =>
        row is Map && row[action] is int ? row[action] as int : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          t(
            '${snapshot.recognizedTitles} de ${snapshot.totalTitles} títulos reconocidos.',
            '${snapshot.recognizedTitles} of ${snapshot.totalTitles} titles recognized.',
          ),
        ),
        const SizedBox(height: 10),
        Text(
          t(
            'Se retiran hasta tres animes recientes con nota de 8 o más del perfil y se intenta recuperarlos entre los primeros diez resultados. Todas las variantes usan el mismo catálogo actual. Esta prueba es retrospectiva; no mide preferencias futuras ni la capacidad de encontrar candidatos nuevos.',
            'Up to three recently rated titles with a score of 8 or higher are removed from the profile, then ranked among the top ten. Every variant uses the same current catalog. This retrospective test does not measure future preferences or retrieval of new candidates.',
          ),
        ),
        const SizedBox(height: 10),
        Text(
          t(
            '${report.targetIds.length} títulos reservados · ${report.trainingSeeds} señales para entrenar · ${report.candidateCount} candidatos',
            '${report.targetIds.length} held-out titles · ${report.trainingSeeds} training signals · ${report.candidateCount} candidates',
          ),
        ),
        if (!report.sufficientData)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              t(
                'Aún faltan datos: se necesita al menos una valoración reciente de 8 o más con anime reconocido y dos señales adicionales y al menos veinte candidatos. Las métricas quedan sin calcular.',
                'More data is needed: at least one recognized title rated 8 or higher and two additional signals and at least twenty candidates. Metrics remain unavailable.',
              ),
            ),
          ),
        if (report.sufficientData) ...[
          Table(
            columnWidths: const {0: FlexColumnWidth(3)},
            children: [
              TableRow(
                children: [
                  cell(t('Configuración', 'Configuration'), heading: true),
                  cell('Hit@10', heading: true),
                  cell('Recall@10', heading: true),
                  cell('nDCG@10', heading: true),
                ],
              ),
              for (final entry in report.metrics.entries)
                TableRow(
                  children: [
                    cell(entry.key),
                    cell(metric(entry.value.hitAt10)),
                    cell(metric(entry.value.recallAt10)),
                    cell(metric(entry.value.ndcgAt10)),
                  ],
                ),
            ],
          ),
          Text(
            t(
              'Hit@10 vale 1 si recupera algún título; recall mide qué proporción recupera y nDCG premia que aparezcan antes. «Guardados fuertes, sin rechazo» compara esos pesos, no reproduce una versión histórica completa del algoritmo.',
              'Hit@10 is 1 when any held-out title is recovered; recall measures the share recovered and nDCG rewards earlier positions. The strong-saved, no-rejection variant compares those weights, not a complete historical algorithm.',
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          t('Interacciones locales', 'Local interactions'),
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        Text(
          t(
            'Contadores por motivo, sin títulos ni URLs. No se envían a AniList.',
            'Counters by reason, without titles or URLs. Never sent to AniList.',
          ),
        ),
        Table(
          columnWidths: const {0: FlexColumnWidth(3)},
          children: [
            TableRow(
              children: [
                cell(t('Motivo', 'Reason'), heading: true),
                cell(t('Abrir', 'Open'), heading: true),
                cell(t('Dislike', 'Dislike'), heading: true),
                cell(t('Like', 'Like'), heading: true),
                cell(t('Ocultar', 'Hide'), heading: true),
              ],
            ),
            for (final entry in reasonLabels.entries)
              TableRow(
                children: [
                  cell(entry.value),
                  cell('${counter(interactions[entry.key], 'open')}'),
                  cell('${counter(interactions[entry.key], 'hide')}'),
                  cell('${counter(interactions[entry.key], 'similar')}'),
                  cell('${counter(interactions[entry.key], 'later')}'),
                ],
              ),
          ],
        ),
      ],
    );
  }
}
