import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

const profileInk = Color(0xff151524);
const profileMuted = Color(0xffc7c4d5);

Color profileAccent(ProfileAccent tone, Color automatic) => switch (tone) {
  ProfileAccent.automatic => SameeriPalette.readable(automatic),
  ProfileAccent.peach => const Color(0xffffb47c),
  ProfileAccent.rose => const Color(0xffff92bc),
  ProfileAccent.violet => const Color(0xffbdabff),
  ProfileAccent.ocean => const Color(0xff88ceff),
  ProfileAccent.mint => const Color(0xff73e7c7),
};

/// One clipped backdrop for the entire profile. All its inner surfaces are
/// painted tints, including the medallions and the sticky toolbar.
class ProfileGlass extends StatelessWidget {
  const ProfileGlass({
    super.key,
    required this.child,
    this.accent = ProfileAccent.automatic,
    this.blur = true,
    this.width = 840,
    this.height = 820,
  });

  final Widget child;
  final ProfileAccent accent;
  final bool blur;
  final double width, height;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final color = profileAccent(accent, base.colorScheme.primary);
    final highContrast = MediaQuery.highContrastOf(context);
    final frost = blur && !highContrast;
    final radius = MediaQuery.sizeOf(context).width < 540 ? 20.0 : 26.0;
    final theme = SameeriPalette.fromArtwork(
      color,
      base.colorScheme.secondary,
    ).materialTheme(base);
    final body = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(
              profileInk,
              color,
              .16,
            )!.withValues(alpha: frost ? .71 : 1),
            profileInk.withValues(alpha: frost ? .77 : 1),
            const Color(0xff242039).withValues(alpha: frost ? .75 : 1),
          ],
          stops: const [0, .58, 1],
        ),
      ),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(.8, -.34),
            radius: .75,
            colors: [Color(0x2c936af5), Color(0x00936af5)],
          ),
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          onSurface: Colors.white,
          onSurfaceVariant: profileMuted,
          outline: const Color(0xffaaa5bd),
        ),
        iconTheme: theme.iconTheme.copyWith(color: Colors.white),
        textTheme: theme.textTheme.apply(
          bodyColor: Colors.white,
          displayColor: Colors.white,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            foregroundColor: profileInk,
            backgroundColor: color,
            minimumSize: const Size(42, 40),
            padding: const EdgeInsets.symmetric(horizontal: 17),
            textStyle: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: const Color(0x14ffffff),
            side: const BorderSide(color: Color(0x40ffffff)),
            minimumSize: const Size(42, 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
          ),
        ),
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          filled: true,
          fillColor: const Color(0x0dffffff),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0x35ffffff)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: color, width: 1.5),
          ),
        ),
      ),
      child: Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        constraints: BoxConstraints(maxWidth: width, maxHeight: height),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            boxShadow: const [
              BoxShadow(
                color: Color(0x59000000),
                blurRadius: 38,
                offset: Offset(0, 15),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: highContrast ? Colors.white : const Color(0x50ffffff),
                ),
              ),
              child: frost
                  ? BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: body,
                    )
                  : body,
            ),
          ),
        ),
      ),
    );
  }
}

class GlassTile extends StatelessWidget {
  const GlassTile({
    super.key,
    required this.child,
    this.onTap,
    this.tint,
    this.active = false,
    this.padding = EdgeInsets.zero,
    this.radius = 15,
  });
  final Widget child;
  final VoidCallback? onTap;
  final Color? tint;
  final bool active;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final tone = tint ?? Colors.white;
    final corners = BorderRadius.circular(radius);
    final content = Padding(padding: padding, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        border: Border.all(color: tone.withValues(alpha: active ? .82 : .14)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tone.withValues(alpha: active ? .21 : .085),
            tone.withValues(alpha: active ? .10 : .035),
          ],
        ),
      ),
      child: onTap == null
          ? content
          : Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: corners,
                onTap: onTap,
                child: content,
              ),
            ),
    );
  }
}

bool shortProfile(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width >= 736 && size.height < 828;
}

class ProfileHeading extends StatelessWidget {
  const ProfileHeading(
    this.icon,
    this.label, {
    super.key,
    this.trailing,
    this.count,
  });
  final IconData icon;
  final String label;
  final Widget? trailing;
  final int? count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      spacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  height: 1.22,
                ),
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 8),
              Text(
                '$count',
                style: const TextStyle(
                  color: profileMuted,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ],
        ),
        if (trailing != null) trailing!,
      ],
    ),
  );
}
