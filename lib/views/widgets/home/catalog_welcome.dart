import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';

/// A local cover while discovery is unavailable or disabled. No trailer,
/// palette extraction or additional request is needed to draw this screen.
class CatalogWelcome extends StatelessWidget {
  const CatalogWelcome({
    super.key,
    required this.hasSources,
    required this.onExplore,
  });

  final bool hasSources;
  final VoidCallback onExplore;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final host = Theme.of(context).colorScheme;
      final scheme = host.brightness == Brightness.dark ? host : const ColorScheme.dark();
      final compact = box.maxWidth < 750;
      final inset = compact ? 22.0 : 38.0;
      final ratio = MediaQuery.devicePixelRatioOf(context);
      final cacheWidth = (box.maxWidth * ratio / 256).ceil().clamp(2, 7).toInt() * 256;
      final title = hasSources ? 'home.explore-title' : 'home.sources-title';
      final label = hasSources ? 'search.discover' : 'extension.add-source.title';
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          children: [
            Positioned.fill(
              child: Image.asset(
                'assets/images/scene-example.webp',
                cacheWidth: cacheWidth,
                fit: BoxFit.cover,
                alignment: const Alignment(.55, .10),
                excludeFromSemantics: true,
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      scheme.surface.withValues(alpha: .98),
                      scheme.surface.withValues(alpha: .76),
                      scheme.surface.withValues(alpha: .06),
                    ],
                    stops: const [0, .32, .85],
                  ),
                ),
              ),
            ),
            Container(
              alignment: Alignment.bottomLeft,
              constraints: BoxConstraints(minHeight: (box.maxWidth * .32).clamp(245.0, 410.0).toDouble()),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white12),
                gradient: LinearGradient(
                  begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [Colors.transparent, scheme.surface.withValues(alpha: .58)],
                ),
              ),
              padding: EdgeInsets.all(inset),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: compact ? 430 : 625),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title.i18n, style: TextStyle(
                      color: Colors.white, fontSize: compact ? 33 : 49,
                      fontWeight: FontWeight.w800, height: 1.05, letterSpacing: -1.3,
                    )),
                    const SizedBox(height: 12),
                    Text((hasSources ? 'home.explore-hint' : 'home.sources-hint').i18n,
                      style: const TextStyle(fontSize: 16, height: 1.4, color: Colors.white)),
                    const SizedBox(height: 22),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary,
                        minimumSize: const Size(0, 46),
                        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      onPressed: onExplore,
                      icon: Icon(hasSources ? Icons.search_rounded : Icons.add_rounded),
                      label: Text(label.i18n),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
