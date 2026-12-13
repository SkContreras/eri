import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:jiruhub/store/artwork.dart';
import 'package:jiruhub/store/dialogs.dart';
import 'package:jiruhub/store/library.dart';
import 'package:jiruhub/store/media_files.dart';
import 'package:jiruhub/store/player.dart';
import 'package:jiruhub/views/widgets/shell/empty_section.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';

enum _Tab { home, library, favorites }

Future<List<String>> pickVideos() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: LibraryVideo.formats,
    allowMultiple: true,
    lockParentWindow: true,
  );
  return result?.paths.whereType<String>().toList() ?? [];
}

class StoreHome extends StatefulWidget {
  const StoreHome({
    super.key,
    required this.library,
    required this.files,
    this.pick = pickVideos,
  });
  final StoreLibrary library;
  final StoreFiles files;
  final Future<List<String>> Function() pick;

  @override
  State<StoreHome> createState() => _StoreHomeState();
}

class _StoreHomeState extends State<StoreHome> {
  _Tab _tab = _Tab.home;
  final _search = TextEditingController();
  final _queryFocus = FocusNode();
  final _scroll = ScrollController();
  bool _busy = false;

  @override
  void dispose() {
    _search.dispose();
    _queryFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _go(_Tab tab) {
    _search.clear();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _tab = tab);
  }

  void _findVideo() {
    if (_tab == _Tab.home) _go(_Tab.library);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _queryFocus.requestFocus();
      _search.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _search.text.length,
      );
    });
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } catch (_) {
      if (mounted) {
        _message(
          context.words(
            'No se pudo completar la operación. Comprueba el acceso a los archivos.',
            'Could not complete the operation. Check access to your files.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _addFiles() => _run(() async {
    final paths = await widget.pick();
    if (paths.isEmpty || !mounted) return;
    final accepted = <LibraryVideo>[];
    for (final path in paths) {
      final item = LibraryVideo.local(path);
      if (item != null && await isLocalVideo(File(path))) accepted.add(item);
    }
    if (!mounted) return;
    if (accepted.isNotEmpty) {
      await widget.library.add(accepted);
      if (!mounted) return;
      _go(_Tab.library);
    }
    final skipped = paths.length - accepted.length;
    if (skipped > 0) {
      _message(
        context.words(
          'No se pudieron leer $skipped archivos de vídeo.',
          'Could not read $skipped video files.',
        ),
      );
    }
  });

  Future<void> _source([OpenAnimation? film]) async {
    final id = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SourceDialog(
        initial: film,
        library: widget.library,
        files: widget.files,
      ),
    );
    if (mounted && id != null) {
      _go(_Tab.library);
      _message(
        context.words(
          'El corto ya está disponible sin conexión.',
          'The short is ready to watch offline.',
        ),
      );
    }
  }

  void _play([LibraryVideo? item]) => _run(() async {
    final file = item == null ? null : await widget.files.playable(item);
    if (!mounted) return;
    if (item != null && file == null) {
      if (item.film != null) {
        await _source(item.film);
      } else {
        _message(
          context.words(
            'El archivo ya no se puede abrir. Vuelve a agregarlo desde su ubicación actual.',
            'The file is unavailable. Add it again from its current location.',
          ),
        );
      }
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            LocalPlayer(library: widget.library, item: item, file: file),
      ),
    );
  });

  Future<void> _remove([LibraryVideo? item]) async {
    if (_busy || !await confirmRemoval(context, item: item) || !mounted) return;
    await _run(() async {
      if (item == null) {
        await widget.library.clear();
        await widget.files.clearCopies();
        if (mounted) _go(_Tab.home);
      } else {
        await widget.library.remove(item.id);
        if (item.film != null) await widget.files.removeCopy(item.film!);
      }
    });
  }

  List<String> get _tabs => [
    context.words('Inicio', 'Home'),
    context.words('Mi biblioteca', 'My library'),
    context.words('Favoritos', 'Favorites'),
  ];

  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.sizeOf(context).width < 680;
    return CallbackShortcuts(
      bindings: {
        if (!_busy) ...{
          const SingleActivator(LogicalKeyboardKey.keyO, control: true):
              _addFiles,
          const SingleActivator(LogicalKeyboardKey.keyL, control: true): () =>
              _source(),
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              _findVideo,
        },
      },
      child: Focus(autofocus: true, child: _layout(small)),
    );
  }

  Widget _layout(bool small) => Scaffold(
    body: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff282440), Color(0xff121527), Color(0xff112731)],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            _bar(small),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListenableBuilder(
                listenable: widget.library,
                builder: (_, _) => _body(small),
              ),
            ),
          ],
        ),
      ),
    ),
    bottomNavigationBar: !small
        ? null
        : NavigationBar(
            height: 64,
            selectedIndex: _tab.index,
            onDestinationSelected: (value) => _go(_Tab.values[value]),
            destinations: [
              for (final tab in _Tab.values)
                NavigationDestination(
                  icon: Icon(_icon(tab)),
                  label: _tabs[tab.index],
                ),
            ],
          ),
  );
  IconData _icon(_Tab tab) => switch (tab) {
    _Tab.home => Icons.home_outlined,
    _Tab.library => Icons.video_library_outlined,
    _Tab.favorites => Icons.favorite_outline_rounded,
  };

  Widget _bar(bool small) => Padding(
    padding: EdgeInsets.fromLTRB(small ? 16 : 32, 14, small ? 8 : 26, 14),
    child: Row(
      children: [
        const CustomPaint(size: Size.square(36), painter: StoreMark()),
        const SizedBox(width: 6),
        const Text(
          'Eri',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 26,
            letterSpacing: -0.8,
          ),
        ),
        if (!small) ...[
          const SizedBox(width: 30),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final tab in _Tab.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Semantics(
                        selected: _tab == tab,
                        child: TextButton.icon(
                          key: Key('store-tab-${tab.name}'),
                          onPressed: () => _go(tab),
                          icon: Icon(_icon(tab), size: 20),
                          label: Text(_tabs[tab.index]),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 17,
                            ),
                            backgroundColor: _tab == tab
                                ? const Color(0x26ffb5d5)
                                : null,
                            foregroundColor: _tab == tab
                                ? Theme.of(context).colorScheme.primary
                                : Colors.white70,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ] else
          const Spacer(),
        IconButton(
          key: const Key('store-privacy'),
          tooltip: context.words(
            'Privacidad y licencias',
            'Privacy and licenses',
          ),
          icon: const Icon(Icons.privacy_tip_outlined),
          onPressed: () => showPrivacy(context),
        ),
        PopupMenuButton<String>(
          tooltip: context.words('Más opciones', 'More options'),
          enabled: !_busy,
          onSelected: (key) {
            if (key == 'clear') _remove();
            if (key == 'demo') _play();
            if (key == 'add') _addFiles();
            if (key == 'source') _source();
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'add',
              child: _command(
                context.words('Agregar vídeos', 'Add videos'),
                'Ctrl+O',
              ),
            ),
            PopupMenuItem(
              value: 'source',
              child: _command(
                context.words('Agregar fuente', 'Add source'),
                'Ctrl+L',
              ),
            ),
            PopupMenuItem(
              value: 'demo',
              child: Text(context.words('Ver muestra', 'Play sample')),
            ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'clear',
              child: Text(context.words('Vaciar biblioteca', 'Clear library')),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _command(String label, String shortcut) => Row(
    children: [
      Expanded(child: Text(label)),
      const SizedBox(width: 14),
      Text(shortcut, style: Theme.of(context).textTheme.bodySmall),
    ],
  );

  Widget _body(bool small) {
    final items = widget.library.items;
    final home = _tab == _Tab.home;
    final resume = widget.library.resume;
    final results = items
        .where(
          (e) =>
              (_tab != _Tab.favorites || e.favorite) &&
              e.title.toLowerCase().contains(_search.text.trim().toLowerCase()),
        )
        .toList()
        .reversed
        .toList();
    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(small ? 16 : 32, 6, small ? 16 : 32, 28),
          sliver: SliverMainAxisGroup(
            slivers: [
              if (home) ...[
                SliverToBoxAdapter(child: _hero(resume.firstOrNull)),
                if (resume.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: _heading(
                      context.words('Continuar viendo', 'Continue watching'),
                    ),
                  ),
                  _rows(resume.take(5).toList()),
                ],
                SliverToBoxAdapter(
                  child: _heading(
                    context.words('Animación libre', 'Open animation'),
                    action: _sourceButton(),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Text(
                      context.words(
                        'Elige un corto de Caminandes para ver sus créditos y descargarlo en este equipo.',
                        'Choose a Caminandes short to see its credits and download it to this device.',
                      ),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(child: _films()),
                if (items.isNotEmpty && resume.isEmpty) ...[
                  SliverToBoxAdapter(
                    child: _heading(
                      context.words(
                        'Agregados recientemente',
                        'Recently added',
                      ),
                    ),
                  ),
                  _rows(results.take(4).toList()),
                ],
              ] else ...[
                SliverToBoxAdapter(
                  child: _heading(
                    _tabs[_tab.index],
                    action: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [_sourceButton(), _fileButton()],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: TextField(
                      focusNode: _queryFocus,
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: context.words(
                          'Buscar en la biblioteca',
                          'Search library',
                        ),
                        prefixIcon: const Tooltip(
                          message: 'Ctrl+F',
                          child: Icon(Icons.search),
                        ),
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: context.words(
                                  'Borrar búsqueda',
                                  'Clear search',
                                ),
                                onPressed: () => setState(_search.clear),
                                icon: const Icon(Icons.close),
                              ),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: .05),
                        border: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(22)),
                        ),
                      ),
                    ),
                  ),
                ),
                if (results.isEmpty)
                  SliverToBoxAdapter(
                    child: EmptySection(
                      icon: _icon(_tab),
                      title: _search.text.isNotEmpty
                          ? context.words('Sin resultados', 'No matches')
                          : _tab == _Tab.favorites
                          ? context.words(
                              'Todavía no tienes favoritos',
                              'No favorites yet',
                            )
                          : context.words(
                              'Tu biblioteca está vacía',
                              'Your library is empty',
                            ),
                      description:
                          _tab == _Tab.favorites && _search.text.isEmpty
                          ? context.words(
                              'Usa el corazón junto a un vídeo para encontrarlo aquí.',
                              'Use the heart next to a video to find it here.',
                            )
                          : null,
                    ),
                  )
                else
                  _rows(results),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _fileButton() => FilledButton.icon(
    key: const Key('store-add-files'),
    onPressed: _busy ? null : _addFiles,
    icon: const Icon(Icons.add_rounded, size: 20),
    label: Text(context.words('Agregar vídeos', 'Add videos')),
  );

  Widget _sourceButton() => OutlinedButton.icon(
    key: const Key('store-add-source'),
    onPressed: _busy ? null : () => _source(),
    icon: const Icon(Icons.link_rounded, size: 20),
    label: Text(context.words('Agregar fuente', 'Add source')),
  );

  Widget _heading(String title, {Widget? action}) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 14),
    child: Wrap(
      spacing: 16,
      runSpacing: 10,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SectionHeading(title, compact: true),
        if (action != null) action,
      ],
    ),
  );

  Widget _hero(LibraryVideo? resume) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 660;
      final colors = Theme.of(context).colorScheme;
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0x55f3c2e0)),
          borderRadius: BorderRadius.circular(26),
          gradient: const LinearGradient(
            colors: [Color(0xff302b52), Color(0xff392849), Color(0xff753753)],
          ),
        ),
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            if (wide)
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: constraints.maxWidth * .43,
                child: const CustomPaint(painter: StoreBackdrop()),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 36 : 20,
                wide ? 34 : 20,
                wide ? constraints.maxWidth * .4 : 20,
                wide ? 34 : 20,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        resume != null
                            ? Icons.play_circle_outline
                            : Icons.movie_outlined,
                        size: 18,
                        color: colors.secondary,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          resume == null
                              ? context.words(
                                  'EN ESTE EQUIPO',
                                  'ON THIS DEVICE',
                                )
                              : context.words('SEGUIR VIENDO', 'RESUME'),
                          style: TextStyle(
                            letterSpacing: 1.6,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                            color: colors.secondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  SectionHeading(
                    resume?.title ??
                        context.words(
                          'Tu biblioteca de vídeo',
                          'Your video library',
                        ),
                    compact: !wide,
                  ),
                  const SizedBox(height: 10),
                  if (resume == null)
                    Text(
                      context.words(
                        'Reúne tus episodios, marca favoritos y vuelve al minuto en que te quedaste.',
                        'Organize episodes, save your favorites and pick up where you left off.',
                      ),
                      style: const TextStyle(
                        fontSize: 16,
                        height: 1.5,
                        color: Color(0xffdedbea),
                      ),
                    )
                  else ...[
                    Text(
                      '${timestamp(resume.progress!.position)} / ${timestamp(resume.progress!.duration)}',
                    ),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(value: resume.progress!.fraction),
                  ],
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      if (resume == null)
                        _fileButton()
                      else
                        FilledButton.icon(
                          onPressed: _busy ? null : () => _play(resume),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(context.words('Continuar', 'Resume')),
                        ),
                      if (resume == null)
                        TextButton.icon(
                          key: const Key('store-demo'),
                          onPressed: _busy ? null : () => _play(),
                          icon: const Icon(Icons.play_circle_outline, size: 20),
                          label: Text(
                            context.words('Ver muestra', 'Play sample'),
                          ),
                        )
                      else
                        _fileButton(),
                    ],
                  ),
                  if (resume == null) ...[
                    const SizedBox(height: 18),
                    Text(
                      LibraryVideo.formats
                          .map((f) => f.toUpperCase())
                          .join('   ·   '),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: const Color(0xffd1c4de),
                        letterSpacing: .55,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _films() => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth >= 780
          ? (box.maxWidth - 32) / 3
          : box.maxWidth;
      return Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [
          for (final film in OpenAnimation.values)
            SizedBox(width: width, child: _filmCard(film)),
        ],
      );
    },
  );

  Widget _filmCard(OpenAnimation film) {
    final item = widget.library.byId(LibraryVideo.open(film).id);
    final color = [
      const Color(0xffffc69b),
      const Color(0xff9aebd8),
      const Color(0xffb9caff),
    ][film.index];
    return Material(
      clipBehavior: Clip.antiAlias,
      color: Color.alphaBlend(
        color.withValues(alpha: .08),
        const Color(0xff181b2e),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: color.withValues(alpha: .32)),
      ),
      child: InkWell(
        onTap: _busy ? null : () => item == null ? _source(film) : _play(item),
        child: Stack(
          children: [
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: .6,
                  heightFactor: 1,
                  child: CustomPaint(painter: StoreBackdrop(scene: film.index)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'CAMINANDES   0${film.index + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            letterSpacing: 1.3,
                            fontWeight: FontWeight.w800,
                            color: color,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        timestamp(film.seconds),
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),
                  Text(
                    film.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 22,
                      letterSpacing: -.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item == null
                              ? '${film.license}   ·   ${(film.bytes / 1000000).ceil()} MB'
                              : '${film.license}   ·   ${context.words('En el equipo', 'On device')}',
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                      Icon(
                        item == null
                            ? Icons.download_for_offline_outlined
                            : Icons.play_circle_rounded,
                        semanticLabel: item == null
                            ? context.words('Ver descarga', 'View download')
                            : context.words('Reproducir', 'Play'),
                        color: color,
                        size: 28,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rows(List<LibraryVideo> entries) => SliverList.builder(
    itemCount: entries.length,
    itemBuilder: (context, index) {
      final entry = entries[index];
      final progress = entry.progress;
      final subtitle = [
        if (entry.film != null) 'Caminandes',
        entry.format,
        if (progress != null)
          progress.completed
              ? context.words('Visto', 'Watched')
              : '${timestamp(progress.position)} / ${timestamp(progress.duration)}',
      ].join('  ·  ');
      return Padding(
        key: ValueKey(entry.id),
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          borderRadius: BorderRadius.circular(16),
          color: const Color(0x44111322),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _busy ? null : () => _play(entry),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 13,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.play_circle_fill_rounded,
                          color: Theme.of(context).colorScheme.secondary,
                          size: 30,
                          semanticLabel: context.words('Reproducir', 'Play'),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                subtitle,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              if (entry.inProgress) ...[
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: progress!.fraction,
                                  minHeight: 3,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: entry.favorite
                    ? context.words('Quitar de favoritos', 'Unfavorite')
                    : context.words('Agregar a favoritos', 'Favorite'),
                icon: Icon(
                  entry.favorite ? Icons.favorite : Icons.favorite_border,
                  color: Theme.of(context).colorScheme.primary,
                ),
                onPressed: _busy
                    ? null
                    : () => _run(() => widget.library.toggleFavorite(entry.id)),
              ),
              PopupMenuButton<String>(
                tooltip: context.words('Opciones de vídeo', 'Video options'),
                enabled: !_busy,
                onSelected: (value) {
                  if (value == 'remove') _remove(entry);
                  if (value == 'reset') {
                    _run(() => widget.library.setProgress(entry.id, null));
                  }
                  if (value == 'credit') {
                    showDialog<void>(
                      context: context,
                      builder: (context) => AlertDialog(
                        scrollable: true,
                        content: FilmCredit(entry.film!),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: Text(context.words('Cerrar', 'Close')),
                          ),
                        ],
                      ),
                    );
                  }
                },
                itemBuilder: (context) => [
                  if (entry.film != null)
                    PopupMenuItem(
                      value: 'credit',
                      child: Text(
                        context.words(
                          'Créditos y licencia',
                          'Credits and license',
                        ),
                      ),
                    ),
                  if (entry.progress != null)
                    PopupMenuItem(
                      value: 'reset',
                      child: Text(
                        context.words('Borrar progreso', 'Clear progress'),
                      ),
                    ),
                  PopupMenuItem(
                    value: 'remove',
                    child: Text(
                      context.words(
                        'Quitar de la biblioteca',
                        'Remove from library',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
      );
    },
  );
}
