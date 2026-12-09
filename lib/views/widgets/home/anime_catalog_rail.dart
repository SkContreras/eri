import 'package:flutter/material.dart';
import 'package:jiruhub/models/featured.dart';

class AnimeCatalogRail extends StatefulWidget {
  const AnimeCatalogRail({
    super.key,
    required this.title,
    required this.subtitle,
    required this.items,
    required this.onOpen,
  });

  final String title, subtitle;
  final List<Featured> items;
  final ValueChanged<Featured> onOpen;

  @override
  State<AnimeCatalogRail> createState() => _AnimeCatalogRailState();
}

class _AnimeCatalogRailState extends State<AnimeCatalogRail> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _move(int direction) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final position = _scroll.position;
    final target = (position.pixels + direction * position.viewportDimension * .85)
        .clamp(0.0, position.maxScrollExtent).toDouble();
    _scroll.animateTo(target, duration: const Duration(milliseconds: 240), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth < 600 ? 114.0 : 148.0;
      final posterHeight = width * 1.43;
      final scaler = MediaQuery.textScalerOf(context);
      final inherited = DefaultTextStyle.of(context).style;
      final titleStyle = inherited.merge(const TextStyle(
        color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600));
      final metaStyle = inherited.merge(const TextStyle(
        color: Colors.white60, fontSize: 12));
      double measured(String text, TextStyle style, int lines) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          locale: Localizations.maybeLocaleOf(context),
          maxLines: lines, ellipsis: '…',
        )..layout(maxWidth: width);
        final height = painter.height;
        painter.dispose();
        return height;
      }
      var textHeight = 0.0;
      for (final item in widget.items) {
        final height = measured(item.title, titleStyle, 2) +
            (item.meta.isEmpty ? 0.0 : measured(item.meta.first, metaStyle, 1));
        if (height > textHeight) textHeight = height;
      }
      final hasOverflow = widget.items.length * (width + 12) - 12 > constraints.maxWidth;
      return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.title, style: const TextStyle(
                    fontSize: 21, color: Colors.white, fontWeight: FontWeight.w700)),
                  Text(widget.subtitle, style: const TextStyle(color: Colors.white70)),
                ],
              )),
              if (hasOverflow) ...[
                IconButton(
                  tooltip: 'Ver anteriores',
                  onPressed: () => _move(-1),
                  icon: const Icon(Icons.chevron_left, color: Colors.white),
                ),
                IconButton(
                  tooltip: 'Ver más',
                  onPressed: () => _move(1),
                  icon: const Icon(Icons.chevron_right, color: Colors.white),
                ),
              ],
            ]),
            const SizedBox(height: 10),
            SizedBox(
              height: posterHeight + 6 + textHeight.ceilToDouble() + 8,
              child: ListView.separated(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                itemCount: widget.items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final item = widget.items[index];
                  final cover = item.cover;
                  const placeholder = ColoredBox(
                    color: Color(0xFF202638),
                    child: Center(child: Icon(Icons.movie_outlined, color: Colors.white54)),
                  );
                  return SizedBox(
                    width: width,
                    child: Tooltip(
                      message: item.title,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => widget.onOpen(item),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  width: width,
                                  height: posterHeight,
                                  child: cover == null || cover.isEmpty
                                      ? placeholder
                                      : Image.network(cover, fit: BoxFit.cover, cacheWidth: 320,
                                          excludeFromSemantics: true,
                                          errorBuilder: (_, __, ___) => placeholder),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: titleStyle),
                              if (item.meta.isNotEmpty)
                                Text(item.meta.first, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: metaStyle),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    });
  }
}
