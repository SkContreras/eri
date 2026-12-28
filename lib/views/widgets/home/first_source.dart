import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart' show Get, GetNavigation, Inst;
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/catalog_navigation.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/services/quick_source.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/dialogs/add_url_source_dialog.dart';
import 'package:jiruhub/views/pages/extension/extension_repo_page.dart';
import 'package:jiruhub/views/pages/search/extension_searcher_page.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';
import 'package:jiruhub/views/widgets/shell/guide_topics.dart';

enum SourceChoice { repository, address, added, manage, open }

typedef SourceResult = ({SourceChoice choice, QuickSource? source});

Future<bool> chooseFirstSource(
  BuildContext context, {
  ExtensionType? type,
  String query = '',
  bool forTitle = false,
  DiscoverCancellation? cancellation,
}) async {
  if (isStoreEdition) {
    return await showAddUrlSourceDialog(
          context: context,
          cancellation: cancellation,
        ) ==
        true;
  }
  final result = await showDialog<SourceResult>(
    context: context,
    builder: (_) => FirstSourceDialog(
      type: type,
      forTitle: forTitle,
      cancellation: cancellation,
    ),
  );
  if (!context.mounted || cancellation?.cancelled == true || result == null) {
    return false;
  }
  final choice = result.choice;
  if (choice == SourceChoice.added) return true;
  if (choice == SourceChoice.address) {
    return await showAddUrlSourceDialog(
          context: context,
          cancellation: cancellation,
        ) ==
        true;
  }
  if (forTitle) return false;
  if (choice == SourceChoice.repository) {
    if (Platform.isAndroid) {
      await Get.to<void>(() => const ExtensionRepoPage());
    } else {
      router.push('/extension_repo');
    }
  } else if (choice == SourceChoice.manage) {
    Get.find<MainController>().changeTab(2);
    if (!Platform.isAndroid) router.go('/extension');
  } else if (result.source case final source?) {
    if (source.state != QuickSourceState.active) return false;
    if (Platform.isAndroid) {
      await Get.to<void>(
        () => ExtensionSearcherPage(package: source.package, keyWord: query),
      );
    } else {
      await pushCatalogPage(
        router,
        DiscoverNavigation.sourceLocation(source.package, query)!,
      );
    }
  }
  return false;
}

class FirstSourceDialog extends StatefulWidget {
  const FirstSourceDialog({
    super.key,
    this.type,
    this.forTitle = false,
    this.cancellation,
  });

  final ExtensionType? type;
  final bool forTitle;
  final DiscoverCancellation? cancellation;
  @override
  State<FirstSourceDialog> createState() => _FirstSourceDialogState();
}

class _FirstSourceDialogState extends State<FirstSourceDialog> {
  final _search = TextEditingController();
  final _added = <String>{};
  late final _sources = QuickSource.load();
  late ExtensionType? _type = widget.forTitle
      ? ExtensionType.bangumi
      : widget.type;
  String? _working, _error, _failedPackage;
  DiscoverCancellation? _operation;
  bool get _busy => _working != null;
  bool get _es => eriSpanish(context);
  String t(String es, String en) => _es ? es : en;
  String category(ExtensionType? type) => switch (type) {
    ExtensionType.bangumi => 'Anime',
    ExtensionType.manga => 'Manga',
    ExtensionType.fikushon => t('Novelas', 'Novels'),
    _ => t('Todas', 'All'),
  };

  @override
  void dispose() {
    _operation?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _act(QuickSource source, QuickSourceState expected) async {
    if (_busy || source.state != expected) return;
    if (expected == QuickSourceState.active) {
      _finish(widget.forTitle ? SourceChoice.added : SourceChoice.open, source);
      return;
    }
    if (expected == QuickSourceState.manage) {
      _finish(SourceChoice.manage);
      return;
    }
    final route = ModalRoute.of(context);
    final operation = DiscoverCancellation(
      isCurrent: () =>
          mounted &&
          route?.isCurrent != false &&
          widget.cancellation?.cancelled != true,
    );
    _operation = operation;
    setState(() {
      FocusScope.of(context).unfocus();
      _working = source.package;
      _error = null;
    });
    try {
      await source.addOrEnable(expected, operation);
      if (!mounted || operation.cancelled) return;
      if (widget.forTitle) {
        _finish(SourceChoice.added);
        return;
      }
      _added.add(source.package);
    } catch (error) {
      if (!mounted || operation.cancelled) return;
      _failedPackage = source.package;
      _error = error is ExtensionAlreadyInstalled
          ? t(
              'Ya hay una copia local. Revísala en Extensiones.',
              'A local copy already exists. Check Extensions.',
            )
          : error is FormatException
          ? t(
              'No se pudo verificar esta fuente. Prueba otra.',
              'This source could not be verified. Try another.',
            )
          : t(
              'No se pudo activar esta fuente. Inténtalo de nuevo o revisa Extensiones.',
              'Could not enable this source. Retry or check Extensions.',
            );
    } finally {
      _operation = null;
      if (mounted) setState(() => _working = null);
    }
  }

  Widget _row(QuickSource source, bool narrow) {
    final colors = Theme.of(context).colorScheme;
    final state = source.state;
    final active = state == QuickSourceState.active;
    final busy = _working == source.package;
    final language = switch (source.language) {
      'all' => t('Varios idiomas', 'Multilingual'),
      'es' => t('Español', 'Spanish'),
      'en' => t('Inglés', 'English'),
      _ => source.language.toUpperCase(),
    };
    final label = switch (state) {
      QuickSourceState.available => t('Agregar', 'Add'),
      QuickSourceState.disabled => t('Activar', 'Enable'),
      QuickSourceState.active =>
        widget.forTitle ? t('Usar', 'Use') : t('Abrir', 'Open'),
      QuickSourceState.manage => t('Revisar', 'Review'),
    };
    final status = switch (state) {
      QuickSourceState.active =>
        _added.contains(source.package)
            ? t('Lista para usar', 'Ready to use')
            : t('Activa', 'Active'),
      QuickSourceState.disabled => t('Desactivada', 'Disabled'),
      QuickSourceState.manage => t(
        'Copia local · Ver en Extensiones',
        'Local copy · See Extensions',
      ),
      _ => null,
    };
    final content = Row(
      children: [
        SourceIcon(
          source.name,
          null,
          package: source.package,
          size: 40,
          webSite: 'https://${source.host}',
          enabled: false,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                source.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                [
                  category(source.type),
                  language,
                  if (!narrow && source.host.isNotEmpty) source.host,
                ].join('  ·  '),
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
              if (status != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    status,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: active
                          ? colors.secondary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    final onPressed =
        _busy || widget.forTitle && state == QuickSourceState.manage
        ? null
        : () => _act(source, state);
    final button = Semantics(
      label: source.name,
      child: FilledButton.icon(
        key: ValueKey('quick-${source.package}'),
        style: FilledButton.styleFrom(
          backgroundColor: active || state == QuickSourceState.manage
              ? colors.surfaceContainerHighest
              : colors.primary,
          foregroundColor: active || state == QuickSourceState.manage
              ? colors.onSurface
              : colors.onPrimary,
          minimumSize: const Size(112, 42),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
        ),
        onPressed: onPressed,
        icon: busy
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(switch (state) {
                QuickSourceState.available => Icons.add_rounded,
                QuickSourceState.active => Icons.arrow_forward_rounded,
                QuickSourceState.disabled => Icons.power_settings_new_rounded,
                QuickSourceState.manage => Icons.settings_outlined,
              }, size: 18),
        label: Text(label),
      ),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _added.contains(source.package) && active
              ? colors.secondary
              : colors.outlineVariant.withValues(alpha: .55),
        ),
      ),
      child: narrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [content, const SizedBox(height: 10), button],
            )
          : Row(
              children: [
                Expanded(child: content),
                const SizedBox(width: 8),
                button,
              ],
            ),
    );
  }

  void _finish(SourceChoice choice, [QuickSource? source]) =>
      Navigator.of(context).pop<SourceResult>((choice: choice, source: source));

  Widget _filters(List<QuickSource> sources) {
    final colors = Theme.of(context).colorScheme;
    final ready =
        sources.isNotEmpty &&
        sources.every((s) => s.state == QuickSourceState.active);
    final hint = widget.forTitle
        ? t(
            'Elige una fuente de anime para volver a buscar este título.',
            'Choose an anime source to look up this title again.',
          )
        : ready
        ? t(
            'Ya tienes las fuentes incluidas. Pulsa Abrir para explorar un catálogo o agrega tu propio enlace.',
            'All bundled sources are active. Select Open to explore one or add your own link.',
          )
        : t(
            'Elige un catálogo incluido en Eri. Puedes agregar varios y administrarlos en Extensiones.',
            'Choose a catalog bundled with Eri. Add as many as you like and manage them in Extensions.',
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          hint,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 14,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 14),
        if (sources.isNotEmpty) ...[
          TextField(
            controller: _search,
            enabled: !_busy,
            onChanged: (_) => setState(() => _error = null),
            onTapOutside: (_) => FocusScope.of(context).unfocus(),
            decoration: InputDecoration(
              hintText: t('Buscar una fuente', 'Find a source'),
              prefixIcon: const Icon(Icons.search_rounded, size: 21),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      tooltip: t('Borrar búsqueda', 'Clear search'),
                      onPressed: () => setState(_search.clear),
                    ),
              filled: true,
              fillColor: colors.surfaceContainerHighest.withValues(alpha: .55),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(13),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (!widget.forTitle) ...[
            Wrap(
              spacing: 7,
              children: [
                for (final type in const [
                  null,
                  ExtensionType.bangumi,
                  ExtensionType.manga,
                  ExtensionType.fikushon,
                ])
                  if (type == null ||
                      sources.any((s) => s.type == type) ||
                      type == _type)
                    ChoiceChip(
                      label: Text(category(type)),
                      selected: _type == type,
                      onSelected: _busy
                          ? null
                          : (selected) => setState(() {
                              _type = selected ? type : null;
                              _error = null;
                            }),
                    ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ],
      ],
    );
  }

  Widget _rows(List<QuickSource> sources, bool narrow) {
    final term = _search.text.trim().toLowerCase();
    final options = sources.where(
      (s) =>
          (_type == null || _type == s.type) &&
          [
            s.name,
            s.host,
            s.package,
          ].any((part) => part.toLowerCase().contains(term)),
    );
    if (options.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Column(
          children: [
            Text(
              term.isEmpty
                  ? t(
                      'No hay fuentes incluidas para esta categoría. Puedes agregar un enlace.',
                      'There are no bundled sources for this category. You can add a link.',
                    )
                  : t('No se encontraron fuentes.', 'No matching sources.'),
              textAlign: TextAlign.center,
            ),
            if (term.isNotEmpty || _type != null && !widget.forTitle)
              TextButton(
                onPressed: () => setState(() {
                  _search.clear();
                  if (!widget.forTitle) _type = null;
                }),
                child: Text(t('Quitar filtros', 'Clear filters')),
              ),
          ],
        ),
      );
    }
    return Column(
      children: [
        for (final source in options) ...[
          _row(source, narrow),
          if (_error != null && _failedPackage == source.package)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _body(
    AsyncSnapshot<List<QuickSource>> snapshot,
    bool narrow,
    bool short,
    double inset,
    Widget? inlineActions,
  ) {
    if (snapshot.hasError) {
      return SingleChildScrollView(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                t(
                  'No se pudo leer la lista. Puedes agregar un enlace.',
                  'Could not read the list. You can still add a link.',
                ),
              ),
            ),
            if (inlineActions != null) inlineActions,
          ],
        ),
      );
    }
    if (!snapshot.hasData) {
      return const Center(child: CircularProgressIndicator());
    }
    final language = _es ? 'es' : 'en';
    int rank(QuickSource s) => s.language == language
        ? 0
        : s.language == 'all'
        ? 1
        : 2;
    final sources = snapshot.requireData.toList()
      ..sort(
        (a, b) => rank(a) == rank(b)
            ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
            : rank(a).compareTo(rank(b)),
      );
    return ValueListenableBuilder(
      valueListenable: ExtensionUtils.runtimeChanges,
      builder: (context, _, _) {
        final controls = _filters(sources);
        final rows = _rows(sources, narrow);
        final content = short
            ? SingleChildScrollView(
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    controls,
                    if (inlineActions != null) inlineActions,
                    rows,
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  controls,
                  Expanded(
                    child: SingleChildScrollView(
                      primary: false,
                      key: ValueKey((_type, _search.text)),
                      child: rows,
                    ),
                  ),
                ],
              );
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: content,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return PopScope<SourceResult>(
      canPop: !_busy,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 650, maxHeight: 638),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow = box.maxWidth < 445 * scale;
              final inset = narrow ? 14.0 : 24.0;
              final short =
                  box.maxHeight < 520 * scale || box.maxWidth < 460 * scale;
              final pinActions = box.maxHeight >= 375 * scale;
              final heading = Padding(
                padding: EdgeInsets.fromLTRB(
                  inset,
                  short ? 4 : 14,
                  10,
                  short ? 4 : 10,
                ),
                child: Row(
                  children: [
                    if (!narrow) ...[
                      Icon(Icons.library_add_outlined, color: colors.primary),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Text(
                        t('Agregar fuente', 'Add source'),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: narrow ? 19 : 24,
                          letterSpacing: -.5,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_added.isNotEmpty)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _finish(SourceChoice.added),
                        child: Text(t('Hecho', 'Done')),
                      )
                    else
                      IconButton(
                        onPressed: _busy ? null : () => Navigator.pop(context),
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).closeButtonTooltip,
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
              );
              final footer = Padding(
                padding: EdgeInsets.fromLTRB(inset - 8, 6, inset - 8, 9),
                child: Wrap(
                  spacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _finish(SourceChoice.address),
                      icon: const Icon(Icons.link_rounded, size: 20),
                      label: Text(
                        narrow
                            ? t('Usar enlace', 'Use link')
                            : t('Ya tengo un enlace', 'I have a link'),
                      ),
                    ),
                    if (!isStoreEdition && !widget.forTitle)
                      TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _finish(SourceChoice.repository),
                        icon: const Icon(Icons.inventory_2_outlined, size: 18),
                        label: Text(
                          narrow
                              ? t('Repositorio', 'Repository')
                              : t(
                                  'Explorar el repositorio',
                                  'Browse the repository',
                                ),
                        ),
                      ),
                  ],
                ),
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  heading,
                  Expanded(
                    child: FutureBuilder<List<QuickSource>>(
                      future: _sources,
                      builder: (context, snapshot) => _body(
                        snapshot,
                        narrow,
                        short,
                        inset,
                        pinActions ? null : footer,
                      ),
                    ),
                  ),
                  if (pinActions) ...[const Divider(height: 1), footer],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
