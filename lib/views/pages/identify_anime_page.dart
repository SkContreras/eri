import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/data/services/anime_character_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_titles.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/anime_scene_sources.dart';
import 'package:jiruhub/views/dialogs/anime_scene_sources_dialog.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';

String sceneText(BuildContext context, String es, String en) {
  var language = Localizations.localeOf(context).languageCode;
  try {
    final configured = JiruHubStorage.getSetting(SettingKey.language);
    if (configured is String) {
      language = configured.split(RegExp(r'[-_]')).first;
    }
  } catch (_) {
    /* Use the framework locale before settings initialize. */
  }
  return language == 'es' ? es : en;
}

typedef ScenePlaybackResolver =
    Future<ScenePlaybackDestination?> Function(
      SceneMatch match, {
      required bool Function() current,
      DiscoverCancellation? cancellation,
    });
typedef ScenePlaybackNavigation =
    Future<void> Function(
      BuildContext context,
      ScenePlaybackDestination destination,
    );

class IdentifyAnimePage extends StatefulWidget {
  const IdentifyAnimePage({
    super.key,
    this.lookup,
    this.characterLookup,
    this.sourceLookup,
    this.openSearch,
    this.resolvePlayback,
    this.openPlayback,
    this.binding = false,
  });
  final bool binding;

  /// Optional dependencies keep the image-input and navigation flow testable.
  /// The page owns the supplied lookups and closes them on disposal.
  final AnimeSceneLookup? lookup;
  final AnimeCharacterLookup? characterLookup;
  final AnimeSceneSources? sourceLookup;
  final Future<void> Function(String title)? openSearch;
  final ScenePlaybackResolver? resolvePlayback;
  final ScenePlaybackNavigation? openPlayback;
  @override
  State<IdentifyAnimePage> createState() => _IdentifyAnimePageState();
}

class _IdentifyAnimePageState extends State<IdentifyAnimePage> {
  static const _clipboard = MethodChannel('sameeri/anime_scene_clipboard');
  late final AnimeSceneLookup _lookup;
  AnimeCharacterLookup? _characters;
  final _scroll = ScrollController();
  final _anchor = GlobalKey();
  List<CharacterMatch>? _characterHits;
  int _frame = 0;
  bool _findingCharacters = false;
  bool _openingTitle = false;
  bool _charactersFirst = false;
  final _pasteFocus = FocusNode(debugLabel: 'anime-scene-input');
  List<Uint8List> _frames = const [];
  SceneSearchResult? _result;
  CancelToken? _operation;
  String? _error;
  bool _searching = false;
  SceneMatch? _openingMatch;
  int _done = 0, _total = 0;

  bool get _busy => _operation != null;
  bool get _desktopClipboard => Platform.isWindows || Platform.isLinux;
  String _t(String es, String en) => sceneText(context, es, en);

  bool _current(CancelToken token) =>
      mounted &&
      !token.isCancelled &&
      identical(_operation, token) &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    _lookup = widget.lookup ?? AnimeSceneLookup();
    _characters = widget.characterLookup;
  }

  String _message(String code) => switch (code) {
    'imageSize' => _t(
      'Imagen demasiado grande o vacía. Máximo 24 MiB y 32 megapíxeles.',
      'Image too large or empty. Maximum 24 MiB and 32 megapixels.',
    ),
    'invalidImage' => _t(
      'No se pudo leer la imagen. Prueba una captura JPG, PNG o WEBP.',
      'Could not read the image. Try a JPG, PNG or WEBP screenshot.',
    ),
    'clipboardEmpty' => _t(
      'El portapapeles no contiene una imagen. Copia una captura primero.',
      'No image in the clipboard. Copy a screenshot first.',
    ),
    'clipboardUnavailable' => _t(
      'No se pudo leer el portapapeles. Usa Seleccionar imagen.',
      'Could not read the clipboard. Use Select image.',
    ),
    'pickerUnavailable' => _t(
      'No se pudo abrir el selector de archivos. Puedes pegar una captura con Ctrl+V.',
      'Could not open the file picker. You can paste a screenshot with Ctrl+V.',
    ),
    'clipSize' => _t(
      'Selecciona un archivo local de hasta 250 MiB.',
      'Select a local file up to 250 MiB.',
    ),
    'clipDuration' => _t(
      'El vídeo debe durar entre 0,1 segundos y 3 minutos.',
      'The clip must be between 0.1 seconds and 3 minutes long.',
    ),
    'invalidClip' => _t(
      'No se pudieron extraer escenas de ese archivo.',
      'Could not extract frames from that file.',
    ),
    'clipTimeout' => _t(
      'Se agotó el tiempo al analizar el vídeo. Prueba un recorte más corto.',
      'Video processing timed out. Try a shorter clip.',
    ),
    'clipUnsupported' => _t(
      'Importa una captura en este dispositivo.',
      'Import a screenshot on this device.',
    ),
    'ffmpegMissing' => _t(
      'Para importar vídeos, instala FFmpeg (ffmpeg y ffprobe en PATH). Puedes identificar capturas sin instalar nada.',
      'Video import requires FFmpeg (ffmpeg and ffprobe on PATH). Screenshots work without it.',
    ),
    'quota' => _t(
      'Se alcanzó el límite del servicio. Prueba otro buscador o inténtalo más tarde.',
      'The service reached its limit. Try another provider or retry later.',
    ),
    'timeout' => _t(
      'La búsqueda tardó demasiado. Inténtalo de nuevo.',
      'Search timed out. Try again.',
    ),
    'network' => _t(
      'No se pudo conectar con el buscador. Comprueba internet.',
      'Could not reach the search provider. Check your connection.',
    ),
    'tooManyFaces' => _t(
      'Hay demasiados rostros. Recorta la imagen alrededor de un personaje.',
      'There are too many faces. Crop the image around one character.',
    ),
    'providerUnavailable' || 'providerResponse' => _t(
      'El servicio de identificación no respondió correctamente. Inténtalo más tarde.',
      'The recognition service did not respond correctly. Try again later.',
    ),
    'openLink' => _t('No se pudo abrir AniList.', 'Could not open AniList.'),
    'sourceNotFound' => _t(
      'No se encontró una fuente verificable para este anime. '
          'Comprueba tus extensiones o prueba Buscar por título.',
      'No verified source was found for this anime. Check your extensions or try Search by title.',
    ),
    'sourceUnavailable' => _t(
      'No se pudo abrir el anime. Revisa tus extensiones e inténtalo de nuevo.',
      'Could not open the anime. Check your extensions and try again.',
    ),
    _ => _t(
      'No se pudo completar la operación.',
      'Could not complete the operation.',
    ),
  };

  void _replaceFrames(List<Uint8List> frames) {
    for (final old in _frames) {
      unawaited(MemoryImage(old).evict());
    }
    _frames = frames;
    _result = null;
    _frame = 0;
    _characterHits = null;
    _charactersFirst = false;
  }

  Future<void> _prepare(
    Future<List<Uint8List>> Function(CancelToken) load,
  ) async {
    if (_busy) return;
    final token = CancelToken();
    setState(() {
      _operation = token;
      _searching = false;
      _error = null;
    });
    try {
      final frames = await load(token);
      checkSceneCancellation(token);
      if (!_current(token) || frames.isEmpty) return;
      setState(() => _replaceFrames(frames));
    } on SceneLookupFailure catch (e) {
      if (mounted && !token.isCancelled) setState(() => _error = e.code);
    } catch (_) {
      if (mounted && !token.isCancelled) {
        setState(() => _error = 'invalidImage');
      }
    } finally {
      if (mounted && identical(_operation, token)) {
        setState(() => _operation = null);
        if (ModalRoute.of(context)?.isCurrent ?? true) {
          _pasteFocus.requestFocus();
        }
      }
    }
  }

  Future<void> _pick({bool video = false}) => _prepare((token) async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: video
            ? AnimeSceneClip.extensions
            : ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'],
        allowMultiple: false,
        withData: false,
      );
    } catch (_) {
      checkSceneCancellation(token);
      if (!Platform.isLinux) {
        throw const SceneLookupFailure('pickerUnavailable');
      }
      // file_picker on Linux needs zenity/kdialog/qarma. GTK is already part of
      // the desktop runner, so offer its asynchronous chooser when those fail.
      final String? path;
      try {
        path = await _clipboard.invokeMethod<String>(
          video ? 'pickClip' : 'pickImage',
        );
      } catch (_) {
        throw const SceneLookupFailure('pickerUnavailable');
      }
      checkSceneCancellation(token);
      if (path == null) return const [];
      return video
          ? AnimeSceneClip.frames(path, token)
          : [await readSceneImage(path)];
    }
    checkSceneCancellation(token);
    if (result == null || result.files.isEmpty) return const [];
    final file = result.files.single;
    final path = file.path;
    if (path == null) {
      if (!video && file.bytes != null) {
        return [await normalizeSceneImage(file.bytes!)];
      }
      throw SceneLookupFailure(video ? 'invalidClip' : 'invalidImage');
    }
    if (video) return AnimeSceneClip.frames(path, token);
    return [await readSceneImage(path)];
  });

  Future<void> _paste() => _prepare((token) async {
    final Uint8List? bytes;
    try {
      bytes = await _clipboard
          .invokeMethod<Uint8List>('readImage')
          .timeout(const Duration(seconds: 8));
    } on PlatformException catch (error) {
      throw SceneLookupFailure(
        error.code == 'image_size' ? 'imageSize' : 'clipboardUnavailable',
      );
    } catch (_) {
      throw const SceneLookupFailure('clipboardUnavailable');
    }
    checkSceneCancellation(token);
    if (bytes == null || bytes.isEmpty) {
      throw const SceneLookupFailure('clipboardEmpty');
    }
    return [await normalizeSceneImage(bytes)];
  });

  Future<void> _source(SceneSource source) async {
    if (_busy || _frames.isEmpty) return;
    final choice = await showDialog<SceneAction>(
      context: context,
      builder: (_) => AnimeSceneSourcesDialog(
        source: source,
        frames: _frames,
        spanish: _t('es', 'en') == 'es',
        initialFrame: _frame,
        lookup: widget.sourceLookup,
      ),
    );
    if (!mounted || _busy || !(ModalRoute.isCurrentOf(context) ?? true)) return;
    if (choice == SceneImport.clipboard) await _paste();
    if (choice == SceneImport.file) await _pick();
    if (choice is SceneTitle) await _searchTitle(choice.query);
  }

  Widget _sources(BuildContext context) {
    final lowConfidence =
        _result != null &&
        (_result!.matches.isEmpty || _result!.matches.first.similarity < .90);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lowConfidence
                ? _t(
                    '¿La escena no coincide? Prueba otra fuente.',
                    'No close match? Try another source.',
                  )
                : _t('Otras búsquedas por imagen', 'More image searches'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final engine in [
                SceneSource.iqdb,
                SceneSource.sauce,
                SceneSource.yandex,
              ])
                OutlinedButton.icon(
                  key: ValueKey('scene-source-${engine.name}'),
                  onPressed: _busy ? null : () => _source(engine),
                  icon: Icon(switch (engine) {
                    SceneSource.yandex => Icons.image_search_rounded,
                    SceneSource.sauce => Icons.draw_outlined,
                    SceneSource.iqdb => Icons.collections_outlined,
                  }, size: 18),
                  label: Text(engine.label),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _identify() async {
    if (_busy || _frames.isEmpty) return;
    final token = CancelToken();
    final frames = List<Uint8List>.of(_frames);
    setState(() {
      _operation = token;
      _searching = true;
      _charactersFirst = false;
      _error = null;
      _result = null;
      _done = 0;
      _total = frames.length;
    });
    try {
      final result = await _lookup.search(
        frames,
        token,
        onProgress: (done, total) {
          if (_current(token)) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
      );
      if (_current(token)) setState(() => _result = result);
    } on SceneLookupFailure catch (e) {
      if (mounted && !token.isCancelled) setState(() => _error = e.code);
    } catch (_) {
      if (mounted && !token.isCancelled) setState(() => _error = 'network');
    } finally {
      if (mounted && identical(_operation, token)) {
        setState(() {
          _operation = null;
          _searching = false;
        });
        if (!token.isCancelled) _showResults();
      }
    }
  }

  void _showResults() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scroll.hasClients ||
          !(ModalRoute.isCurrentOf(context) ?? true)) {
        return;
      }
      final target = _anchor.currentContext;
      if (target == null) return;
      final box = target.findRenderObject() as RenderBox?;
      final viewport = _scroll.position.viewportDimension;
      if (box == null ||
          !box.attached ||
          box.localToGlobal(Offset.zero).dy < viewport - 300) {
        return;
      }
      Scrollable.ensureVisible(
        target,
        alignment: .22,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _identifyCharacters() async {
    if (_busy || _frames.isEmpty) return;
    final token = CancelToken();
    setState(() {
      _operation = token;
      _findingCharacters = true;
      _charactersFirst = true;
      _characterHits = null;
      _error = null;
    });
    try {
      final engine = _characters ??= AnimeCharacterLookup();
      final hits = await engine.search(_frames[_frame], token);
      if (_current(token)) setState(() => _characterHits = hits);
    } on SceneLookupFailure catch (e) {
      if (_current(token)) setState(() => _error = e.code);
    } catch (_) {
      if (_current(token)) setState(() => _error = 'network');
    } finally {
      if (mounted && identical(_operation, token)) {
        setState(() {
          _operation = null;
          _findingCharacters = false;
        });
        if (!token.isCancelled) _showResults();
      }
    }
  }

  Future<void> _searchTitle(String title, {bool character = false}) async {
    if (_busy || title.trim().isEmpty) return;
    final token = CancelToken();
    setState(() {
      _operation = token;
      _openingTitle = true;
      _error = null;
    });
    try {
      final query = character
          ? await AnimeSceneTitles.forCharacter(
              title,
              _result?.matches ?? const [],
              token,
            )
          : title;
      if (!_current(token)) return;
      final open = widget.openSearch;
      if (open != null) {
        await open(query);
      } else {
        await SearchPage.openWork(query, type: ExtensionType.bangumi);
      }
    } catch (_) {
      if (_current(token)) setState(() => _error = 'sourceUnavailable');
    } finally {
      if (mounted && identical(_operation, token)) {
        setState(() {
          _operation = null;
          _openingTitle = false;
        });
      }
    }
  }

  Future<void> _openMatch(SceneMatch match) async {
    if (_busy) return;
    final token = CancelToken();
    final cancellation = DiscoverCancellation(isCurrent: () => _current(token));
    unawaited(token.whenCancel.then((_) => cancellation.cancel()));
    setState(() {
      _operation = token;
      _openingMatch = match;
      _error = null;
    });
    try {
      final resolve = widget.resolvePlayback ?? AnimeScenePlayback.resolve;
      final destination = await resolve(
        match,
        current: () => _current(token),
        cancellation: cancellation,
      );
      if (!mounted || !_current(token)) return;
      if (destination == null) {
        setState(() => _error = 'sourceNotFound');
        return;
      }
      final navigate = widget.openPlayback;
      if (navigate != null) {
        await navigate(context, destination);
      } else {
        await DetailPage.open(
          context,
          package: destination.package,
          url: destination.url,
          scene: destination.intent,
        );
      }
    } catch (_) {
      if (_current(token)) setState(() => _error = 'sourceUnavailable');
    } finally {
      cancellation.cancel();
      if (mounted && identical(_operation, token)) {
        setState(() {
          _operation = null;
          _openingMatch = null;
        });
      }
    }
  }

  Future<void> _search(SceneMatch match) async {
    if (_busy) return;
    await SearchPage.openWork(
      match.searchTitle,
      type: ExtensionType.bangumi,
      mediaId: match.anilistId,
    );
  }

  Future<void> _anilist(SceneMatch match) async {
    try {
      if (!await ExternalBrowserService.open(
        Uri.https('anilist.co', '/anime/${match.anilistId}'),
      )) {
        throw StateError('openLink');
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'openLink');
    }
  }

  String _time(double value) {
    final seconds = value.floor(), minutes = seconds ~/ 60;
    return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _operation?.cancel();
    _lookup.close();
    _characters?.close();
    widget.sourceLookup?.close();
    _scroll.dispose();
    _pasteFocus.dispose();
    _replaceFrames(const []);
    super.dispose();
  }

  List<Widget> _characterResults(BuildContext context) {
    final hits = _characterHits;
    if (hits == null) return const [];
    final theme = Theme.of(context);
    return [
      const SizedBox(height: 20),
      Text(
        _t('Personajes · AnimeTrace', 'Characters · AnimeTrace'),
        style: theme.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 8),
      if (hits.isEmpty)
        Text(
          _t(
            'No se reconoció ningún personaje. Prueba un rostro más grande o identifica la escena.',
            'No characters recognized. Try a larger face or identify the scene.',
          ),
        ),
      for (final (i, hit) in hits.indexed)
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          color: theme.colorScheme.surfaceContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hit.work,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(hit.character),
                if (hit.uncertain)
                  Text(
                    _t('Coincidencia incierta', 'Uncertain match'),
                    style: theme.textTheme.bodySmall,
                  ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  key: Key('scene-character-search-$i'),
                  onPressed: _busy
                      ? null
                      : () => _searchTitle(hit.work, character: true),
                  icon: const Icon(Icons.search),
                  label: Text(_t('Buscar en Eri', 'Search in Eri')),
                ),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _match(SceneMatch match, int index) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final score = '${(match.similarity * 100).toStringAsFixed(1)}%';
    final strong = match.similarity >= .90;
    final opening = identical(_openingMatch, match);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: colors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: index == 0
              ? colors.primary.withValues(alpha: .48)
              : colors.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('scene-match-$index'),
        onTap: _busy || widget.binding ? null : () => _openMatch(match),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                index == 0
                    ? _t('Mejor coincidencia', 'Best match')
                    : _t('Otra coincidencia', 'Other match'),
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: index == 0 ? colors.primary : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (match.preview != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        match.preview.toString(),
                        width: 118,
                        height: 80,
                        fit: BoxFit.cover,
                        cacheWidth: 384,
                        errorBuilder: (_, __, ___) => const SizedBox(
                          width: 118,
                          height: 80,
                          child: Center(
                            child: Icon(Icons.image_not_supported_outlined),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          match.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (match.romaji.isNotEmpty &&
                            match.romaji != match.title)
                          Text(
                            match.romaji,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        const SizedBox(height: 6),
                        Text(
                          '$score ${_t('de similitud', 'similarity')} · ${strong ? _t('Coincidencia probable', 'Likely match') : _t('Coincidencia incierta', 'Uncertain match')}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: strong
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          '${match.episode == null ? _t('Episodio no identificado', 'Episode unknown') : _t('Episodio ', 'Episode ') + match.episode!} · ${_time(match.from)}',
                        ),
                        if ((_result?.searchedFrames ?? 0) > 1 &&
                            match.agreement > 0)
                          Text(
                            '${match.agreement}/${_result!.searchedFrames} ${_t('fotogramas coincidentes', 'matching frames')}',
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (widget.binding)
                    FilledButton.icon(
                      key: Key('scene-bind-$index'),
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).pop(match.anilistId),
                      icon: const Icon(Icons.link),
                      label: Text(_t('Usar en esta ficha', 'Link this title')),
                    )
                  else
                    FilledButton.tonalIcon(
                      key: Key('scene-watch-$index'),
                      onPressed: _busy ? null : () => _openMatch(match),
                      icon: opening
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.play_arrow),
                      label: Text(
                        opening
                            ? _t('Buscando fuente…', 'Finding source…')
                            : match.episode == null || match.episodeIsAmbiguous
                            ? _t('Ver anime', 'Watch anime')
                            : _t('Ver episodio', 'Watch episode'),
                      ),
                    ),
                  TextButton.icon(
                    onPressed: _busy ? null : () => _search(match),
                    icon: const Icon(Icons.search),
                    label: Text(_t('Buscar por título', 'Search by title')),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : () => _anilist(match),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('AniList'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _preview(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (_frames.isEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: AspectRatio(
          aspectRatio: 16 / 10,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                'assets/images/scene-example.webp',
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x10051424),
                      Color(0x00051424),
                      Color(0xc4051424),
                    ],
                    stops: [0, .48, 1],
                  ),
                ),
              ),
              for (final corner in [
                Alignment.topLeft,
                Alignment.topRight,
                Alignment.bottomLeft,
                Alignment.bottomRight,
              ])
                Align(
                  alignment: corner,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        border: Border(
                          top: corner.y < 0
                              ? const BorderSide(
                                  color: Colors.white70,
                                  width: 2,
                                )
                              : BorderSide.none,
                          bottom: corner.y > 0
                              ? const BorderSide(
                                  color: Colors.white70,
                                  width: 2,
                                )
                              : BorderSide.none,
                          left: corner.x < 0
                              ? const BorderSide(
                                  color: Colors.white70,
                                  width: 2,
                                )
                              : BorderSide.none,
                          right: corner.x > 0
                              ? const BorderSide(
                                  color: Colors.white70,
                                  width: 2,
                                )
                              : BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(32, 16, 32, 32),
                  child: Text(
                    _t('Ejemplo de captura', 'Example screenshot'),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final multiple = _frames.length > 1;
        const gap = 8.0;
        final columns = multiple && constraints.maxWidth >= 260 ? 2 : 1;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (index, bytes) in _frames.indexed)
              SizedBox(
                width: width,
                child: AspectRatio(
                  aspectRatio: 16 / 10,
                  child: Semantics(
                    selected: multiple ? index == _frame : null,
                    label: _t('Captura ${index + 1}', 'Frame ${index + 1}'),
                    child: InkWell(
                      key: ValueKey('scene-frame-$index'),
                      onTap: _busy || !multiple
                          ? null
                          : () => setState(() {
                              if (index == _frame) return;
                              _frame = index;
                              _characterHits = null;
                              _error = null;
                            }),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(16),
                          border: multiple && _frame == index
                              ? Border.all(color: colors.primary, width: 3)
                              : null,
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.memory(
                              bytes,
                              key: const Key('scene-image-preview'),
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const Center(
                                child: Icon(Icons.broken_image_outlined),
                              ),
                            ),
                            if (multiple)
                              Positioned(
                                top: 8,
                                left: 8,
                                child: CircleAvatar(
                                  radius: 14,
                                  backgroundColor: index == _frame
                                      ? colors.primary
                                      : Colors.black87,
                                  foregroundColor: index == _frame
                                      ? colors.onPrimary
                                      : Colors.white,
                                  child: Text(
                                    '${index + 1}',
                                    textScaler: TextScaler.noScaling,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _operationStatus(BuildContext context) {
    final message = _searching
        ? '${_t('Buscando escena', 'Searching frame')} $_done/$_total'
        : _findingCharacters
        ? _t(
            'Buscando personajes en AnimeTrace…',
            'Looking for characters on AnimeTrace…',
          )
        : _openingTitle
        ? _t('Buscando el título en Eri…', 'Finding the title in Eri…')
        : _openingMatch != null
        ? _t(
            'Buscando el anime en tus extensiones…',
            'Finding the anime in your extensions…',
          )
        : _t('Preparando archivo local…', 'Preparing local file…');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        LinearProgressIndicator(
          value: _searching && _total > 0 ? _done / _total : null,
          borderRadius: BorderRadius.circular(6),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(message, style: Theme.of(context).textTheme.bodySmall),
            TextButton(
              key: const Key('scene-cancel'),
              onPressed: () => _operation?.cancel(),
              child: Text(_t('Cancelar', 'Cancel')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _composer(BuildContext context, {required bool wide}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasFrames = _frames.isNotEmpty;
    final preview = _preview(context);
    final input = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _t('Identificar anime', 'Identify anime'),
          style:
              (wide
                      ? theme.textTheme.headlineLarge
                      : theme.textTheme.headlineMedium)
                  ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -.6),
        ),
        const SizedBox(height: 8),
        Text(
          _t(
            'Elige un fotograma nítido o una imagen donde se vea bien el rostro.',
            'Choose a clear scene or an image with a visible face.',
          ),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.45,
          ),
        ),
        if (!wide && hasFrames) ...[const SizedBox(height: 16), preview],
        const SizedBox(height: 22),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (_desktopClipboard)
              if (hasFrames)
                OutlinedButton.icon(
                  key: const Key('scene-paste-image'),
                  onPressed: _busy ? null : _paste,
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: Text(_t('Pegar imagen', 'Paste image')),
                )
              else
                FilledButton.tonalIcon(
                  key: const Key('scene-paste-image'),
                  onPressed: _busy ? null : _paste,
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: Text(
                    _t('Pegar imagen · Ctrl+V', 'Paste image · Ctrl+V'),
                  ),
                ),
            OutlinedButton.icon(
              key: const Key('scene-select-image'),
              onPressed: _busy ? null : () => _pick(),
              icon: const Icon(Icons.image_outlined, size: 18),
              label: Text(_t('Seleccionar imagen', 'Select image')),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          runSpacing: 6,
          children: [
            if (AnimeSceneClip.supported)
              TextButton.icon(
                onPressed: _busy ? null : () => _pick(video: true),
                icon: const Icon(Icons.video_file_outlined, size: 18),
                label: Text(_t('Importar vídeo corto', 'Import short video')),
              ),
            if (hasFrames)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _replaceFrames(const []);
                        _error = null;
                      }),
                child: Text(_t('Quitar', 'Clear')),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          _t('Identifica sin clave', 'Identify without a key'),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _frames.length > 1
              ? _t(
                  'Escena envía las capturas a trace.moe. Personaje envía solo la captura ${_frame + 1} a AnimeTrace. Pulsa otra para cambiarla.',
                  'Scene sends the frames to trace.moe. Character sends only frame ${_frame + 1} to AnimeTrace. Select a frame to change it.',
                )
              : _t(
                  'Escena busca el episodio en trace.moe. Personaje busca la serie en AnimeTrace. Solo el servicio que elijas recibirá la captura.',
                  'Scene finds episodes on trace.moe. Character finds shows on AnimeTrace. Only the service you choose receives the frame.',
                ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const Key('scene-identify'),
              onPressed: _busy || !hasFrames ? null : _identify,
              icon: const Icon(Icons.movie_outlined, size: 19),
              label: Text(_t('Identificar escena', 'Identify scene')),
            ),
            FilledButton.tonalIcon(
              key: const Key('scene-identify-character'),
              onPressed: _busy || !hasFrames ? null : _identifyCharacters,
              icon: const Icon(
                Icons.face_retouching_natural_outlined,
                size: 19,
              ),
              label: Text(_t('Identificar personaje', 'Identify character')),
            ),
          ],
        ),
        if (_busy) _operationStatus(context),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(23),
      ),
      child: Padding(
        padding: EdgeInsets.all(wide ? 30 : 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              Row(
                children: [
                  Expanded(flex: 5, child: input),
                  const SizedBox(width: 28),
                  Expanded(flex: 7, child: preview),
                ],
              )
            else ...[
              input,
              if (!hasFrames) ...[const SizedBox(height: 18), preview],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final characters = _characterResults(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: CallbackShortcuts(
          bindings: {
            if (_desktopClipboard)
              const SingleActivator(
                LogicalKeyboardKey.keyV,
                control: true,
              ): () {
                if (!_busy) unawaited(_paste());
              },
          },
          child: Focus(
            focusNode: _pasteFocus,
            autofocus: true,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1240),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 900;
                    return ListView(
                      controller: _scroll,
                      padding: wide
                          ? const EdgeInsets.fromLTRB(36, 36, 36, 32)
                          : const EdgeInsets.all(16),
                      children: [
                        _composer(context, wide: wide),
                        if (_frames.isNotEmpty) _sources(context),
                        SizedBox(key: _anchor, height: 1),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              _message(_error!),
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                        if (_charactersFirst) ...characters,
                        if (result != null) ...[
                          const SizedBox(height: 24),
                          Text(
                            _t('Coincidencias', 'Matches'),
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (result.warning != null)
                            Text(
                              _t('Búsqueda parcial. ', 'Partial search. ') +
                                  _message(result.warning!),
                            ),
                          if (result.matches.isEmpty)
                            Text(
                              _t(
                                'No se encontraron coincidencias. Prueba una escena más nítida o sin texto.',
                                'No matches found. Try a clearer scene or a frame without overlaid text.',
                              ),
                            ),
                          for (var i = 0; i < result.matches.length; i++)
                            _match(result.matches[i], i),
                          if (result.matches.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Text(
                                _t(
                                  'Pulsa una coincidencia para abrir el anime en tus extensiones. Los episodios verificados empiezan a reproducirse al abrirlos. El minuto corresponde a la edición indexada.',
                                  'Select a match to open it in your extensions. Verified episodes start playing when opened. The timestamp refers to the indexed edition.',
                                ),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                        if (!_charactersFirst) ...characters,
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
