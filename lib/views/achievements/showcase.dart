import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/experience.dart';
import 'package:jiruhub/services/achievements/medal_account.dart';
import 'package:jiruhub/services/achievements/medal_sync.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/views/widgets/shell/guide_topics.dart' show eriSpanish;
import 'experience_sheet.dart';
import 'prize_art.dart';

part 'connected_showcase.dart';

const _base = Color(0xff101322);
const _panel = Color(0xff1c2035);
const _muted = Color(0xffb9c0d9);
const _gold = Color(0xffffd88e);

/// Embed anywhere in a local profile. This never fetches a friend's data.
class MedalBanner extends StatelessWidget {
  const MedalBanner({super.key, required this.book, required this.es});
  final MedalBook book;
  final bool es;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: book,
    builder: (context, _) => Semantics(
      image: true,
      label: [
        book.backdrop.label(es),
        for (final p in book.pins) p.label(es),
      ].join(', '),
      child: RepaintBoundary(
        child: AspectRatio(
          aspectRatio: 3,
          child: CustomPaint(painter: TrophyPanorama(book.backdrop, book.pins)),
        ),
      ),
    ),
  );
}

class MedalButton extends StatelessWidget {
  const MedalButton({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final es = eriSpanish(context);
    final sync = MedalAccount.shared.sync;
    final title = es ? 'Mi vitrina' : 'My showcase';
    void open() => openMedalShowcase(context, es: es);
    return ListenableBuilder(
      listenable: Listenable.merge([sync, sync.verified, sync.local]),
      builder: (context, _) {
        final book = sync.enabled && sync.ready ? sync.verified : sync.local;
        final icon = Badge(
          isLabelVisible: book.hasNew,
          backgroundColor: _gold,
          child: const Icon(Icons.emoji_events_outlined, size: 21),
        );
        final hint = book.leveledUp
            ? (es ? '¡Subiste de nivel!' : 'Level up!')
            : book.hasNew
            ? (es ? 'Tienes nuevos logros' : 'New achievements')
            : title;
        if (compact) {
          return IconButton(
            icon: icon,
            tooltip: book.hasNew ? '$title · $hint' : title,
            onPressed: open,
          );
        }
        return Tooltip(
          message: hint,
          child: OutlinedButton.icon(
            onPressed: open,
            icon: icon,
            label: Text(title),
          ),
        );
      },
    );
  }
}

/// The editor alone saves the decorative cover. Sharing verified pins is
/// independent of that PNG and requires explicit account consent.
Future<Uint8List?> openMedalShowcase(
  BuildContext context, {
  required bool es,
  bool pickCover = false,
  MedalBook? book,
}) => showDialog<Uint8List>(
  context: context,
  builder: (context) {
    final content = book == null
        ? _ConnectedShowcase(es: es, pickCover: pickCover)
        : MedalShowcase(book: book, es: es, pickCover: pickCover);
    if (MediaQuery.sizeOf(context).width < 680) {
      return Dialog.fullscreen(backgroundColor: _base, child: content);
    }
    return Dialog(
      backgroundColor: _base,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(22),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1056, maxHeight: 850),
        child: content,
      ),
    );
  },
);

class MedalShowcase extends StatefulWidget {
  const MedalShowcase({
    super.key,
    required this.book,
    required this.es,
    this.pickCover = false,
    this.controls,
  });
  final MedalBook book;
  final Widget? controls;
  final bool es, pickCover;
  @override
  State<MedalShowcase> createState() => _MedalShowcaseState();
}

class _MedalShowcaseState extends State<MedalShowcase> {
  MedalBook get book => widget.book;
  bool get es => widget.es;
  String t(String a, String b) => es ? a : b;
  PrizeKind? _kind;
  bool _pending = false;
  late final Set<Prize> _newPieces;
  late final bool _leveledUp;
  bool _exporting = false, _exportFailed = false;

  @override
  void initState() {
    super.initState();
    _newPieces = book.newPieces.toSet();
    _leveledUp = book.leveledUp;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) book.markSeen();
    });
  }

  String _kindName(PrizeKind kind) => switch (kind) {
    PrizeKind.emblem => t('Emblemas', 'Emblems'),
    PrizeKind.medal => t('Medallas', 'Medals'),
    PrizeKind.trophy => t('Trofeos', 'Trophies'),
  };

  String _remaining(Prize p) {
    final labels = switch (p.metric) {
      Milestone.weekdays => t(
        'lun mar mié jue vie sáb dom',
        'Mon Tue Wed Thu Fri Sat Sun',
      ).split(' '),
      Milestone.months => t(
        'ene feb mar abr may jun jul ago sep oct nov dic',
        'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec',
      ).split(' '),
      Milestone.quarters => t(
        'ene–mar abr–jun jul–sep oct–dic',
        'Jan–Mar Apr–Jun Jul–Sep Oct–Dec',
      ).split(' '),
      Milestone.dayparts => const ['06–10 h', '10–14 h', '14–18 h', '18–22 h'],
      Milestone.formats => const ['< 10 min', '10–59 min', '≥ 60 min'],
      _ => const <String>[],
    };
    return book.missingParts(p).map((n) => labels[n - 1]).join(' · ');
  }

  Future<void> _useCover() async {
    if (_exporting || book.pins.isEmpty) return;
    final cover = TrophyPanorama(book.backdrop, book.pins);
    setState(() {
      _exporting = true;
      _exportFailed = false;
    });
    try {
      final bytes = await cover.png();
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, bytes);
      }
    } catch (_) {
      if (mounted) setState(() => _exportFailed = true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: _gold,
          brightness: Brightness.dark,
        ).copyWith(
          primary: _gold,
          onPrimary: _base,
          surface: _base,
          onSurface: Colors.white,
        );
    return Theme(
      data: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
      ),
      child: Material(
        color: _base,
        child: SafeArea(
          child: ListenableBuilder(
            listenable: book,
            builder: (context, _) => LayoutBuilder(
              builder: (context, layout) {
                final wide = layout.maxWidth >= 780;
                final inset = wide ? 26.0 : 14.0;
                final scaled = MediaQuery.textScalerOf(context).scale(14);
                final prizes =
                    Prize.values
                        .where(
                          (p) =>
                              (_kind == null || p.kind == _kind) &&
                              (!_pending || !book.owns(p)),
                        )
                        .toList()
                      ..sort((a, b) {
                        if (_pending) {
                          final ratio = (book.progress(b) * a.goal).compareTo(
                            book.progress(a) * b.goal,
                          );
                          if (ratio != 0) return ratio;
                          return a.index.compareTo(b.index);
                        }
                        final order =
                            (book.earnedOn(b)?.millisecondsSinceEpoch ?? 0)
                                .compareTo(
                                  book.earnedOn(a)?.millisecondsSinceEpoch ?? 0,
                                );
                        if (order != 0) return order;
                        return a.index.compareTo(b.index);
                      });
                final columns =
                    ((layout.maxWidth - inset * 2 + 12) /
                            ((scaled > 18 ? 178 : 146) + 12))
                        .floor()
                        .clamp(1, 6);
                return Column(
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(inset, 12, 10, 10),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.emoji_events_rounded,
                            color: _gold,
                            size: 28,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              t('Mi vitrina', 'My showcase'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: wide ? 26 : 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.6,
                              ),
                            ),
                          ),
                          Text(
                            '${book.earnedCount} / ${Prize.values.length}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: _gold,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const CloseButton(),
                        ],
                      ),
                    ),
                    Expanded(
                      child: CustomScrollView(
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.symmetric(horizontal: inset),
                            sliver: SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _feature(wide),
                                  if (book.experience case final xp?)
                                    _progress(xp),
                                  if (widget.controls != null) widget.controls!,
                                  if (book.failed)
                                    TextButton.icon(
                                      onPressed: book.flush,
                                      icon: const Icon(Icons.sync_problem),
                                      label: Text(
                                        t(
                                          'No se guardaron los cambios. Reintentar',
                                          'Could not save changes. Retry',
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 18),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    children: [
                                      for (final option in <PrizeKind?>[
                                        null,
                                        ...PrizeKind.values,
                                      ])
                                        ChoiceChip(
                                          showCheckmark: false,
                                          labelPadding: EdgeInsets.symmetric(
                                            horizontal: wide ? 8 : 4,
                                          ),
                                          padding: EdgeInsets.symmetric(
                                            horizontal: wide ? 8 : 5,
                                            vertical: 7,
                                          ),
                                          label: Text(
                                            option == null
                                                ? t('Todo', 'All')
                                                : _kindName(option),
                                          ),
                                          labelStyle: TextStyle(
                                            fontSize: wide ? 14 : 13,
                                            color: option == _kind
                                                ? _base
                                                : _muted,
                                            fontWeight: FontWeight.w700,
                                          ),
                                          selectedColor: _gold,
                                          backgroundColor: _panel,
                                          side: BorderSide.none,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              24,
                                            ),
                                          ),
                                          selected: _kind == option,
                                          onSelected: (_) =>
                                              setState(() => _kind = option),
                                        ),
                                      FilterChip(
                                        key: const ValueKey('pending-prizes'),
                                        selected: _pending,
                                        onSelected: (value) =>
                                            setState(() => _pending = value),
                                        avatar: const Icon(
                                          Icons.lock_outline_rounded,
                                          size: 15,
                                        ),
                                        showCheckmark: false,
                                        label: Text(
                                          t('Por conseguir', 'Unearned'),
                                        ),
                                        selectedColor: _gold,
                                        backgroundColor: _panel,
                                        side: BorderSide.none,
                                        shape: const StadiumBorder(),
                                        iconTheme: IconThemeData(
                                          color: _pending ? _base : _muted,
                                        ),
                                        labelStyle: TextStyle(
                                          color: _pending ? _base : _muted,
                                          fontWeight: FontWeight.w700,
                                          fontSize: wide ? 14 : 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: 6,
                                      bottom: 16,
                                    ),
                                    child: Text(
                                      prizes.isEmpty
                                          ? t(
                                              'Ya tienes todas las piezas de esta selección.',
                                              'You earned every piece in this selection.',
                                            )
                                          : _pending
                                          ? t(
                                              'Los logros más cercanos aparecen primero. Elige uno para ver qué te falta.',
                                              'The closest goals come first. Pick one to see what you still need.',
                                            )
                                          : t(
                                              'Elige una pieza para ver cómo ganarla o colocarla en tu portada.',
                                              'Choose a piece to see how to earn it or pin it to your cover.',
                                            ),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: _muted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: EdgeInsets.symmetric(horizontal: inset),
                            sliver: SliverGrid.builder(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    mainAxisExtent: 130 + scaled * 4.5,
                                    crossAxisSpacing: 12,
                                    mainAxisSpacing: 12,
                                  ),
                              itemCount: prizes.length,
                              itemBuilder: (_, index) => _card(prizes[index]),
                            ),
                          ),
                          SliverPadding(
                            padding: EdgeInsets.all(inset),
                            sliver: SliverToBoxAdapter(
                              child: Text(
                                t(
                                  book.verified
                                      ? 'Para verificar un episodio, mantén la conexión mientras ves el 80 % en Eri. Las salas requieren otro participante en línea. La imagen de portada es decorativa.'
                                      : 'Estos logros se guardan en el dispositivo. Reproduce el 80 % en el reproductor integrado o en Descargas. Marcarlo como visto no suma.',
                                  book.verified
                                      ? 'Stay connected while watching 80% in Eri. Rooms require another online participant. Cover images are decorative.'
                                      : 'These achievements stay on this device. Watch 80% in the built-in player or Downloads. Marking it watched does not count.',
                                ),
                                style: const TextStyle(
                                  color: _muted,
                                  fontSize: 13,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.pickCover)
                      Container(
                        width: double.infinity,
                        color: _panel,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          runSpacing: 6,
                          spacing: 10,
                          children: [
                            Text(
                              _exportFailed
                                  ? t(
                                      'Error al crear la portada. Inténtalo otra vez.',
                                      'Cover creation failed. Try again.',
                                    )
                                  : t(
                                      'Se compartirá al guardar el perfil.',
                                      'Shared when you save your profile.',
                                    ),
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 13,
                              ),
                            ),
                            FilledButton.icon(
                              onPressed: book.pins.isEmpty || _exporting
                                  ? null
                                  : _useCover,
                              icon: const Icon(
                                Icons.wallpaper_rounded,
                                size: 18,
                              ),
                              label: Text(t('Usar portada', 'Use cover')),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _progress(Experience xp) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Material(
      color: _panel,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        key: const Key('showcase-progress'),
        borderRadius: BorderRadius.circular(15),
        onTap: () => showExperience(
          context,
          xp: xp,
          verified: book.verified,
          es: es,
          blur: false,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              const Icon(Icons.auto_awesome_rounded, color: _gold, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 8,
                      children: [
                        Text(
                          _leveledUp || book.leveledUp
                              ? t(
                                  '¡Subiste al nivel ${xp.number}!',
                                  'Level up! Level ${xp.number}',
                                )
                              : t('Nivel ${xp.number}', 'Level ${xp.number}'),
                          style: const TextStyle(
                            color: _gold,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${xp.xp} / ${xp.nextXp} XP',
                          style: const TextStyle(color: _muted, fontSize: 13),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: xp.fraction,
                      semanticsLabel: t('Progreso de nivel', 'Level progress'),
                      backgroundColor: Colors.white12,
                      color: _gold,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                Icons.chevron_right_rounded,
                color: _muted,
                semanticLabel: t(
                  'Ver experiencia y recompensas',
                  'View XP and rewards',
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _feature(bool wide) {
    final banner = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: MedalBanner(book: book, es: es),
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                t('Tu portada', 'Your cover'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            Text(
              '${book.pins.length} / 3',
              style: const TextStyle(
                color: _muted,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          book.pins.isEmpty
              ? t('Destaca hasta tres piezas.', 'Pin up to three pieces.')
              : book.pins.map((p) => p.label(es)).join('  ·  '),
          style: const TextStyle(color: _muted, fontSize: 13),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 5,
          runSpacing: 6,
          children: [for (final sky in Scenery.values) _swatch(sky)],
        ),
        const SizedBox(height: 6),
        Text(
          widget.pickCover
              ? book.backdrop.label(es)
              : t(
                  'Comparte la imagen desde Editar perfil → Portada.',
                  'Share this image from Edit profile → Cover.',
                ),
          style: const TextStyle(color: _muted, fontSize: 12, height: 1.4),
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: _panel,
        border: Border.all(color: Colors.white12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: wide
          ? Row(
              children: [
                Expanded(flex: 5, child: banner),
                const SizedBox(width: 22),
                Expanded(flex: 3, child: details),
                const SizedBox(width: 8),
              ],
            )
          : Column(children: [banner, const SizedBox(height: 10), details]),
    );
  }

  Widget _swatch(Scenery sky) {
    final active = book.backdrop == sky;
    final locked = !book.owns(sky.requiresPrize);
    final tint = Color(sky.tint);
    return Tooltip(
      message: locked
          ? '${sky.label(es)} · ${sky.requiresPrize.label(es)}'
          : sky.label(es),
      child: Semantics(
        selected: active,
        button: true,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () =>
              locked ? _details(sky.requiresPrize) : book.decorate(sky),
          child: Container(
            width: 44,
            height: 44,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                width: 2,
                color: active ? tint : Colors.transparent,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Colors.white, tint, Color.lerp(tint, _base, .7)!],
                ),
              ),
              child: Icon(
                locked
                    ? Icons.lock_outline_rounded
                    : active
                    ? Icons.check_rounded
                    : Icons.landscape_outlined,
                size: 18,
                color: _base,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(Prize p) {
    final owned = book.owns(p), pin = book.pins.contains(p);
    final tint = owned ? Color(p.tint) : _muted;
    final current = book.progress(p);
    return Material(
      key: ValueKey('prize-${p.name}'),
      clipBehavior: Clip.antiAlias,
      color: owned ? Color.lerp(_panel, tint, .06) : _panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: BorderSide(color: pin ? tint : Colors.white10),
      ),
      child: InkWell(
        onTap: () => _details(p),
        child: Stack(
          children: [
            if (book.verified && owned)
              Positioned(
                top: 10,
                left: 9,
                child: Icon(
                  Icons.verified_rounded,
                  size: 16,
                  color: const Color(0xff70ead1),
                  semanticLabel: t('Verificado por Eri', 'Verified by Eri'),
                ),
              ),
            if (pin || !owned)
              Positioned(
                top: 11,
                right: 11,
                child: Icon(
                  pin ? Icons.push_pin_rounded : Icons.lock_outline_rounded,
                  size: 16,
                  color: tint,
                  semanticLabel: pin
                      ? t('En portada', 'Pinned')
                      : t('Bloqueado', 'Locked'),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: CustomPaint(
                        size: const Size.square(100),
                        painter: PrizeFace(p, locked: !owned),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(36),
                    child: Center(
                      child: Text(
                        p.label(es),
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 2,
                        style: TextStyle(
                          color: owned ? Colors.white : _muted,
                          fontSize: 14,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    owned
                        ? (pin
                              ? t('En portada', 'Pinned')
                              : _newPieces.contains(p)
                              ? t('Nuevo', 'New')
                              : t('Conseguido', 'Earned'))
                        : '$current / ${p.goal}  ·  +${p.rarity.xp} XP',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tint,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 7),
                  LinearProgressIndicator(
                    value: current / p.goal,
                    color: tint,
                    backgroundColor: Colors.white12,
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _details(Prize p) {
    showDialog<void>(
      context: context,
      builder: (dialog) => ListenableBuilder(
        listenable: book,
        builder: (context, _) {
          final owned = book.owns(p), pinned = book.pins.contains(p);
          final sky = Scenery.values
              .where((s) => s.requiresPrize == p)
              .firstOrNull;
          final date = book.earnedOn(p);
          final remaining = _remaining(p);
          void apply(VoidCallback change) {
            change();
            Navigator.pop(dialog);
          }

          return AlertDialog(
            backgroundColor: _panel,
            surfaceTintColor: Colors.transparent,
            insetPadding: const EdgeInsets.all(18),
            scrollable: true,
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(
                    size: const Size.square(144),
                    painter: PrizeFace(p),
                  ),
                  Text(
                    p.label(es),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 22,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '${p.rarity.label(es)}  ·  +${p.rarity.xp} XP',
                    style: TextStyle(
                      color: Color(p.tint),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    p.hint(es),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: _muted, height: 1.35),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    date == null
                        ? '${t("Progreso", "Progress")}  ·  ${book.progress(p)} / ${p.goal}'
                        : t(
                            'Conseguido el ${date.day}/${date.month}/${date.year}',
                            'Earned ${date.month}/${date.day}/${date.year}',
                          ),
                    style: const TextStyle(
                      color: _gold,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (remaining.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      t('Pendiente', 'Still needed'),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      remaining,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: _muted, height: 1.45),
                    ),
                  ],
                  if (sky != null) ...[
                    const SizedBox(height: 15),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: AspectRatio(
                        aspectRatio: 3,
                        child: CustomPaint(painter: TrophyPanorama(sky, [p])),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${t("Fondo", "Backdrop")} · ${sky.label(es)}',
                      style: const TextStyle(color: _muted),
                    ),
                  ],
                  if (owned) ...[
                    const SizedBox(height: 18),
                    if (pinned) ...[
                      if (book.pins.first != p)
                        FilledButton(
                          onPressed: () => apply(() => book.feature(p)),
                          child: Text(t('Colocar al centro', 'Move to center')),
                        ),
                      OutlinedButton(
                        onPressed: () => apply(() => book.unpin(p)),
                        child: Text(t('Quitar de portada', 'Unpin')),
                      ),
                    ] else if (book.pins.length < 3)
                      FilledButton.icon(
                        onPressed: () => apply(() => book.pin(p)),
                        icon: const Icon(Icons.push_pin_rounded, size: 18),
                        label: Text(t('Destacar en portada', 'Pin to cover')),
                      )
                    else ...[
                      Text(
                        t(
                          'Elige qué pieza reemplazar',
                          'Choose a piece to replace',
                        ),
                        style: const TextStyle(color: Colors.white),
                      ),
                      for (final (i, item) in book.pins.indexed)
                        TextButton(
                          onPressed: () => apply(() => book.pin(p, replace: i)),
                          child: Text(item.label(es)),
                        ),
                    ],
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(t('Cerrar', 'Close')),
              ),
            ],
          );
        },
      ),
    );
  }
}
