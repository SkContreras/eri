import 'dart:io';
import 'package:jiruhub/views/pages/settings/settings_page.dart';

import 'package:flutter/material.dart';
import 'package:get/get.dart' show Get, Inst;
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/dialogs/extension_repositories.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'package:jiruhub/views/widgets/home/initial_setup.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';
import 'guide_topics.dart';

export 'guide_topics.dart' show GuideTopic, eriSpanish;

class EriGuideHost extends InheritedWidget {
  const EriGuideHost({super.key, required this.openRoom, required super.child});
  final VoidCallback openRoom;
  @override
  bool updateShouldNotify(EriGuideHost oldWidget) =>
      openRoom != oldWidget.openRoom;
}

const mobileDestinations = [
  '/',
  '/search',
  '/extension',
  '/settings',
  '/downloads',
  '/identify',
  '/favorites',
  '/music',
  '/news',
  '/extension_repo',
];

void openEriPage(BuildContext context, String path) {
  if (Platform.isAndroid && path == '/settings?section=account') {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const SettingsPage(account: true)),
    );
    return;
  }
  if (path == 'setup') {
    if (!SetupHome.pending) {
      showEriSetup(context);
      return;
    }
    path = '/';
  }
  if (isStoreEdition && path == 'store-catalog') {
    showExtensionRepositories(context, suggested: true);
    return;
  }
  if (path == 'source') {
    chooseFirstSource(context);
    return;
  }
  if (path == 'room') {
    context.getInheritedWidgetOfExactType<EriGuideHost>()?.openRoom();
    return;
  }
  final mobile = Platform.isAndroid;
  final index = (mobile ? mobileDestinations : desktopTabs).indexOf(
    Uri.parse(path).path,
  );
  if (index < 0) return;
  Get.find<MainController>().changeTab(index);
  if (!mobile) router.go(path);
}

GuideTopic? guideTopicForPage(Uri page, List<GuideEntry> topics) {
  if (page.path == '/extension') {
    return isStoreEdition ? GuideTopic.repository : GuideTopic.source;
  }
  if (page.path == '/settings') {
    if (page.queryParameters['section'] == 'account' &&
        topics.any((e) => e.topic == GuideTopic.account)) {
      return GuideTopic.account;
    }
    return GuideTopic.preferences;
  }
  return topics.where((e) => e.path == page.path).firstOrNull?.topic;
}

Future<void> showEriGuide(BuildContext context, {GuideTopic? topic}) async {
  final es = eriSpanish(context);
  final current = Platform.isAndroid
      ? null
      : router.routeInformationProvider.value.uri;
  final topics = guideEntries(es: es, desktop: !Platform.isAndroid);
  final selected =
      topic ?? (current == null ? null : guideTopicForPage(current, topics));
  final target = await showDialog<String>(
    context: context,
    builder: (_) =>
        EriGuide(es: es, desktop: !Platform.isAndroid, initial: selected),
  );
  if (context.mounted && target != null) openEriPage(context, target);
}

class EriGuide extends StatefulWidget {
  const EriGuide({
    super.key,
    required this.es,
    required this.desktop,
    this.initial,
  });
  final bool es, desktop;
  final GuideTopic? initial;

  @override
  State<EriGuide> createState() => _EriGuideState();
}

class _EriGuideState extends State<EriGuide> {
  final _search = TextEditingController();
  late GuideTopic? _selected = widget.initial;
  late final _entries = guideEntries(es: widget.es, desktop: widget.desktop);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final es = widget.es;
    final matches = _entries.where((e) => e.matches(_search.text)).toList();
    final current = matches.where((e) => e.topic == _selected).firstOrNull;
    final entry = current ?? matches.firstOrNull;
    final theme = Theme.of(context);
    // Keep text, inputs and controls legible on the navy guide in light mode.
    final guideTheme = theme.brightness == Brightness.dark
        ? theme
        : ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: theme.colorScheme.primary,
              brightness: Brightness.dark,
            ),
          );
    final primary = guideTheme.colorScheme.primary;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Theme(
      data: guideTheme,
      child: Dialog(
        backgroundColor: const Color(0xff141829),
        insetPadding: const EdgeInsets.all(12),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Colors.white12),
        ),
        child: SizedBox(
          width: 860,
          height: 565,
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 690 && scale < 1.45;
              final reading = !wide && current != null;
              final title = Row(
                children: [
                  if (reading)
                    IconButton(
                      tooltip: es ? 'Ver todos los temas' : 'All topics',
                      onPressed: () => setState(() => _selected = null),
                      icon: const Icon(Icons.arrow_back_rounded),
                    )
                  else ...[
                    Icon(Icons.auto_stories_rounded, color: primary, size: 23),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      es ? 'Guía de Eri' : 'Eri guide',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 21,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              );
              final list = ListView(
                primary: false,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                children: [
                  TextField(
                    controller: _search,
                    onChanged: (_) => setState(() => _selected = null),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) {
                      if (matches.isNotEmpty) {
                        setState(() => _selected = matches.first.topic);
                      }
                    },
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: es ? 'Borrar búsqueda' : 'Clear search',
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () => setState(() {
                                _search.clear();
                                _selected = null;
                              }),
                            ),
                      hintText: es ? 'Buscar una función' : 'Find a feature',
                      hintStyle: const TextStyle(
                        fontSize: 14,
                        color: Color(0xffb5b8d1),
                      ),
                      filled: true,
                      fillColor: const Color(0xff252a40),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_search.text.isEmpty)
                    ListTile(
                      key: const Key('guide-setup'),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      leading: const Icon(Icons.tune_rounded, size: 20),
                      title: Text(
                        es ? 'Configurar Eri' : 'Set up Eri',
                        style: TextStyle(
                          color: primary,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.arrow_forward_rounded,
                        size: 17,
                      ),
                      onTap: () => Navigator.pop(context, 'setup'),
                    ),
                  if (matches.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        es
                            ? 'Sin coincidencias. Prueba con «fuente» o «descargas».'
                            : 'No matches. Try “source” or “downloads”.',
                      ),
                    ),
                  for (final e in matches)
                    ListTile(
                      selected: wide && e == entry,
                      selectedColor: primary,
                      selectedTileColor: primary.withValues(alpha: .12),
                      dense: true,
                      minTileHeight: 46,
                      minLeadingWidth: 20,
                      horizontalTitleGap: 12,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      leading: Icon(e.icon, size: 20),
                      title: Text(
                        e.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      trailing: wide
                          ? null
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: () => setState(() => _selected = e.topic),
                    ),
                ],
              );
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
                    child: title,
                  ),
                  const Divider(height: 1, color: Colors.white12),
                  Expanded(
                    child: wide
                        ? Row(
                            children: [
                              SizedBox(
                                width: box.maxWidth * .37,
                                child: Material(
                                  color: const Color(0xff101425),
                                  child: list,
                                ),
                              ),
                              const VerticalDivider(
                                width: 1,
                                color: Colors.white10,
                              ),
                              Expanded(
                                child: entry == null
                                    ? const Center(
                                        child: Icon(
                                          Icons.search_off_rounded,
                                          size: 60,
                                          color: Colors.white24,
                                        ),
                                      )
                                    : _article(entry, primary),
                              ),
                            ],
                          )
                        : reading
                        ? _article(current, primary)
                        : list,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _article(GuideEntry entry, Color accent) => ListView(
    key: ValueKey(entry.topic),
    primary: false,
    padding: EdgeInsets.all(widget.desktop ? 28 : 20),
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Icon(entry.icon, color: accent, size: 30),
        ),
      ),
      const SizedBox(height: 16),
      Semantics(
        header: true,
        child: Text(
          entry.title,
          style: const TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            height: 1.15,
          ),
        ),
      ),
      for (final (index, step) in entry.steps.indexed) ...[
        Padding(
          padding: const EdgeInsets.only(top: 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: const Color(0xff2d334c),
                child: Text(
                  '${index + 1}',
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  step,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.45,
                    color: Color(0xffd7d9e8),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (isStoreEdition && entry.topic == GuideTopic.repository)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              // Reserve the screenshot's space before decoding so the
              // catalog button doesn't move while the user scrolls.
              child: AspectRatio(
                aspectRatio: index == 0 ? 606 / 72 : 606 / 212,
                child: Image.asset(
                  'assets/store_guide/${widget.es ? 'es' : 'en'}-${index + 1}.png',
                  excludeFromSemantics: true,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
      ],
      const SizedBox(height: 26),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
          onPressed: () => Navigator.pop(context, entry.path),
          icon: const Icon(Icons.arrow_forward_rounded, size: 18),
          label: Text(entry.button),
        ),
      ),
    ],
  );
}
