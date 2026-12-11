import 'package:flutter/material.dart';

/// Recommendation actions stay together, including when only renewal is useful.
class FeaturedFeedbackControls extends StatelessWidget {
  const FeaturedFeedbackControls({
    super.key,
    this.onFeedback,
    this.onRefresh,
    this.refreshing = false,
  });

  final ValueChanged<String>? onFeedback;
  final VoidCallback? onRefresh;
  final bool refreshing;

  @override
  Widget build(BuildContext context) {
    if (onFeedback == null && onRefresh == null) return const SizedBox.shrink();

    Widget action({
      required String id,
      required String label,
      required IconData icon,
      required VoidCallback? onPressed,
    }) => IconButton(
      key: ValueKey('home-feedback-$id'),
      tooltip: label,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      onPressed: onPressed,
      icon: Icon(icon, size: 22),
    );

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          if (onFeedback != null) ...[
            action(
              id: 'hide',
              label: 'No me interesa',
              icon: Icons.thumb_down_outlined,
              onPressed: () => onFeedback!('hide'),
            ),
            action(
              id: 'later',
              label: 'Ocultar temporalmente',
              icon: Icons.visibility_off_outlined,
              onPressed: () => onFeedback!('later'),
            ),
            action(
              id: 'similar',
              label: 'Más como este',
              icon: Icons.thumb_up_outlined,
              onPressed: () => onFeedback!('similar'),
            ),
          ],
          if (onRefresh != null)
            action(
              id: 'refresh',
              label: refreshing
                  ? 'Renovando recomendaciones…'
                  : 'Renovar recomendaciones',
              icon: Icons.refresh_rounded,
              onPressed: refreshing ? null : onRefresh,
            ),
        ],
      ),
    );
  }
}
