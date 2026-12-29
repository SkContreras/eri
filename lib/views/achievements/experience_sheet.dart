import 'package:flutter/material.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/experience.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/views/community/profile_glass.dart';
import 'package:jiruhub/views/community/showcase_art.dart';

/// The sheet never writes a look. A selection goes back to the profile's
/// fitting room as an uncommitted preview, subject to a fresh ownership check.
Future<LevelReward?> showExperience(
  BuildContext context, {
  required Experience xp,
  required bool verified,
  required bool es,
  bool preview = false,
  bool blur = true,
}) => showDialog<LevelReward>(
  context: context,
  builder: (_) => ProfileGlass(
    width: 500,
    height: 676,
    blur: blur,
    accent: ProfileAccent.peach,
    child: _ExperienceSheet(xp, verified, es, preview),
  ),
);

class _ExperienceSheet extends StatefulWidget {
  const _ExperienceSheet(this.xp, this.verified, this.es, this.preview);
  final Experience xp;
  final bool verified, es, preview;

  @override
  State<_ExperienceSheet> createState() => _ExperienceSheetState();
}

class _ExperienceSheetState extends State<_ExperienceSheet> {
  bool rewards = false;
  Experience get xp => widget.xp;
  String t(String es, String en) => widget.es ? es : en;
  static const _light = Color(0xffffca90);
  static const _small = TextStyle(
    color: profileMuted,
    fontSize: 13,
    height: 1.4,
  );
  static const _strong = TextStyle(fontWeight: FontWeight.w700, fontSize: 16);
  LevelReward? get next =>
      LevelReward.values.where((r) => r.level > xp.number).firstOrNull;

  Widget _hero() {
    final number = xp.number;
    return GlassTile(
      radius: 20,
      tint: _light,
      padding: const EdgeInsets.all(17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.auto_awesome_rounded,
                    size: 23,
                    color: _light,
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      t('Nivel $number', 'Level $number'),
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.6,
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                '${xp.xp} / ${xp.nextXp} XP',
                style: _strong.copyWith(color: _light),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Semantics(
            label: t('Progreso de nivel', 'Level progress'),
            value: '${(xp.fraction * 100).round()}%',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                height: 9,
                color: Colors.white12,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: xp.fraction,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xffff946c), Color(0xffffd89f)],
                      ),
                    ),
                    child: SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 11),
          Text(
            t(
              'Te faltan ${xp.remaining} XP para el nivel ${number + 1}.',
              '${xp.remaining} XP to level ${number + 1}.',
            ),
            style: _small.copyWith(color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _line(IconData icon, Color color, String what, int value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Icon(icon, size: 19, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(what, style: _small)),
        const SizedBox(width: 8),
        Text(
          '$value XP',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
      ],
    ),
  );

  Widget _summary() {
    final reward = next;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _hero(),
        const SizedBox(height: 20),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          spacing: 6,
          children: [
            Text(t('XP acumulada', 'Lifetime XP'), style: _strong),
            Text('${xp.total} XP', style: _strong.copyWith(color: _light)),
          ],
        ),
        const Divider(color: Colors.white12),
        _line(
          Icons.play_circle_outline_rounded,
          const Color(0xff86c7ff),
          '${t("Episodios", "Episodes")} · ${xp.episodes} × ${Experience.perEpisode}',
          xp.episodeXp,
        ),
        _line(
          Icons.movie_filter_outlined,
          const Color(0xff76ebc9),
          '${t("Animes completos", "Completed anime")} · ${xp.anime} × ${Experience.perAnime}',
          xp.animeXp,
        ),
        _line(
          Icons.emoji_events_outlined,
          _light,
          t('Logros desbloqueados', 'Unlocked achievements'),
          xp.achievements,
        ),
        const SizedBox(height: 11),
        GlassTile(
          key: const Key('xp-rewards'),
          onTap: () => setState(() => rewards = true),
          tint: reward?.item(widget.es).tint ?? _light,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              if (reward != null)
                ShowcaseArt(reward.item(widget.es), size: 48)
              else
                const Icon(
                  Icons.workspace_premium_rounded,
                  color: _light,
                  size: 36,
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      reward == null
                          ? t('Colección completa', 'Collection complete')
                          : t(
                              'Próxima recompensa · Nivel ${reward.level}',
                              'Next reward · Level ${reward.level}',
                            ),
                      style: _small,
                    ),
                    Text(
                      reward?.label(widget.es) ??
                          t('Ver recompensas', 'See rewards'),
                      style: _strong,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(t('Cómo ganar XP', 'How to earn XP'), style: _strong),
        const SizedBox(height: 8),
        Text(
          t(
            'Ve el 80 % de cada episodio. Completa todos los episodios de una entrega finalizada del catálogo para ganar el bono. Cada episodio, anime y logro suma una sola vez.',
            'Watch 80% of each episode. Finish every episode of a completed catalog release to earn the bonus. Each episode, anime and achievement counts once.',
          ),
          style: _small,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final rarity in PrizeRarity.values)
              GlassTile(
                radius: 9,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                tint: ShowcaseRarity.values.byName(rarity.name).color,
                child: Text(
                  '${rarity.label(widget.es)}  +${rarity.xp}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ShowcaseRarity.values.byName(rarity.name).color,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          t(
            'Cada nivel pide 50 XP más que el anterior.',
            'Each level costs 50 XP more than the last.',
          ),
          style: _small,
        ),
      ],
    );
  }

  Widget _reward(LevelReward reward) {
    final item = reward.item(widget.es);
    final unlocked = xp.number >= reward.level;
    final tryOn = unlocked && widget.preview;
    final upcoming = reward == next;
    final kind = switch (item.kind) {
      ShowcaseKind.frame => t('Marco', 'Frame'),
      ShowcaseKind.decoration => t('Decoración', 'Decoration'),
      ShowcaseKind.title => t('Título', 'Title'),
      ShowcaseKind.banner => t('Estandarte', 'Banner'),
      _ => item.kind.label(widget.es),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: GlassTile(
        key: ValueKey('reward-${reward.name}'),
        active: upcoming,
        tint: upcoming || unlocked ? item.tint : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        onTap: tryOn ? () => Navigator.pop(context, reward) : null,
        child: Row(
          children: [
            Opacity(
              opacity: unlocked || upcoming ? 1 : .56,
              child: ShowcaseArt(item, size: 44),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: _strong.copyWith(
                      color: unlocked || upcoming ? item.tint : Colors.white,
                    ),
                  ),
                  Text(
                    '${t("Nivel", "Level")} ${reward.level} · $kind',
                    style: _small,
                  ),
                  if (upcoming)
                    Text(
                      t(
                        'Faltan ${Experience.threshold(reward.level) - xp.total} XP',
                        '${Experience.threshold(reward.level) - xp.total} XP to go',
                      ),
                      style: _small.copyWith(color: item.tint),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 5),
            Icon(
              tryOn
                  ? Icons.chevron_right_rounded
                  : unlocked
                  ? Icons.check_circle_outline_rounded
                  : Icons.lock_outline_rounded,
              semanticLabel: tryOn
                  ? t('Probar', 'Try on')
                  : unlocked
                  ? t('Conseguido', 'Unlocked')
                  : t('Bloqueado', 'Locked'),
              size: 20,
              color: unlocked ? item.tint : profileMuted,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: EdgeInsets.fromLTRB(rewards ? 6 : 20, 10, 8, 9),
        child: Row(
          children: [
            if (rewards)
              BackButton(onPressed: () => setState(() => rewards = false)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    rewards
                        ? t('Recompensas', 'Rewards')
                        : t('Mi experiencia', 'My experience'),
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Row(
                    children: [
                      Icon(
                        widget.verified
                            ? Icons.verified_rounded
                            : Icons.devices_rounded,
                        color: widget.verified
                            ? const Color(0xff76ebc9)
                            : profileMuted,
                        size: 15,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          widget.verified
                              ? t('Progreso verificado', 'Verified progress')
                              : t('En este equipo', 'On this device'),
                          style: _small,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const CloseButton(),
          ],
        ),
      ),
      Flexible(
        child: SingleChildScrollView(
          key: ValueKey(rewards),
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: rewards
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.preview
                          ? t(
                              'Elige una recompensa desbloqueada para probarla en tu perfil.',
                              'Select an unlocked reward to try it on your profile.',
                            )
                          : t(
                              'Equipa tus recompensas en Mi perfil → Personalizar.',
                              'Equip rewards in My profile → Customize.',
                            ),
                      style: _small,
                    ),
                    for (final reward in LevelReward.values) _reward(reward),
                  ],
                )
              : _summary(),
        ),
      ),
    ],
  );
}
