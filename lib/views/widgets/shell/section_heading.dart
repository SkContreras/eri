import 'package:flutter/material.dart';

/// Shared type scale for top-level destinations. Let the theme supply color
/// on Android, where the app can use a light surface.
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.label, {super.key, this.compact, this.maxLines = 2});

  final String label;
  final bool? compact;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final small = compact ?? (MediaQuery.sizeOf(context).width < 1000);
    return Semantics(
      header: true,
      child: Text(
        label,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
          fontSize: small ? 28 : 34,
          fontWeight: FontWeight.w800,
          letterSpacing: -.8,
          height: 1.12,
        ),
      ),
    );
  }
}
