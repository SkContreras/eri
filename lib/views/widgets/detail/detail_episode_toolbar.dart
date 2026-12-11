import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';

/// One episode header for both a source list and a unified catalog.
class DetailEpisodeToolbar extends StatelessWidget {
  const DetailEpisodeToolbar({
    super.key,
    required this.count,
    required this.summary,
    required this.controls,
    this.loading = false,
    this.onRetry,
    this.options,
  });

  final int count;
  final String summary;
  final List<Widget> controls;
  final bool loading;
  final VoidCallback? onRetry;
  final Widget? options;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final heading = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                'video.episodes'.i18n,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 27,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 11),
            DecoratedBox(
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .15),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                child: Text(
                  '$count',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
        if (summary.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            summary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFBBC6CF), fontSize: 13),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >= 900 &&
              MediaQuery.textScalerOf(context).scale(14) < 19;
          final actions = Wrap(
            alignment: wide ? WrapAlignment.end : WrapAlignment.start,
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: controls,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (wide)
                Row(
                  children: [
                    Flexible(child: heading),
                    const SizedBox(width: 18),
                    Expanded(flex: 2, child: actions),
                  ],
                )
              else ...[
                heading,
                const SizedBox(height: 12),
                actions,
              ],
              if (loading)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (onRetry != null)
                TextButton(
                  onPressed: onRetry,
                  child: Text('search.retry'.i18n),
                ),
              if (options != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: options,
                ),
            ],
          );
        },
      ),
    );
  }
}
