import 'package:jiruhub/utils/i18n.dart';
import 'package:flutter/material.dart';

class HomeSectionHeader extends StatelessWidget {
  const HomeSectionHeader({super.key, required this.label, required this.title,
    required this.accent, required this.onMore});
  final String label, title;
  final Color accent;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Expanded(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.white54,
            fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 2)),
          const SizedBox(height: 4),
          Text(title, style: const TextStyle(color: Colors.white,
            fontSize: 26, fontWeight: FontWeight.w800)),
        ],
      )),
      TextButton(onPressed: onMore, child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('home.view-all'.i18n, style: const TextStyle(color: Colors.white70)),
          Icon(Icons.chevron_right_rounded, color: accent, size: 22),
        ],
      )),
    ],
  );
}
