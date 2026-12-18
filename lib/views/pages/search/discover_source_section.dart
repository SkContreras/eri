import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:jiruhub/utils/i18n.dart';

import 'discover_glass_theme.dart';
import 'discover_motion.dart';

/// The header stays in the scroll view while the lazy grid folds away.
class DiscoverSourceSection extends StatelessWidget {
  const DiscoverSourceSection({
    super.key,
    required this.package,
    required this.name,
    required this.count,
    required this.inset,
    required this.expanded,
    required this.toggle,
    required this.open,
    required this.body,
  });

  final String package, name;
  final int count;
  final double inset;
  final bool expanded;
  final VoidCallback toggle, open;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final duration = DiscoverMotion.duration(
      context,
      const Duration(milliseconds: 250),
    );
    final action =
        (expanded ? 'search.collapse-source' : 'search.expand-source').i18n;
    final accent = Theme.of(context).colorScheme.primary;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: inset, vertical: 3),
            child: Material(
              color: Colors.transparent,
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                expanded: expanded,
                child: InkWell(
                  excludeFromSemantics: true,
                  canRequestFocus: false,
                  borderRadius: BorderRadius.circular(12),
                  onTap: toggle,
                  child: Row(
                    children: [
                      IconButton(
                        key: ValueKey('source-toggle-$package'),
                        tooltip: '$action · $name',
                        onPressed: toggle,
                        color: accent,
                        icon: AnimatedRotation(
                          duration: duration,
                          curve: DiscoverMotion.curve,
                          turns: expanded ? .25 : 0,
                          child: const Icon(Icons.chevron_right_rounded),
                        ),
                      ),
                      Flexible(
                        child: Tooltip(
                          message: "${'search.open-source'.i18n} · $name",
                          child: TextButton(
                            onPressed: open,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                const Icon(
                                  Icons.arrow_outward_rounded,
                                  size: 15,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (count > 0) ...[
                        const SizedBox(width: 4),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: DiscoverGlassTheme.violet.withValues(
                              alpha: .15,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 2,
                            ),
                            child: Text(
                              '$count',
                              style: const TextStyle(
                                color: DiscoverGlassTheme.muted,
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Divider(height: 1, color: Colors.white12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        TweenAnimationBuilder<double>(
          duration: duration,
          curve: Curves.easeInOutCubic,
          tween: Tween(end: expanded ? 1.0 : 0.0),
          child: body,
          builder: (context, value, child) {
            if (value == 0) return const SliverToBoxAdapter();
            return SliverIgnorePointer(
              ignoring: !expanded,
              sliver: SliverClipRect(
                clipBehavior: value == 1 ? Clip.none : Clip.hardEdge,
                sliver: _Reveal(
                  fraction: value,
                  child: SliverOpacity(
                    opacity: Curves.easeOut.transform(value),
                    sliver: child!,
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Animate scroll geometry, never card sizes or grid delegate child counts.
/// At zero the parent removes the entire grid, including its cache extent.
class _Reveal extends SingleChildRenderObjectWidget {
  const _Reveal({required this.fraction, required super.child});
  final double fraction;

  @override
  _RenderReveal createRenderObject(BuildContext context) =>
      _RenderReveal(fraction);

  @override
  void updateRenderObject(BuildContext context, _RenderReveal renderObject) {
    renderObject.fraction = fraction;
  }
}

class _RenderReveal extends RenderProxySliver {
  _RenderReveal(this._fraction);
  double _fraction;
  set fraction(double value) {
    if (_fraction == value) return;
    _fraction = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    final full = geometry!;
    if (_fraction == 1 || full.scrollOffsetCorrection != null) return;
    // Only the first screenful needs animating, even in a very long section.
    final extent =
        math.min(full.scrollExtent, constraints.viewportMainAxisExtent) *
        _fraction;
    geometry = SliverGeometry(
      scrollExtent: extent,
      maxPaintExtent: extent,
      paintExtent: calculatePaintOffset(constraints, from: 0, to: extent),
      cacheExtent: calculateCacheOffset(constraints, from: 0, to: extent),
      hasVisualOverflow: true,
    );
  }
}
