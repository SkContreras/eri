import 'package:flutter/material.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'package:jiruhub/views/widgets/shell/eri_guide.dart';

/// Local artwork and shortcuts only. Nothing is fetched to render this page.
class EriStart extends StatelessWidget {
  const EriStart({
    super.key,
    required this.hasSources,
    required this.onStart,
    required this.onHelp,
    required this.desktop,
  });
  final bool hasSources, desktop;
  final VoidCallback onStart;
  final void Function(GuideTopic?) onHelp;

  @override
  Widget build(BuildContext context) {
    final es = eriSpanish(context);
    String t(String a, String b) => es ? a : b;
    final wideScale = MediaQuery.textScalerOf(context).scale(14) > 18;
    final items = [
      (
        Icons.favorite_rounded,
        const Color(0xffff91bf),
        t('Mi biblioteca', 'My library'),
        t('Guarda tus títulos favoritos.', 'Save your favorite titles.'),
        GuideTopic.library,
      ),
      (
        Icons.image_search_rounded,
        const Color(0xff83e2db),
        t('Identificar anime', 'Identify anime'),
        t(
          'Encuentra una serie con una captura.',
          'Find a series from a screenshot.',
        ),
        GuideTopic.identify,
      ),
      if (desktop)
        (
          Icons.headphones_rounded,
          const Color(0xffb7a3ff),
          t('Música', 'Music'),
          t(
            'Escucha openings y endings.',
            'Listen to opening and ending themes.',
          ),
          GuideTopic.music,
        ),
      (
        Icons.download_rounded,
        const Color(0xffffc685),
        t('Descargas', 'Downloads'),
        t('Mira episodios sin conexión.', 'Watch episodes offline.'),
        GuideTopic.downloads,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 610 || wideScale;
        final compact = box.maxWidth < 840;
        final inset = narrow
            ? 20.0
            : compact
            ? 28.0
            : 38.0;
        final columns = (!wideScale && box.maxWidth >= (desktop ? 890 : 680))
            ? items.length
            : !wideScale && box.maxWidth >= 510
            ? 2
            : 1;
        final w = (box.maxWidth - (columns - 1) * 12) / columns;
        final pixelWidth =
            (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .ceil()
                .clamp(320, 1672);
        const rose = Color(0xffff94bc);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: ColoredBox(
                color: const Color(0xff191f42),
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      top: 0,
                      right: 0,
                      bottom: narrow ? null : 0,
                      height: narrow ? 175 : null,
                      child: Image.asset(
                        'assets/community/welcome.webp',
                        cacheWidth: pixelWidth,
                        fit: BoxFit.cover,
                        alignment: const Alignment(.75, -.50),
                        excludeFromSemantics: true,
                      ),
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      right: 0,
                      bottom: narrow ? null : 0,
                      height: narrow ? 176 : null,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: narrow
                              ? const LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Color(0xff191f42),
                                  ],
                                  stops: [.46, 1],
                                )
                              : const LinearGradient(
                                  colors: [
                                    Color(0xff141833),
                                    Color(0xec191d3d),
                                    Color(0x33141b37),
                                    Color(0x00141b37),
                                  ],
                                  stops: [0, .32, .61, 1],
                                ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        inset,
                        narrow ? 142 : 34,
                        inset,
                        narrow ? 22 : 34,
                      ),
                      child: SizedBox(
                        width: narrow ? double.infinity : box.maxWidth * .50,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (hasSources && !isStoreEdition)
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  backgroundColor: const Color(0xff362741),
                                  foregroundColor: rose,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 9,
                                  ),
                                ),
                                onPressed: () => chooseFirstSource(context),
                                icon: const Icon(
                                  Icons.layers_outlined,
                                  size: 18,
                                ),
                                label: Text(t('Ver fuentes', 'View sources')),
                              )
                            else
                              Row(
                                children: [
                                  const Icon(
                                    Icons.auto_awesome_rounded,
                                    color: rose,
                                    size: 17,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      hasSources
                                          ? t('FUENTE LISTA', 'SOURCE READY')
                                          : t('PRIMEROS PASOS', 'GET STARTED'),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 11.5,
                                        letterSpacing: 1.65,
                                        color: rose,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            const SizedBox(height: 13),
                            Semantics(
                              header: true,
                              child: Text(
                                hasSources
                                    ? t(
                                        '¿Qué quieres ver?',
                                        'What will you watch?',
                                      )
                                    : t('Bienvenido a Eri', 'Welcome to Eri'),
                                style: TextStyle(
                                  fontSize: narrow
                                      ? 30
                                      : compact
                                      ? 34
                                      : 42,
                                  height: 1.08,
                                  letterSpacing: -1.35,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 396),
                              child: Text(
                                hasSources
                                    ? t(
                                        'Busca un título en tus fuentes. Abre su ficha para elegir un episodio o guardarlo en tu biblioteca.',
                                        'Search your sources. Open a title to choose an episode or save it to your library.',
                                      )
                                    : t(
                                        'Agrega una fuente para conectar tu primer catálogo de anime, manga o novelas. Puedes empezar sin cuenta.',
                                        'Add a source to connect your first anime, manga or novel catalog. You can start without an account.',
                                      ),
                                style: const TextStyle(
                                  color: Color(0xffe2e5f5),
                                  fontSize: 15.5,
                                  height: 1.43,
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  key: const ValueKey('eri-start-action'),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: rose,
                                    foregroundColor: const Color(0xff261425),
                                    minimumSize: const Size(0, 46),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 19,
                                      vertical: 13,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    textStyle: Theme.of(context)
                                        .textTheme
                                        .labelLarge
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                  ),
                                  onPressed: onStart,
                                  icon: Icon(
                                    hasSources
                                        ? Icons.search_rounded
                                        : Icons.add_rounded,
                                    size: 20,
                                  ),
                                  label: Text(
                                    hasSources
                                        ? t('Buscar títulos', 'Find titles')
                                        : t('Agregar fuente', 'Add source'),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 46),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 13,
                                    ),
                                    foregroundColor: Colors.white,
                                    backgroundColor: const Color(0x55121931),
                                    side: const BorderSide(
                                      color: Colors.white38,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  onPressed: () => onHelp(
                                    hasSources
                                        ? GuideTopic.discover
                                        : isStoreEdition && desktop
                                        ? GuideTopic.repository
                                        : GuideTopic.source,
                                  ),
                                  icon: const Icon(
                                    Icons.auto_stories_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    t('Cómo empezar', 'How to start'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      t('Explora Eri', 'Explore Eri'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontWeight: FontWeight.w800,
                        fontSize: 21,
                        letterSpacing: -.55,
                      ),
                    ),
                  ),
                ),
                if (!wideScale && box.maxWidth > 330)
                  TextButton.icon(
                    onPressed: () => onHelp(null),
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                    label: Text(t('Ver toda la guía', 'Full guide')),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (icon, color, title, caption, topic) in items)
                  SizedBox(
                    width: w,
                    child: _LearnTile(
                      icon: icon,
                      color: color,
                      title: title,
                      caption: caption,
                      onTap: () => onHelp(topic),
                      horizontal: columns == 1,
                    ),
                  ),
              ],
            ),
            if (wideScale || box.maxWidth <= 330)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => onHelp(null),
                  child: Text(t('Ver toda la guía', 'Full guide')),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _LearnTile extends StatelessWidget {
  const _LearnTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.caption,
    required this.onTap,
    required this.horizontal,
  });
  final IconData icon;
  final Color color;
  final String title, caption;
  final VoidCallback onTap;
  final bool horizontal;
  @override
  Widget build(BuildContext context) {
    final badge = Container(
      width: 38,
      height: 38,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: color, size: 22),
    );
    const arrow = Icon(
      Icons.arrow_outward_rounded,
      size: 18,
      color: Color(0xffb4b9d1),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 15.5,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 5),
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: horizontal
                ? 0
                : MediaQuery.textScalerOf(context).scale(13.5) * 2.72,
          ),
          child: Text(
            caption,
            style: const TextStyle(
              color: Color(0xffbcc2da),
              fontSize: 13.5,
              height: 1.36,
            ),
          ),
        ),
      ],
    );
    return Material(
      color: const Color(0xff191e31),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xff30364d)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: color.withValues(alpha: .08),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: horizontal
              ? Row(
                  children: [
                    badge,
                    const SizedBox(width: 14),
                    Expanded(child: text),
                    arrow,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [badge, arrow],
                    ),
                    const SizedBox(height: 12),
                    text,
                  ],
                ),
        ),
      ),
    );
  }
}
