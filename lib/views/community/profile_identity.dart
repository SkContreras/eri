import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/services/profiles/vault.dart';

import 'profile_art.dart';
import 'profile_glass.dart';
import 'showcase_art.dart';

/// Shared by the public view and the owner's fitting preview.
class ProfileIdentity extends StatelessWidget {
  const ProfileIdentity({
    super.key,
    required this.card,
    required this.es,
    required this.collection,
    required this.look,
    this.online,
    this.actions,
    this.bio,
    this.avatarPreview,
    this.coverPreview,
    this.coverLayer,
    this.changeCover,
    this.inspect,
    this.preview = false,
  });

  final Json card;
  final ProfileShowcase collection;
  final ProfileLook look;
  final bool es, preview;
  final bool? online;
  final Widget? actions, bio;
  final Uint8List? avatarPreview, coverPreview;
  final Widget? coverLayer;
  final VoidCallback? changeCover;
  final ValueChanged<ShowcaseItem>? inspect;
  ShowcaseItem? _worn(ShowcaseKind kind) => collection.items[look.worn[kind]];

  Widget _interactive(ShowcaseItem item, Widget child) => Tooltip(
    message: item.name,
    child: inspect == null
        ? child
        : Semantics(
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => inspect!(item),
              child: child,
            ),
          ),
  );

  Widget _avatar(double side, Color accent) {
    final frame = _worn(ShowcaseKind.frame);
    final portrait = SizedBox.square(
      dimension: side,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: EdgeInsets.all(side * .048),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white,
                    accent,
                    Color.lerp(accent, Colors.white, .3)!,
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: .25),
                    blurRadius: 24,
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.all(2.5),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: profileInk,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: ProfileArt(card, size: side, preview: avatarPreview),
                  ),
                ),
              ),
            ),
          ),
          if (frame != null) ShowcaseArt(frame, overlay: true),
        ],
      ),
    );
    return frame == null ? portrait : _interactive(frame, portrait);
  }

  Widget _name(bool small) {
    final title = _worn(ShowcaseKind.title);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 3,
          children: [
            Text(
              card['name'] as String? ?? '',
              style: TextStyle(
                fontSize: small ? 24 : 30,
                height: 1.16,
                letterSpacing: -.65,
                fontWeight: FontWeight.w800,
                shadows: const [Shadow(blurRadius: 12, color: Colors.black54)],
              ),
            ),
            if (title != null)
              _interactive(
                title,
                GlassTile(
                  tint: title.rarity.color,
                  radius: 20,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ShowcaseArt(title, size: 15),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          title.name,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: title.rarity.color,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        if (card['alias'] != null || online != null) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (card['alias'] != null)
                SelectableText(
                  '@${card['alias']}',
                  style: const TextStyle(fontSize: 14, color: profileMuted),
                ),
              if (online case final present?)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      height: 8,
                      width: 8,
                      decoration: BoxDecoration(
                        color: present ? const Color(0xff68eabb) : profileMuted,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        present
                            ? (es ? 'En línea' : 'Online')
                            : (es ? 'Sin conexión' : 'Offline'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: profileMuted,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      final small = w < 640 || MediaQuery.textScalerOf(context).scale(14) > 18;
      final compact = w < 460;
      final gutter = compact ? 16.0 : 26.0;
      final dense = shortProfile(context);
      final side =
          (preview
                  ? 96.0
                  : compact
                  ? w * .30
                  : dense
                  ? 118.0
                  : 136.0)
              .clamp(74.0, 136.0);
      final top = preview
          ? 74.0
          : compact
          ? 103.0
          : dense
          ? 116.0
          : 134.0;
      final coverHeight = top + (compact ? 60 : 82);
      final banner = _worn(ShowcaseKind.banner);
      final ornament = _worn(ShowcaseKind.decoration);
      final accent = Theme.of(context).colorScheme.primary;
      final outsideBio = small || bio == null;
      return Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: coverHeight,
            child: RepaintBoundary(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (area) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white,
                    Colors.white,
                    Color(0x50ffffff),
                    Color(0x00ffffff),
                  ],
                  stops: [0, .44, .81, 1],
                ).createShader(area),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    coverLayer ??
                        ProfileArt(
                          card,
                          size: coverHeight,
                          cover: true,
                          preview: coverPreview,
                        ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x8c080719),
                            Color(0x00080719),
                            Color(0x00080719),
                            Color(0xb5080719),
                          ],
                          stops: [0, .32, .49, 1],
                        ),
                      ),
                    ),
                    if (ornament != null)
                      Semantics(
                        label: ornament.name,
                        child: ShowcaseArt(ornament, overlay: true),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (banner != null)
            Positioned(
              top: 0,
              right: preview
                  ? 22
                  : compact
                  ? 124
                  : 134,
              width: preview || compact ? 49 : 76,
              height: preview || compact ? 80 : 124,
              child: _interactive(
                banner,
                ShowcaseArt(
                  banner,
                  size: preview || compact ? 82 : 128,
                  overlay: true,
                ),
              ),
            ),
          if (changeCover != null)
            Positioned(
              right: 17,
              top: 62,
              child: Tooltip(
                message: es ? 'Cambiar portada' : 'Change cover',
                child: OutlinedButton.icon(
                  key: const Key('profile-change-cover'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: const Color(0x980e0e1c),
                    side: const BorderSide(color: Color(0x52ffffff)),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(40, 38),
                  ),
                  onPressed: changeCover,
                  icon: const Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 19,
                  ),
                  label: Text(es ? 'Portada' : 'Cover', maxLines: 1),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, top, gutter, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _avatar(side, accent),
                    SizedBox(width: compact ? 10 : 17),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: compact || preview ? 10 : 16,
                          bottom: 4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _name(small),
                            if (!outsideBio) ...[
                              const SizedBox(height: 9),
                              bio!,
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (!small && actions != null) ...[
                      const SizedBox(width: 16),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: w * .36),
                        child: actions,
                      ),
                    ],
                  ],
                ),
                if (small && bio != null) ...[const SizedBox(height: 10), bio!],
                if (small && actions != null) ...[
                  const SizedBox(height: 10),
                  actions!,
                ],
              ],
            ),
          ),
        ],
      );
    },
  );
}

class ProfileProgress extends StatelessWidget {
  const ProfileProgress(
    this.data, {
    super.key,
    required this.es,
    this.onExperience,
  });
  final ProfileShowcase data;
  final bool es;
  final VoidCallback? onExperience;

  Widget _level(ProfileLevel value, Color accent) {
    final current = value.xp;
    final total = value.nextXp;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    es ? 'Nivel ${value.number}' : 'Level ${value.number}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: accent,
                    ),
                  ),
                ),
                if (onExperience != null) ...[
                  const SizedBox(width: 5),
                  Icon(
                    data.verifiedXp
                        ? Icons.verified_rounded
                        : Icons.devices_rounded,
                    color: data.verifiedXp
                        ? const Color(0xff76ebc9)
                        : profileMuted,
                    size: 15,
                    semanticLabel: data.verifiedXp
                        ? (es ? 'Progreso verificado' : 'Verified progress')
                        : (es ? 'En este equipo' : 'On this device'),
                  ),
                ],
              ],
            ),
            if (current != null)
              Text(
                total == null ? '$current XP' : '$current / $total XP',
                style: const TextStyle(
                  color: profileMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
          ],
        ),
        if (current != null && total != null) ...[
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (_, bounds) {
              final progress = (current / total).clamp(0.0, 1.0);
              return Semantics(
                label: es ? 'Progreso de nivel' : 'Level progress',
                value: '${(progress * 100).round()}%',
                child: Container(
                  height: 6,
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Container(
                    width: bounds.maxWidth * progress,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: LinearGradient(
                        colors: [
                          accent,
                          Color.lerp(accent, Colors.white, .48)!,
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: .28),
                          blurRadius: 9,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _stat(ProfileMetric key, int n, Color accent) {
    final (icon, label) = switch (key) {
      ProfileMetric.anime => (
        Icons.movie_filter_outlined,
        es ? 'Animes vistos' : 'Anime watched',
      ),
      ProfileMetric.hours => (
        Icons.schedule_rounded,
        es ? 'Horas vistas' : 'Hours watched',
      ),
      ProfileMetric.rooms => (
        Icons.video_camera_front_outlined,
        es ? 'Salas creadas' : 'Rooms hosted',
      ),
      ProfileMetric.streak => (
        Icons.local_fire_department_outlined,
        es ? 'Días de racha' : 'Day streak',
      ),
    };
    const numberStyle = TextStyle(
      fontWeight: FontWeight.w700,
      fontSize: 17,
      height: 1.15,
    );
    const labelStyle = TextStyle(color: profileMuted, fontSize: 12);
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < MediaQuery.textScalerOf(context).scale(118)) {
          return Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: accent),
                  const SizedBox(width: 5),
                  Flexible(child: Text('$n', style: numberStyle)),
                ],
              ),
              const SizedBox(height: 3),
              Text(label, textAlign: TextAlign.center, style: labelStyle),
            ],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: accent),
            const SizedBox(width: 9),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$n', style: numberStyle),
                  Text(label, style: labelStyle),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final stats = [
      for (final e in data.stats.entries) _stat(e.key, e.value, accent),
    ];
    final level = data.level;
    return GlassTile(
      key: const Key('profile-progress'),
      onTap: onExperience,
      padding: EdgeInsets.symmetric(
        vertical: shortProfile(context) ? 12 : 15,
        horizontal: 18,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final unit = MediaQuery.textScalerOf(context).scale(13) / 13;
          final split =
              box.maxWidth <
              ((level != null ? 245 : 0) + stats.length * 128) * unit;
          final levelView = level == null
              ? null
              : onExperience == null
              ? _level(level, accent)
              : Tooltip(
                  message: es
                      ? 'Ver experiencia y recompensas'
                      : 'View XP and rewards',
                  child: Row(
                    children: [
                      Expanded(child: _level(level, accent)),
                      const SizedBox(width: 5),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 19,
                        color: profileMuted,
                      ),
                    ],
                  ),
                );
          if (!split) {
            return Row(
              children: [
                if (levelView != null) Expanded(flex: 18, child: levelView),
                for (final (index, stat) in stats.indexed) ...[
                  if (index != 0 || level != null)
                    Container(
                      width: 1,
                      height: 32,
                      color: Colors.white12,
                      margin: const EdgeInsets.only(left: 12),
                    ),
                  Expanded(flex: 10, child: stat),
                ],
              ],
            );
          }
          final columns = (box.maxWidth / (82 * unit)).floor().clamp(1, 4);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (levelView != null) levelView,
              if (levelView != null && stats.isNotEmpty)
                const Divider(height: 26, color: Colors.white12),
              if (stats.isNotEmpty)
                Wrap(
                  alignment: WrapAlignment.center,
                  runSpacing: 14,
                  children: [
                    for (final stat in stats)
                      SizedBox(
                        width: box.maxWidth / columns.clamp(1, stats.length),
                        child: stat,
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}
