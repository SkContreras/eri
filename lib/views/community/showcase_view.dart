import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';

import 'profile_glass.dart';
import 'showcase_art.dart';

Future<void> showProfileItem(BuildContext context, ShowcaseItem item, bool es) {
  final color = item.tint;
  return showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      backgroundColor: const Color(0xff201f30),
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(18),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: color.withValues(alpha: .48)),
        borderRadius: BorderRadius.circular(24),
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              item.kind.label(es),
              style: const TextStyle(color: profileMuted, fontSize: 13),
            ),
            const SizedBox(height: 8),
            ShowcaseArt(item, size: 132),
            const SizedBox(height: 10),
            Text(
              item.name,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              item.prize == null
                  ? item.caption(es)
                  : '${item.caption(es)} · ${item.rarity.label(es)} · +${item.prize!.rarity.xp} XP',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
            if (item.description case final description?) ...[
              const SizedBox(height: 14),
              Text(
                description,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  height: 1.45,
                  fontSize: 15,
                  color: profileMuted,
                ),
              ),
            ],
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(es ? 'Cerrar' : 'Close'),
        ),
      ],
    ),
  );
}

class ProfileShelf extends StatelessWidget {
  const ProfileShelf({
    super.key,
    required this.es,
    required this.data,
    required this.look,
    this.change,
  });
  final bool es;
  final ProfileShowcase data;
  final ProfileLook look;
  final ValueChanged<ProfileLook>? change;

  Widget _tile(BuildContext context, int index, double width) {
    final item = data.items[look.pins[index]]!;
    final tone = item.tint;
    final size = (width * .58).clamp(50.0, shortProfile(context) ? 70.0 : 78.0);
    return SizedBox(
      width: width,
      child: Tooltip(
        message: '${item.name} · ${item.caption(es)}',
        excludeFromSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => showProfileItem(context, item, es),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              width: width,
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: .65,
                  center: const Alignment(0, -.35),
                  colors: [
                    tone.withValues(alpha: .09),
                    tone.withValues(alpha: 0),
                  ],
                ),
              ),
              child: Column(
                children: [
                  ShowcaseArt(item, size: size),
                  const SizedBox(height: 5),
                  Text(
                    item.name,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.24,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.caption(es),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: tone, height: 1.25),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = look.pins.length;
    if (count == 0) {
      return GlassTile(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
        child: Row(
          children: [
            Icon(
              Icons.workspace_premium_outlined,
              size: 34,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                data.items.values.any((item) => item.kind.canPin)
                    ? (es
                          ? 'Elige hasta cinco logros o medallas de tu colección.'
                          : 'Choose up to five achievements or medals from your collection.')
                    : (es
                          ? 'Aquí podrás lucir tus logros y medallas.'
                          : 'Your achievements and medals will go here.'),
                style: const TextStyle(color: profileMuted, fontSize: 14),
              ),
            ),
          ],
        ),
      );
    }
    if (change case final update?) {
      return GlassTile(
        radius: 16,
        padding: const EdgeInsets.all(7),
        child: _PinnedStrip(es, data, look, update),
      );
    }
    return GlassTile(
      radius: 19,
      padding: const EdgeInsets.all(7),
      child: LayoutBuilder(
        builder: (context, box) {
          if (count > 3 &&
              box.maxWidth < 450 &&
              MediaQuery.textScalerOf(context).scale(14) <= 18) {
            return Row(
              children: [
                for (final id in look.pins)
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final item = data.items[id]!;
                        final size = math.min(65.0, box.maxWidth / count - 3);
                        return Tooltip(
                          message: '${item.name} · ${item.caption(es)}',
                          child: IconButton(
                            iconSize: size,
                            padding: EdgeInsets.zero,
                            onPressed: () => showProfileItem(context, item, es),
                            icon: ShowcaseArt(item, size: size),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          }
          const min = 92.0;
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final columns = (box.maxWidth / (min * scale)).floor().clamp(
            1,
            count,
          );
          final width = math.min(194.0, box.maxWidth / columns);
          return Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (int i = 0; i < count; i++) _tile(context, i, width),
            ],
          );
        },
      ),
    );
  }
}

class _PinnedStrip extends StatelessWidget {
  const _PinnedStrip(this.es, this.data, this.look, this.change);
  final bool es;
  final ProfileShowcase data;
  final ProfileLook look;
  final ValueChanged<ProfileLook> change;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth / ProfileLook.maxPins).clamp(46.0, 86.0);
      final side = width - 6;
      return SizedBox(
        height: side + 30,
        child: ReorderableListView.builder(
          primary: false,
          padding: EdgeInsets.zero,
          scrollDirection: Axis.horizontal,
          itemCount: look.pins.length,
          buildDefaultDragHandles: false,
          // Flutter 3.35 still reports the insertion point before removal.
          // ignore: deprecated_member_use
          onReorder: (from, to) =>
              change(look.move(from, to > from ? to - 1 : to)),
          proxyDecorator: (child, _, _) => Material(
            color: profileInk,
            borderRadius: BorderRadius.circular(14),
            child: child,
          ),
          itemBuilder: (context, index) {
            final item = data.items[look.pins[index]]!;
            return SizedBox(
              width: width,
              key: ValueKey(item.id),
              child: Column(
                children: [
                  PopupMenuButton<int>(
                    tooltip: item.name,
                    onSelected: (step) => change(
                      step == 0
                          ? look.toggle(item)
                          : look.move(index, index + step),
                    ),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: -1,
                        enabled: index > 0,
                        child: Text(es ? 'Mover antes' : 'Move earlier'),
                      ),
                      PopupMenuItem(
                        value: 1,
                        enabled: index < look.pins.length - 1,
                        child: Text(es ? 'Mover después' : 'Move later'),
                      ),
                      PopupMenuItem(
                        value: 0,
                        child: Text(
                          es ? 'Quitar de la vitrina' : 'Unpin from showcase',
                        ),
                      ),
                    ],
                    child: ShowcaseArt(item, size: side),
                  ),
                  Expanded(
                    child: ReorderableDragStartListener(
                      index: index,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: SizedBox(
                          width: width,
                          child: Icon(
                            Icons.drag_handle_rounded,
                            size: 20,
                            color: profileMuted,
                            semanticLabel: es
                                ? 'Mover ${item.name}'
                                : 'Move ${item.name}',
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    },
  );
}

class ProfileColors extends StatelessWidget {
  const ProfileColors({
    super.key,
    required this.es,
    required this.look,
    required this.automatic,
    required this.change,
  });
  final bool es;
  final Color automatic;
  final ProfileLook look;
  final ValueChanged<ProfileLook> change;

  String _name(ProfileAccent value) => switch (value) {
    ProfileAccent.automatic => es ? 'Tema de Eri' : 'Eri theme',
    ProfileAccent.peach => es ? 'Durazno' : 'Peach',
    ProfileAccent.rose => es ? 'Rosa' : 'Rose',
    ProfileAccent.violet => es ? 'Violeta' : 'Violet',
    ProfileAccent.ocean => es ? 'Océano' : 'Ocean',
    ProfileAccent.mint => es ? 'Menta' : 'Mint',
  };

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 5,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Text(
          es ? 'Color del perfil' : 'Profile color',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      Wrap(
        spacing: 2,
        children: [
          for (final value in ProfileAccent.values)
            SizedBox.square(
              dimension: 41,
              child: Semantics(
                selected: value == look.accent,
                child: IconButton(
                  tooltip: _name(value),
                  padding: EdgeInsets.zero,
                  onPressed: () => change(look.withAccent(value)),
                  icon: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: profileAccent(value, automatic),
                      gradient: value == ProfileAccent.automatic
                          ? const SweepGradient(
                              colors: [
                                Color(0xffffab89),
                                Color(0xffff8ccd),
                                Color(0xffaba2ff),
                                Color(0xff80dcff),
                                Color(0xff9ff4c7),
                                Color(0xffffab89),
                              ],
                            )
                          : null,
                    ),
                    child: look.accent == value
                        ? const Icon(
                            Icons.check_rounded,
                            size: 19,
                            color: profileInk,
                          )
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    ],
  );
}

/// A sliver so even a large collection builds only its visible rows.
class ProfileCollection extends StatefulWidget {
  const ProfileCollection({
    super.key,
    required this.es,
    required this.data,
    required this.look,
    this.change,
    required this.gutter,
  });

  final bool es;
  final double gutter;
  final ProfileShowcase data;
  final ProfileLook look;
  final ValueChanged<ProfileLook>? change;

  @override
  State<ProfileCollection> createState() => _ProfileCollectionState();
}

class _ProfileCollectionState extends State<ProfileCollection> {
  ShowcaseKind? filter;
  String t(String es, String en) => widget.es ? es : en;

  Widget _item(ShowcaseItem item) {
    final look = widget.look, change = widget.change;
    final selected = look.includes(item);
    final full =
        item.kind.canPin &&
        !selected &&
        look.pins.length >= ProfileLook.maxPins;
    final action = item.kind.canPin
        ? (selected ? t('Quitar', 'Unpin') : t('Fijar', 'Pin'))
        : (selected ? t('Quitar', 'Remove') : t('Equipar', 'Equip'));
    final color = item.tint;
    return GlassTile(
      active: selected,
      tint: selected ? color : null,
      radius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      onTap: () => showProfileItem(context, item, widget.es),
      child: Row(
        children: [
          ShowcaseArt(item, size: 47),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  item.caption(widget.es),
                  style: TextStyle(fontSize: 12, color: color),
                ),
              ],
            ),
          ),
          if (change != null)
            Tooltip(
              message: full
                  ? t(
                      'Quita un destacado para liberar espacio.',
                      'Unpin an item to make room.',
                    )
                  : '$action · ${item.name}',
              child: IconButton(
                key: ValueKey('equip-${item.id}'),
                onPressed: full ? null : () => change(look.toggle(item)),
                color: selected ? color : Colors.white,
                icon: Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.add_circle_outline_rounded,
                ),
              ),
            )
          else
            const Icon(Icons.chevron_right, size: 18, color: profileMuted),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.data.items.values;
    final kinds = all.map((e) => e.kind).toSet();
    final active = kinds.contains(filter) ? filter : null;
    final visible = all
        .where((v) => active == null || active == v.kind)
        .toList();
    Widget choice(ShowcaseKind? kind) => ChoiceChip(
      selected: active == kind,
      showCheckmark: false,
      onSelected: (_) => setState(() => filter = kind),
      label: Text(kind?.label(widget.es) ?? t('Todo', 'All')),
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: active == kind
            ? Theme.of(context).colorScheme.primary
            : Colors.white,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
      shape: const StadiumBorder(),
      visualDensity: VisualDensity.compact,
      color: WidgetStatePropertyAll(
        active == kind
            ? Theme.of(context).colorScheme.primary.withValues(alpha: .16)
            : const Color(0x0effffff),
      ),
      side: BorderSide(
        color: active == kind
            ? Theme.of(context).colorScheme.primary
            : Colors.white12,
      ),
    );
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(widget.gutter, 18, widget.gutter, 20),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final columns =
              constraints.crossAxisExtent >= 590 &&
                  MediaQuery.textScalerOf(context).scale(14) < 20
              ? 2
              : 1;
          return SliverList.builder(
            itemCount: (visible.length / columns).ceil() + 1,
            itemBuilder: (context, row) {
              if (row == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.change != null)
                      ProfileHeading(
                        Icons.collections_bookmark_outlined,
                        t('Colección', 'Collection'),
                        count: all.length,
                      ),
                    if (kinds.length > 1)
                      Wrap(
                        spacing: 7,
                        children: [
                          choice(null),
                          for (final kind in ShowcaseKind.values.where(
                            kinds.contains,
                          ))
                            choice(kind),
                        ],
                      ),
                    if (widget.change != null &&
                        widget.look.pins.length == ProfileLook.maxPins &&
                        visible.any(
                          (item) =>
                              item.kind.canPin && !widget.look.includes(item),
                        ))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          t(
                            'Quita un destacado para fijar otro.',
                            'Unpin an item before pinning another.',
                          ),
                          style: const TextStyle(color: profileMuted),
                        ),
                      ),
                    const SizedBox(height: 10),
                  ],
                );
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(
                  children: [
                    for (int j = 0; j < columns; j++) ...[
                      if (j > 0) const SizedBox(width: 10),
                      Expanded(
                        child: (row - 1) * columns + j < visible.length
                            ? _item(visible[(row - 1) * columns + j])
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
