import 'package:jiruhub/services/metrics/first_install.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/quick_source.dart';
import 'package:jiruhub/services/user_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/shell/desktop_theme.dart';
import 'package:jiruhub/views/widgets/shell/guide_topics.dart';
import 'setup_preferences.dart';
import 'setup_sources.dart';

/// Keep Home unmounted until the user leaves setup, so streaming previews
/// and the earlier consent banner cannot start behind the wizard.
class SetupHome extends StatelessWidget {
  const SetupHome({super.key, required this.home});
  final Widget home;

  static bool get pending =>
      !isTvEdition && JiruHubStorage.settings.get(SettingKey.setupStep) is int;

  @override
  Widget build(BuildContext context) {
    if (isTvEdition) return home;
    return ValueListenableBuilder(
      valueListenable: JiruHubStorage.settings.listenable(
        keys: [SettingKey.setupStep],
      ),
      child: home,
      builder: (context, box, child) => pending
          ? ColoredBox(
              color: const Color(0xff0c0e1c),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: EriSetup(
                    initial: box.get(SettingKey.setupStep) as int,
                  ),
                ),
              ),
            )
          : child!,
    );
  }
}

Future<void> showEriSetup(BuildContext context) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (dialog) => Dialog(
    backgroundColor: Colors.transparent,
    insetPadding: const EdgeInsets.all(12),
    child: EriSetup(onClose: () => Navigator.of(dialog).pop()),
  ),
);

class EriSetup extends StatefulWidget {
  const EriSetup({super.key, this.initial = 0, this.onClose, this.loadSources});
  final int initial;
  final VoidCallback? onClose;
  final Future<List<SetupSource>> Function()? loadSources;

  @override
  State<EriSetup> createState() => _EriSetupState();
}

class _EriSetupState extends State<EriSetup> {
  static const steps = SetupStep.values;
  late int index = widget.initial.clamp(0, steps.length - 1);
  SetupStep get step => steps[index];
  bool get firstRun => widget.onClose == null;
  late bool es;
  String t(String a, String b) => es ? a : b;
  bool busy = false;
  bool shareInstall = false;
  bool get offerInstall => firstRun &&
      JiruHubStorage.settings.get(SettingKey.installOffer) == true && FirstInstall.canOffer;
  String? error, notice;
  List<SetupSource>? sources;
  final selected = <SetupSource, QuickSourceState>{};
  DiscoverCancellation? _installation;

  @override
  void dispose() {
    _installation?.cancel();
    super.dispose();
  }

  String label(SetupStep s) => switch (s) {
    SetupStep.catalog => t('Catálogo', 'Catalog'),
    SetupStep.sources => t('Extensiones', 'Extensions'),
    SetupStep.playback => t('Reproducción', 'Playback'),
    SetupStep.extras => t('Música y avances', 'Music and trailers'),
    SetupStep.summary => t('Resumen', 'Summary'),
  };

  String get title => switch (step) {
    SetupStep.catalog => t('Tu inicio en Eri', 'Your home in Eri'),
    SetupStep.sources => t('Instala tus fuentes', 'Install your sources'),
    SetupStep.playback => t('Cómo ver tus episodios', 'How you watch episodes'),
    SetupStep.extras => t('Música y avances', 'Music and trailers'),
    SetupStep.summary => t('¡Todo listo!', 'All set!'),
  };
  String get intro => switch (step) {
    SetupStep.catalog => t(
      'Activa lo que quieras ver. Cada cambio se guarda al instante. Puedes continuar con todo apagado.',
      'Choose what to show. Changes are saved immediately. You can leave everything off.',
    ),
    SetupStep.sources => t(
      'El catálogo te ayuda a descubrir títulos. Para ver episodios, elige una fuente de Anime. Para leer, busca una de Manga o Novelas.',
      'The catalog helps you find titles. Choose an Anime source to watch episodes, or a Manga or Novels source to read.',
    ),
    SetupStep.playback => t(
      'Elige cuándo quieres que Eri avance por ti. Estos ajustes se aplican al reproductor integrado.',
      'Choose when Eri should skip ahead for you. These options apply to the built-in player.',
    ),
    SetupStep.extras => t(
      'Son servicios opcionales. Puedes ver episodios sin activar ninguno.',
      'These services are optional. You can watch episodes without either one.',
    ),
    SetupStep.summary => t(
      'Revisa tus elecciones. Para cambiar algo, pulsa la fila correspondiente.',
      'Review your choices. Select a row to change it.',
    ),
  };

  Future<void> run(Future<void> Function() action, {String? failure}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = notice = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        error =
            failure ??
            t(
              'No se guardó el cambio. Vuelve a intentarlo.',
              'Could not save the change. Try again.',
            );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void move(int next) {
    if (next == index || busy) return;
    run(() async {
      if (firstRun) await JiruHubStorage.setSetting(SettingKey.setupStep, next);
      if (mounted) {
        setState(() {
          index = next;
          selected.clear();
        });
      }
    });
  }

  void finish() => run(() async {
    if (firstRun) {
      if (shareInstall && offerInstall) await FirstInstall.accept();
      await JiruHubStorage.settings.putAll({
        SettingKey.installOffer: false,
        SettingKey.homeConsentAnswered: true,
        SettingKey.setupStep: 'done',
      });
    }
    if (mounted) widget.onClose?.call();
  });

  void load() => run(
    () async {
      final loaded = await (widget.loadSources?.call() ?? SetupSource.load());
      if (!mounted) return;
      if (loaded.isEmpty) throw StateError('Empty index');
      setState(() => sources = loaded);
    },
    failure: t(
      'No se pudo cargar la lista. Revisa la conexión y vuelve a intentarlo. También puedes seguir sin fuentes.',
      'Could not load sources. Check your connection and try again, or continue without sources.',
    ),
  );

  void install() => run(() async {
    final token = _installation = DiscoverCancellation(
      isCurrent: () => mounted,
    );
    final failed = <String>[];
    var count = 0;
    final choices = selected.entries.toList();
    for (final choice in choices) {
      if (!mounted || token.cancelled) return;
      final row = choice.key;
      setState(
        () => notice = t('Preparando ${row.name}…', 'Preparing ${row.name}…'),
      );
      try {
        await row.apply(choice.value, token);
        selected.remove(row);
        count++;
      } catch (_) {
        failed.add(row.name);
        if (row.state != choice.value) selected.remove(row);
      }
    }
    if (!mounted) return;
    _installation = null;
    notice = switch (count) {
      0 => null,
      1 => t('Se activó una fuente.', 'One source enabled.'),
      _ => t('Se activaron $count fuentes.', '$count sources enabled.'),
    };
    if (failed.isNotEmpty) {
      error = t(
        'No se pudo verificar o activar ${failed.join(', ')}. Reintenta o quita la selección.',
        'Could not verify or enable ${failed.join(', ')}. Retry or deselect.',
      );
    }
  });

  Widget sourcePage() {
    final rows = sources;
    if (rows != null) {
      return SetupSourcePicker(
        es: es,
        rows: rows,
        selected: selected,
        busy: busy,
        onChange: () => setState(() {
          error = notice = null;
        }),
      );
    }
    return Container(
      padding: const EdgeInsets.all(21),
      decoration: BoxDecoration(
        color: const Color(0xff21263c),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.extension_rounded,
            size: 32,
            color: Color(0xffffa3cc),
          ),
          const SizedBox(height: 12),
          Text(
            t('Fuentes de Eri', 'Eri sources'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 7),
          Text(
            isStoreEdition
                ? t(
                    'Al abrir la lista, Eri consulta su repositorio en GitHub. Marca las fuentes que quieras y pulsa Instalar. Solo se instalarán las que elijas.',
                    'Opening the list contacts the Eri repository on GitHub. Select the sources you want, then press Install. Only selected sources will be installed.',
                  )
                : t(
                    'Consulta las fuentes incluidas con Eri. Las que ya puedes usar aparecen como activas. Marca las demás que quieras añadir.',
                    'Browse the sources included with Eri. The ones you can use are marked active. Select others to add.',
                  ),
            style: const TextStyle(color: Color(0xffd1d5e5), height: 1.45),
          ),
          if (isStoreEdition)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: SelectableText(
                UserRepository.suggested,
                style: TextStyle(fontSize: 13, color: Color(0xff99dfdc)),
              ),
            ),
          const SizedBox(height: 18),
          FilledButton.icon(
            key: const Key('setup-load'),
            onPressed: busy ? null : load,
            icon: Icon(
              error == null ? Icons.grid_view_rounded : Icons.refresh_rounded,
              size: 18,
            ),
            label: Text(
              error != null
                  ? t('Reintentar', 'Try again')
                  : t('Ver fuentes', 'View sources'),
            ),
          ),
        ],
      ),
    );
  }

  Widget summary() {
    final box = JiruHubStorage.settings;
    bool on(String k) => box.get(k) == true;
    final active = ExtensionUtils.runtimes.values
        .where((r) => !r.extension.nsfw)
        .map((r) => r.extension.name)
        .toList();
    final skip = box.get(SettingKey.aniSkip) != false;
    String names(List<String> items, String empty) =>
        items.isEmpty ? empty : items.join(' · ');
    final lines = [
      names([
        if (on(SettingKey.homeOnlineDiscovery))
          t('Recomendaciones', 'Recommendations'),
        if (on(SettingKey.homeMetadata))
          t('Episodios agrupados', 'Grouped episodes'),
        if (on(SettingKey.discoverOnlineMetadata)) 'AniList',
      ], t('Solo contenido local', 'Local content only')),
      active.isEmpty
          ? t(
              'Sin fuentes activas. Puedes añadirlas aquí.',
              'No active sources. Add one here.',
            )
          : active.length > 3
          ? t(
              '${active.length} fuentes activas',
              '${active.length} active sources',
            )
          : active.join(' · '),
      !skip
          ? t('Detección desactivada', 'Detection off')
          : names([
              if (box.get(SettingKey.introAutoSkip) != false)
                t('Saltar intro', 'Skip intro'),
              if (box.get(SettingKey.creditsAutoNext) != false)
                t('Siguiente en créditos', 'Next at credits'),
            ], t('Saltos manuales', 'Manual skipping')),
      names([
        if (on(SettingKey.animeThemesEnabled)) 'AnimeThemes',
        if (on(SettingKey.homeYouTubePreview))
          JiruHubStorage.trailerAudio.soundEnabled
              ? t('YouTube con sonido', 'YouTube with sound')
              : t('YouTube en silencio', 'Muted YouTube'),
      ], t('Desactivados', 'Off')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, line) in lines.indexed)
          ListTile(
            key: ValueKey('setup-edit-$i'),
            dense: true,
            title: Text(
              label(steps[i]),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            subtitle: Text(
              line,
              style: const TextStyle(color: Color(0xffc1c9df), fontSize: 13),
            ),
            trailing: const Icon(Icons.edit_outlined, size: 18),
            onTap: busy ? null : () => move(i),
          ),
        if (offerInstall)
          CheckboxListTile(
            value: shareInstall,
            onChanged: busy ? null : (v) => setState(() => shareInstall = v == true),
            title: Text(t('Ayudar a contar instalaciones', 'Help count installs')),
            subtitle: Text(t(
              'Opcional. Enviar a Eri un código aleatorio, la plataforma y la versión inicial. Al iniciar sesión se comprueba si es una cuenta de pruebas.',
              'Optional. Send Eri a random code, platform and initial version. Signing in checks for test accounts.',
            )),
          ),
        const SizedBox(height: 14),
        Text(
          t(
            'Busca un título en Descubrir. Puedes volver a esta guía desde Ayuda → Configurar Eri.',
            'Find a title in Discover. To repeat this guide, open Help → Set up Eri.',
          ),
          style: const TextStyle(color: Color(0xff99dfdc), height: 1.4),
        ),
      ],
    );
  }

  Widget rail() {
    return SizedBox(
      width: 252,
      child: ColoredBox(
        color: const Color(0xff191e34),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(
                    'assets/community/welcome.webp',
                    fit: BoxFit.cover,
                    alignment: const Alignment(.71, -.4),
                    cacheWidth: 680,
                    excludeFromSemantics: true,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Color(0x10191e34),
                          Color(0xff191e34),
                        ],
                        stops: [0, .5, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 6,
                    left: 22,
                    right: 12,
                    child: Text(
                      t('Configura Eri', 'Set up Eri'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 23,
                        letterSpacing: -.6,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
              child: Column(
                children: [
                  for (final (i, s) in steps.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Material(
                        color: i == index
                            ? const Color(0xff3b2b47)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: busy || i >= index || selected.isNotEmpty
                              ? null
                              : () => move(i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 12,
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 14,
                                  backgroundColor: i == index
                                      ? const Color(0xffff9ecb)
                                      : i < index
                                      ? const Color(0xff244547)
                                      : const Color(0xff2b3048),
                                  child: i < index
                                      ? const Icon(
                                          Icons.check_rounded,
                                          color: Color(0xff83ead9),
                                          size: 18,
                                        )
                                      : Text(
                                          '${i + 1}',
                                          style: TextStyle(
                                            color: i == index
                                                ? const Color(0xff301427)
                                                : const Color(0xffd2d6eb),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13,
                                          ),
                                        ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    label(s),
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: i == index
                                          ? const Color(0xffffacd3)
                                          : const Color(0xffd2d6eb),
                                      fontWeight: i == index
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget controls(bool narrow) {
    final last = step == SetupStep.summary;
    final picking = step == SetupStep.sources && selected.isNotEmpty;
    final activating =
        picking && selected.values.every((s) => s == QuickSourceState.disabled);
    final nextLabel = last
        ? (firstRun ? t('Ir a Inicio', 'Go home') : t('Listo', 'Done'))
        : picking
        ? '${activating ? t("Activar", "Enable") : t("Instalar", "Install")} (${selected.length})'
        : t('Siguiente', 'Next');
    return Row(
      children: [
        if (index > 0)
          IconButton(
            key: const Key('setup-back'),
            onPressed: busy ? null : () => move(index - 1),
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: t('Atrás', 'Back'),
          ),
        if (busy)
          const Padding(
            padding: EdgeInsets.all(10),
            child: SizedBox.square(
              dimension: 19,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const Key('setup-next'),
              onPressed: busy
                  ? null
                  : last
                  ? finish
                  : picking
                  ? install
                  : () => move(index + 1),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: EdgeInsets.symmetric(
                  horizontal: narrow ? 13 : 24,
                  vertical: 10,
                ),
              ),
              icon: Icon(
                last
                    ? Icons.check_rounded
                    : picking
                    ? Icons.download_rounded
                    : Icons.arrow_forward_rounded,
                size: 19,
              ),
              label: Text(
                nextLabel,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    es = eriSpanish(context);
    return Theme(
      data: desktopMaterialTheme,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 965, maxHeight: 646),
          child: Material(
            color: const Color(0xff141829),
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: const BorderSide(color: Colors.white12),
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final wide =
                    box.maxWidth >= 792 &&
                    box.maxHeight >= 494 &&
                    scale <= 1.24;
                final narrow = box.maxWidth < 510 || scale > 1.4;
                final pad = narrow ? 16.0 : 26.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide) rail(),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: EdgeInsets.fromLTRB(pad, 10, pad - 8, 0),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      t(
                                        'Paso ${index + 1} de ${steps.length}',
                                        'Step ${index + 1} of ${steps.length}',
                                      ),
                                      style: const TextStyle(
                                        color: Color(0xffffacd3),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (step != SetupStep.summary)
                                    TextButton(
                                      key: const Key('setup-skip'),
                                      onPressed: busy ? null : finish,
                                      child: Text(
                                        firstRun
                                            ? t('Omitir', 'Skip')
                                            : t('Cerrar', 'Close'),
                                        style: const TextStyle(
                                          color: Color(0xffc2c7dd),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: pad,
                              vertical: 7,
                            ),
                            child: Row(
                              children: [
                                for (int i = 0; i < steps.length; i++)
                                  Expanded(
                                    child: Container(
                                      height: 4,
                                      margin: EdgeInsets.only(
                                        right: i == steps.length - 1 ? 0 : 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: i <= index
                                            ? const Color(0xffff9ecb)
                                            : const Color(0xff323850),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: SingleChildScrollView(
                              primary: false,
                              key: ValueKey('setup-scroll-$index'),
                              padding: EdgeInsets.fromLTRB(pad, 12, pad, 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Semantics(
                                    header: true,
                                    liveRegion: true,
                                    child: Text(
                                      title,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: narrow ? 24 : 29,
                                        letterSpacing: -.6,
                                        height: 1.14,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    intro,
                                    style: const TextStyle(
                                      color: Color(0xffc4cbe1),
                                      fontSize: 14,
                                      height: 1.4,
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  ValueListenableBuilder(
                                    valueListenable:
                                        ExtensionUtils.runtimeChanges,
                                    builder: (context, _, _) => switch (step) {
                                      SetupStep.sources => sourcePage(),
                                      SetupStep.summary => summary(),
                                      _ => SetupPreferences(
                                        step: step,
                                        es: es,
                                        busy: busy,
                                        save: run,
                                      ),
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (error != null || notice != null)
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: box.maxHeight * .18,
                              ),
                              child: SingleChildScrollView(
                                primary: false,
                                padding: EdgeInsets.symmetric(
                                  horizontal: pad,
                                  vertical: 5,
                                ),
                                child: Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    [?notice, ?error].join(' '),
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: error == null
                                          ? const Color(0xff88ebce)
                                          : const Color(0xffffb4aa),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          const Divider(height: 1, color: Colors.white12),
                          Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: pad,
                              vertical: 12,
                            ),
                            child: controls(narrow),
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
}
