import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/controllers/application_controller.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/settings/settings_category_layout.dart';
import 'package:jiruhub/views/widgets/shell/neon_background.dart';

class AppearanceSettings extends StatelessWidget {
  const AppearanceSettings({super.key, required this.es});
  final bool es;
  String t(String a, String b) => es ? a : b;
  @override
  Widget build(BuildContext context) {
    final style = Appearance.shared;
    Future<void> followArtwork() async {
      if (!GetPlatform.isAndroid || !Get.isRegistered<ApplicationController>())
        return;
      final controller = Get.find<ApplicationController>();
      if (!controller.desktopPalette.value) await controller.changeTheme('eri');
    }

    return Obx(() {
      final data = style.values.value;
      final palette =
          style.palette ??
          (Get.isRegistered<PaletteController>()
              ? Get.find<PaletteController>().chrome
              : SameeriPalette.fallback);
      final choices = {
        'auto': (t('Automática', 'Automatic'), 0xff73e4d0),
        'neutral': (t('Oscuro neutro', 'Neutral dark'), 0xffc6cee0),
        'neon': (t('Morado neón', 'Neon purple'), 0xffb99aff),
        'amber': (t('Ámbar', 'Amber'), 0xffffae67),
      };
      final columns = data['columns'] as int;
      final pattern = style.pattern.value;
      final preview = _CatalogPreview(
        es: es,
        palette: palette,
        pattern: pattern,
        columns: columns,
      );
      final controls = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Columnas del catálogo', 'Catalog columns'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final n in [4, 6, 8])
                ChoiceChip(
                  backgroundColor: palette.background,
                  labelStyle: const TextStyle(color: Colors.white),
                  selectedColor: Color.lerp(
                    palette.surface,
                    palette.accent,
                    .19,
                  ),
                  checkmarkColor: palette.accent,
                  side: BorderSide(
                    color: palette.accent.withValues(alpha: .25),
                  ),
                  key: ValueKey('columns-$n'),
                  showCheckmark: false,
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 36,
                        height: 14,
                        child: Row(
                          children: [
                            for (int i = 0; i < n; i++)
                              Expanded(
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: .75,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(1.5),
                                    color: columns == n
                                        ? palette.accent
                                        : Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant
                                              .withValues(alpha: .6),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('$n'),
                    ],
                  ),
                  selected: columns == n,
                  onSelected: (_) => style.update({'columns': n}),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            t('Paleta de colores', 'Color palette'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 5,
            children: [
              for (final item in choices.entries)
                ChoiceChip(
                  backgroundColor: palette.background,
                  labelStyle: const TextStyle(color: Colors.white),
                  selectedColor: Color.lerp(
                    palette.surface,
                    palette.accent,
                    .19,
                  ),
                  checkmarkColor: palette.accent,
                  side: BorderSide(
                    color: palette.accent.withValues(alpha: .25),
                  ),
                  key: ValueKey('palette-${item.key}'),
                  avatar: CircleAvatar(backgroundColor: Color(item.value.$2)),
                  label: Text(item.value.$1),
                  selected:
                      data['palette'] == item.key &&
                      (item.key != 'auto' || data['accent'] == null),
                  onSelected: (_) async {
                    if (item.key == 'auto') await followArtwork();
                    await style.update({'palette': item.key, 'accent': null});
                  },
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            t(
              'Automática adapta los colores al anime. Elegir un acento fija la paleta hasta que vuelvas a Automática.',
              'Automatic follows the anime artwork. Choosing an accent fixes the palette until you select Automatic again.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          Text(
            t('Color de acento', 'Accent color'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final hex in [
                '#FFA3C2',
                '#B99AFF',
                '#8FC6FF',
                '#81EAD7',
                '#FFCC75',
                '#FF966E',
              ])
                Semantics(
                  selected: data['accent'] == hex,
                  button: true,
                  child: Tooltip(
                    message: hex,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => style.update({'accent': hex}),
                      child: Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(
                            0xff000000 | int.parse(hex.substring(1), radix: 16),
                          ),
                        ),
                        child: data['accent'] == hex
                            ? const Icon(
                                Icons.check,
                                size: 19,
                                color: Colors.black87,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: 300,
            child: TextFormField(
              key: ValueKey(data['accent']),
              initialValue: data['accent'] as String?,
              decoration: InputDecoration(
                labelText: t('Color hexadecimal', 'Hex color'),
                hintText: '#B99AFF',
                prefixIcon: Icon(Icons.circle, color: palette.accent, size: 19),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.clear),
                  tooltip: t('Quitar acento', 'Clear accent'),
                  onPressed: () => style.update({'accent': null}),
                ),
              ),
              autovalidateMode: AutovalidateMode.onUserInteraction,
              validator: (v) =>
                  v == null ||
                      v.isEmpty ||
                      Appearance.valid({'accent': v}).isNotEmpty
                  ? null
                  : t('Usa el formato #RRGGBB', 'Use #RRGGBB'),
              onChanged: (v) {
                if (v.isEmpty || Appearance.valid({'accent': v}).isNotEmpty) {
                  style.update({'accent': v.isEmpty ? null : v});
                }
              },
            ),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            key: const ValueKey('appearance-reset'),
            icon: const Icon(Icons.restore),
            onPressed: () async {
              await Future.wait([
                followArtwork(),
                style.setPattern(BackgroundPattern.prism),
                style.update(Appearance.defaults),
              ]);
            },
            label: Text(
              t('Restablecer valores por defecto', 'Restore defaults'),
            ),
          ),
        ],
      );
      return SettingsSection(
        icon: Icons.palette_outlined,
        title: t('Personalización', 'Personalization'),
        subTitle: t(
          'Las columnas se aplican a las cuadrículas de búsqueda, Inicio y favoritos. Las ventanas pequeñas muestran menos columnas. Los carruseles mantienen su tamaño.',
          'Columns apply to search, Home and favorites grids. Small windows show fewer columns. Carousels retain their size.',
        ),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth >= 660 &&
                  MediaQuery.textScalerOf(context).scale(14) < 19) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 10, child: controls),
                    const SizedBox(width: 20),
                    Expanded(flex: 11, child: preview),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: preview,
                    ),
                  ),
                  const SizedBox(height: 16),
                  controls,
                ],
              );
            },
          ),
        ),
      );
    });
  }
}

class _PatternPicker extends StatelessWidget {
  const _PatternPicker({
    required this.es,
    required this.palette,
    required this.pattern,
  });
  final bool es;
  final SameeriPalette palette;
  final BackgroundPattern pattern;

  @override
  Widget build(BuildContext context) {
    String t(String a, String b) => es ? a : b;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(
          t('Fondo de este dispositivo', 'Background on this device'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, box) {
            // Keep four previews on one line or switch to pairs at larger font sizes.
            const gap = 8.0;
            const insets = 12.0;
            final label = MediaQuery.textScalerOf(context).scale(13) * 4.5;
            final columns = box.maxWidth >= 4 * (label + insets) + 3 * gap
                ? 4
                : 2;
            final width = ((box.maxWidth + gap) / columns - gap - insets)
                .floorToDouble()
                .clamp(48.0, 120.0);
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final item in BackgroundPattern.values)
                  _choice(item, width),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _choice(BackgroundPattern item, double width) {
    String t(String a, String b) => es ? a : b;
    return ChoiceChip(
      key: ValueKey('pattern-${item.name}'),
      selected: item == pattern,
      showCheckmark: false,
      side: BorderSide(
        color: item == pattern ? palette.accentSoft : Colors.white24,
      ),
      selectedColor: palette.surface,
      backgroundColor: palette.background,
      labelPadding: EdgeInsets.zero,
      padding: const EdgeInsets.all(5),
      label: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: width,
              height: 42,
              child: GlassBackground(
                palette: palette,
                pattern: item,
                child: item == pattern
                    ? Align(
                        alignment: const Alignment(.86, -.78),
                        child: CircleAvatar(
                          radius: 8,
                          backgroundColor: palette.accentSoft,
                          child: const Icon(
                            Icons.check,
                            color: Colors.black,
                            size: 12,
                          ),
                        ),
                      )
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(switch (item) {
            BackgroundPattern.prism => t('Prisma', 'Prism'),
            BackgroundPattern.waves => t('Ondas', 'Waves'),
            BackgroundPattern.orbits => t('Órbitas', 'Orbits'),
            BackgroundPattern.plain => t('Liso', 'Plain'),
          }, style: const TextStyle(color: Colors.white, fontSize: 13)),
        ],
      ),
      onSelected: (_) => Appearance.shared.setPattern(item),
    );
  }
}

/// A scaled desktop sample. The built-in art works offline and never sends
/// a user's favorites, history or artwork to a remote image service.
class _CatalogPreview extends StatelessWidget {
  const _CatalogPreview({
    required this.columns,
    required this.palette,
    required this.pattern,
    required this.es,
  });
  final bool es;
  final int columns;
  final SameeriPalette palette;
  final BackgroundPattern pattern;
  static const art = [
    'a0',
    'c0',
    'a1',
    'c2',
    'a3',
    'a5',
    'c1',
    'a2',
    'a4',
    'welcome',
    'c2',
    'a0',
    'a1',
    'c0',
    'a5',
    'a3',
  ];
  Widget _header() => Row(
    children: [
      Icon(Icons.grid_view_rounded, color: palette.accent, size: 25),
      const SizedBox(width: 10),
      Text(
        es ? 'Descubrir' : 'Discover',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 23,
          fontWeight: FontWeight.bold,
        ),
      ),
      const Spacer(),
      Icon(Icons.search_rounded, color: palette.accent, size: 24),
      const SizedBox(width: 12),
      CircleAvatar(
        radius: 15,
        backgroundColor: palette.accent,
        child: Icon(Icons.person, size: 20, color: palette.onAccent),
      ),
    ],
  );

  Widget _categories() {
    final labels = es
        ? ['Tendencias', 'Populares', 'En emisión']
        : ['Trending', 'Popular', 'Airing'];
    return Row(
      children: [
        for (final (i, name) in labels.indexed)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: i == 0 ? palette.accent : palette.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Text(
              name,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: i == 0 ? palette.onAccent : Colors.white,
              ),
            ),
          ),
      ],
    );
  }

  Widget _cover(int i, double width) {
    final image = Image.asset(
      'assets/community/${art[i % art.length]}.webp',
      fit: BoxFit.cover,
      cacheWidth: 340,
      excludeFromSemantics: true,
    );
    final badge = CircleAvatar(
      radius: 12,
      backgroundColor: palette.accent,
      child: Icon(Icons.bookmark_rounded, color: palette.onAccent, size: 16),
    );
    return SizedBox(
      width: width,
      key: ValueKey('sample-cover-$i'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  image,
                  if (i == 0) Positioned(top: 5, right: 5, child: badge),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Container(
            height: 5,
            width: width * (i.isEven ? .82 : .65),
            decoration: BoxDecoration(
              color: Colors.white60,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid() {
    const gap = 10.0;
    final width = (504 - (columns - 1) * gap) / columns;
    final count = columns == 8 ? 24 : columns * 2;
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Wrap(
        spacing: gap,
        runSpacing: 13,
        children: [for (int i = 0; i < count; i++) _cover(i, width)],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(),
          const SizedBox(height: 16),
          FittedBox(fit: BoxFit.scaleDown, child: _categories()),
          const SizedBox(height: 16),
          Expanded(child: _grid()),
        ],
      ),
    );
    final sample = GlassBackground(
      key: const ValueKey('catalog-preview'),
      artwork: Appearance.shared.palette == null,
      light:
          Theme.of(context).brightness == Brightness.light &&
          Appearance.shared.palette == null,
      palette: palette,
      pattern: pattern,
      child: content,
    );
    final screen = MediaQuery.withNoTextScaling(
      child: SizedBox(width: 540, height: 400, child: sample),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          es ? 'Vista previa' : 'Preview',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        Semantics(
          label: es
              ? 'Vista previa de $columns columnas'
              : 'Preview of $columns columns',
          image: true,
          child: ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: AspectRatio(
                aspectRatio: 1.35,
                child: FittedBox(fit: BoxFit.cover, child: screen),
              ),
            ),
          ),
        ),
        _PatternPicker(es: es, palette: palette, pattern: pattern),
      ],
    );
  }
}
