import 'package:flutter/material.dart';

import 'discover_glass_theme.dart';
import 'discover_effects.dart';
import 'discover_lighting.dart';

/// One finite transition per mounted poster. No repeating animation,
/// staggered reveal, timers on scroll, or layout-affecting transforms.
abstract final class DiscoverMotion {
  static const enter = Duration(milliseconds: 180);
  static const leave = Duration(milliseconds: 160);
  static const press = Duration(milliseconds: 90);
  static const control = Duration(milliseconds: 150);
  static const curve = Curves.easeOutCubic;
  static const maximumZoom = 1.028;

  static bool enabled(BuildContext context) {
    final scope = DiscoverEffectsScope.maybeOf(context);
    return (scope?.active ?? true) && (scope?.animations ?? true) &&
      scope?.effects != DiscoverEffects.economy &&
      !MediaQuery.disableAnimationsOf(context) && TickerMode.valuesOf(context).enabled;
  }

  static Duration duration(BuildContext context, Duration normal) =>
      enabled(context) ? normal : Duration.zero;
}

typedef DiscoverPosterVisual = ({
  DiscoverLight light, double emphasis, double press,
});

class DiscoverPosterVisualTween extends Tween<DiscoverPosterVisual> {
  DiscoverPosterVisualTween(DiscoverPosterVisual target)
      : super(begin: target, end: target);

  @override
  DiscoverPosterVisual lerp(double t) {
    final a = begin!, b = end!;
    return (
      light: (
        accent: Color.lerp(a.light.accent, b.light.accent, t)!,
        alternate: Color.lerp(a.light.alternate, b.light.alternate, t)!,
      ),
      emphasis: a.emphasis + (b.emphasis - a.emphasis) * t,
      press: a.press + (b.press - a.press) * t,
    );
  }
}

/// Selected fill and its contrasting label change together. Only the halo
/// animates, so selected dark text never sits over an interpolated dark fill.
/// InkWell supplies pointer, touch, keyboard activation and focus feedback.
class DiscoverMotionPill extends StatefulWidget {
  const DiscoverMotionPill({super.key, required this.label, required this.selected,
    required this.onTap, this.icon, this.accent = false});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final bool accent;

  @override
  State<DiscoverMotionPill> createState() => _DiscoverMotionPillState();
}

class _DiscoverMotionPillState extends State<DiscoverMotionPill> {
  bool _hover = false, _focus = false, _pressed = false;

  void _change({bool? hover, bool? focus, bool? pressed}) {
    if (!mounted) return;
    final h = hover ?? _hover, f = focus ?? _focus, p = pressed ?? _pressed;
    if (h == _hover && f == _focus && p == _pressed) return;
    setState(() { _hover = h; _focus = f; _pressed = p; });
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final active = _hover || _focus;
    final action = widget.icon != null;
    final narrow = MediaQuery.sizeOf(context).width < 560;
    final radius = BorderRadius.circular(action ? 8 : 24);
    final foreground = selected || action ? Colors.white : DiscoverGlassTheme.muted;
    final scope = DiscoverEffectsScope.maybeOf(context);
    final shadows = (scope?.active ?? true) && (scope?.effects.shadows ?? true);
    final scheme = Theme.of(context).colorScheme;
    final halo = DiscoverGlassTheme.pillHalo(selected, shadows: shadows, scheme: scheme);
    final decoration = halo.copyWith(
      borderRadius: radius,
      boxShadow: [
        ...?halo.boxShadow,
        if (shadows && active && !_pressed) BoxShadow(
          color: scheme.primary.withValues(alpha: .28), blurRadius: 9, spreadRadius: -1),
      ],
    );
    return Semantics(selected: selected, child: AnimatedContainer(
      key: const ValueKey('discover-pill-halo'),
      duration: DiscoverMotion.duration(context,
        _pressed ? DiscoverMotion.press : DiscoverMotion.control),
      curve: DiscoverMotion.curve,
      decoration: decoration,
      child: Material(
        type: MaterialType.transparency,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: selected ? scheme.primary.withValues(alpha: .22)
                : action ? const Color(0x18D3C3FF) : const Color(0x0A292037),
            border: Border.all(color: selected ? scheme.primary : Colors.white.withValues(alpha: .16)),
          ),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: radius,
            splashFactory: DiscoverMotion.enabled(context) ? null : NoSplash.splashFactory,
            onHover: (v) => _change(hover: v),
            onFocusChange: (v) => _change(focus: v),
            onHighlightChanged: (v) => _change(pressed: v),
            hoverColor: selected ? const Color(0x1475689C) : scheme.primary.withValues(alpha: .12),
            focusColor: selected ? const Color(0x2461678C) : scheme.primary.withValues(alpha: .20),
            highlightColor: selected ? const Color(0x30505F87) : scheme.primary.withValues(alpha: .25),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: EdgeInsets.symmetric(horizontal: narrow ? 8 : 13, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (action) ...[
                  Icon(widget.icon, size: 16, color: selected ? foreground : widget.accent ? scheme.primary : DiscoverGlassTheme.muted),
                  const SizedBox(width: 6),
                ],
                Flexible(child: Text(widget.label, style: TextStyle(
                  fontWeight: FontWeight.w600, fontSize: narrow ? 12 : 13, color: foreground))),
              ]),
            ),
          ),
        ),
      ),
    ));
  }
}
