import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/search/search_page.dart';
import 'package:url_launcher/url_launcher.dart';

String sceneText(BuildContext context, String es, String en) {
  var language = Localizations.localeOf(context).languageCode;
  try {
    final configured = JiruHubStorage.getSetting(SettingKey.language);
    if (configured is String) language = configured.split(RegExp(r'[-_]')).first;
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
typedef ScenePlaybackNavigation = Future<void> Function(BuildContext context, ScenePlaybackDestination destination);

class IdentifyAnimePage extends StatefulWidget {
  const IdentifyAnimePage({super.key, this.lookup, this.resolvePlayback, this.openPlayback});

  /// Optional dependencies keep the image-input and navigation flow testable.
  /// The page owns the supplied lookup and closes it on disposal.
  final AnimeSceneLookup? lookup;
  final ScenePlaybackResolver? resolvePlayback;
  final ScenePlaybackNavigation? openPlayback;
  @override
  State<IdentifyAnimePage> createState() => _IdentifyAnimePageState();
}

class _IdentifyAnimePageState extends State<IdentifyAnimePage> {
  static const _clipboard = MethodChannel('sameeri/anime_scene_clipboard');
  late final AnimeSceneLookup _lookup;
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
      mounted && !token.isCancelled && identical(_operation, token) && (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    _lookup = widget.lookup ?? AnimeSceneLookup();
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
    'clipSize' => _t('Selecciona un archivo local de hasta 250 MiB.', 'Select a local file up to 250 MiB.'),
    'clipDuration' => _t(
      'El vídeo debe durar entre 0,1 segundos y 3 minutos.',
      'The clip must be between 0.1 seconds and 3 minutes long.',
    ),
    'invalidClip' => _t('No se pudieron extraer escenas de ese archivo.', 'Could not extract frames from that file.'),
    'clipTimeout' => _t(
      'Se agotó el tiempo al analizar el vídeo. Prueba un recorte más corto.',
      'Video processing timed out. Try a shorter clip.',
    ),
    'clipUnsupported' => _t('Importa una captura en este dispositivo.', 'Import a screenshot on this device.'),
    'ffmpegMissing' => _t(
      'Para importar vídeos, instala FFmpeg (ffmpeg y ffprobe en PATH). Puedes identificar capturas sin instalar nada.',
      'Video import requires FFmpeg (ffmpeg and ffprobe on PATH). Screenshots work without it.',
    ),
    'quota' => _t(
      'trace.moe ha limitado las consultas. Inténtalo más tarde.',
      'trace.moe is rate limiting searches. Try again later.',
    ),
    'timeout' => _t('La búsqueda tardó demasiado. Inténtalo de nuevo.', 'Search timed out. Try again.'),
    'network' => _t(
      'No hay conexión con trace.moe. Comprueba internet.',
      'Could not reach trace.moe. Check your connection.',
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
    _ => _t('No se pudo completar la operación.', 'Could not complete the operation.'),
  };

  void _replaceFrames(List<Uint8List> frames) {
    for (final old in _frames) {
      unawaited(MemoryImage(old).evict());
    }
    _frames = frames;
    _result = null;
  }

  Future<void> _prepare(Future<List<Uint8List>> Function(CancelToken) load) async {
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
      if (mounted && !token.isCancelled) setState(() => _error = 'invalidImage');
    } finally {
      if (mounted && identical(_operation, token)) {
        setState(() => _operation = null);
        if (ModalRoute.of(context)?.isCurrent ?? true) _pasteFocus.requestFocus();
      }
    }
  }

  Future<void> _pick({bool video = false}) => _prepare((token) async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: video ? AnimeSceneClip.extensions : ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'],
        allowMultiple: false,
        withData: false,
      );
    } catch (_) {
      checkSceneCancellation(token);
      if (!Platform.isLinux) throw const SceneLookupFailure('pickerUnavailable');
      // file_picker on Linux needs zenity/kdialog/qarma. GTK is already part of
      // the desktop runner, so offer its asynchronous chooser when those fail.
      final String? path;
      try {
        path = await _clipboard.invokeMethod<String>(video ? 'pickClip' : 'pickImage');
      } catch (_) {
        throw const SceneLookupFailure('pickerUnavailable');
      }
      checkSceneCancellation(token);
      if (path == null) return const [];
      return video ? AnimeSceneClip.frames(path, token) : [await readSceneImage(path)];
    }
    checkSceneCancellation(token);
    if (result == null || result.files.isEmpty) return const [];
    final file = result.files.single;
    final path = file.path;
    if (path == null) {
      if (!video && file.bytes != null) return [await normalizeSceneImage(file.bytes!)];
      throw SceneLookupFailure(video ? 'invalidClip' : 'invalidImage');
    }
    if (video) return AnimeSceneClip.frames(path, token);
    return [await readSceneImage(path)];
  });

  Future<void> _paste() => _prepare((token) async {
    final Uint8List? bytes;
    try {
      bytes = await _clipboard.invokeMethod<Uint8List>('readImage').timeout(const Duration(seconds: 8));
    } on PlatformException catch (error) {
      throw SceneLookupFailure(error.code == 'image_size' ? 'imageSize' : 'clipboardUnavailable');
    } catch (_) {
      throw const SceneLookupFailure('clipboardUnavailable');
    }
    checkSceneCancellation(token);
    if (bytes == null || bytes.isEmpty) throw const SceneLookupFailure('clipboardEmpty');
    return [await normalizeSceneImage(bytes)];
  });

  Future<void> _identify() async {
    if (_busy || _frames.isEmpty) return;
    final token = CancelToken();
    final frames = List<Uint8List>.of(_frames);
    setState(() {
      _operation = token;
      _searching = true;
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
      if (mounted && identical(_operation, token))
        setState(() {
          _operation = null;
          _searching = false;
        });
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
      final destination = await resolve(match, current: () => _current(token), cancellation: cancellation);
      if (!mounted || !_current(token)) return;
      if (destination == null) {
        setState(() => _error = 'sourceNotFound');
        return;
      }
      final navigate = widget.openPlayback;
      if (navigate != null) {
        await navigate(context, destination);
      } else if (Platform.isAndroid) {
        await Get.to<void>(
          () => DetailPage(
            url: destination.url,
            package: destination.package,
            tag: DiscoverNavigation.detailTag(destination.package, destination.url),
            scenePlayback: destination.intent,
          ),
        );
      } else {
        final location = DiscoverNavigation.detailLocation(destination.package, destination.url);
        if (location == null) throw StateError('sourceUnavailable');
        await router.push<void>(location, extra: destination.intent);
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
    if (Platform.isAndroid) {
      await Get.to<void>(() => SearchPage(initialQuery: match.searchTitle, initialType: ExtensionType.bangumi,initialAnimeId:match.anilistId));
    } else {
      await router.push<void>(
        Uri(path: '/search', queryParameters: {'q': match.searchTitle, 'type': 'anime','animeId':match.anilistId.toString()}).toString(),
      );
    }
  }

  Future<void> _anilist(SceneMatch match) async {
    try {
      if (!await launchUrl(
        Uri.https('anilist.co', '/anime/' + match.anilistId.toString()),
        mode: LaunchMode.externalApplication,
      ))
        throw StateError('openLink');
    } catch (_) {
      if (mounted) setState(() => _error = 'openLink');
    }
  }

  String _time(double value) {
    final seconds = value.floor(), minutes = seconds ~/ 60;
    return minutes.toString() + ':' + (seconds % 60).toString().padLeft(2, '0');
  }

  @override
  void dispose() {
    _operation?.cancel();
    _lookup.close();
    _pasteFocus.dispose();
    _replaceFrames(const []);
    super.dispose();
  }

  Widget _match(SceneMatch match, int index) {
    final score = (match.similarity * 100).toStringAsFixed(1) + '%';
    final strong = match.similarity >= .90;
    final opening = identical(_openingMatch, match);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('scene-match-$index'),
        onTap: _busy ? null : () => _openMatch(match),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                index == 0 ? _t('Mejor coincidencia', 'Best match') : _t('Otra coincidencia', 'Other match'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 6),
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
                          child: Center(child: Icon(Icons.image_not_supported_outlined)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(match.title, style: Theme.of(context).textTheme.titleMedium),
                        if (match.romaji.isNotEmpty && match.romaji != match.title)
                          Text(match.romaji, style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 6),
                        Text(
                          score +
                              ' ' +
                              _t('de similitud', 'similarity') +
                              ' · ' +
                              (strong
                                  ? _t('Coincidencia probable', 'Likely match')
                                  : _t('Coincidencia incierta', 'Uncertain match')),
                        ),
                        Text(
                          (match.episode == null
                                  ? _t('Episodio no identificado', 'Episode unknown')
                                  : _t('Episodio ', 'Episode ') + match.episode!) +
                              ' · ' +
                              _time(match.from),
                        ),
                        if ((_result?.searchedFrames ?? 0) > 1 && match.agreement > 0)
                          Text(
                            match.agreement.toString() +
                                '/' +
                                _result!.searchedFrames.toString() +
                                ' ' +
                                _t('fotogramas coincidentes', 'matching frames'),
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
                  FilledButton.tonalIcon(
                    key: Key('scene-watch-$index'),
                    onPressed: _busy ? null : () => _openMatch(match),
                    icon: opening
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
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

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Material(
      color: Colors.transparent,
      child: SafeArea(
        child: CallbackShortcuts(
          bindings: {
            if (_desktopClipboard)
              const SingleActivator(LogicalKeyboardKey.keyV, control: true): () {
                if (!_busy) unawaited(_paste());
              },
          },
          child: Focus(
            focusNode: _pasteFocus,
            autofocus: true,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(_t('Identificar anime', 'Identify anime'), style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 6),
                Text(
                  _desktopClipboard
                      ? _t(
                          'Copia una captura de un anime y pégala con Ctrl+V, o selecciona una imagen para buscar su origen.',
                          'Copy an anime screenshot and paste it with Ctrl+V, or select an image to find its source.',
                        )
                      : _t(
                          'Selecciona una captura de un anime para buscar su origen.',
                          'Select an anime screenshot to find its source.',
                        ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_frames.isEmpty)
                          const Padding(padding: EdgeInsets.all(24), child: Icon(Icons.image_search_outlined, size: 64))
                        else
                          Center(
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final bytes in _frames)
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.memory(
                                      bytes,
                                      key: const Key('scene-image-preview'),
                                      width: 220,
                                      height: 132,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) => const SizedBox(
                                        width: 220,
                                        height: 132,
                                        child: Icon(Icons.broken_image_outlined),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 12),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              key: const Key('scene-select-image'),
                              onPressed: _busy ? null : () => _pick(),
                              icon: const Icon(Icons.image_outlined),
                              label: Text(_t('Seleccionar imagen', 'Select image')),
                            ),
                            if (_desktopClipboard)
                              OutlinedButton.icon(
                                key: const Key('scene-paste-image'),
                                onPressed: _busy ? null : _paste,
                                icon: const Icon(Icons.content_paste),
                                label: Text(_t('Pegar imagen', 'Paste image')),
                              ),
                            if (AnimeSceneClip.supported)
                              OutlinedButton.icon(
                                onPressed: _busy ? null : () => _pick(video: true),
                                icon: const Icon(Icons.video_file_outlined),
                                label: Text(_t('Importar vídeo corto', 'Import short video')),
                              ),
                            if (_frames.isNotEmpty)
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
                          _t(
                            'Al pulsar Identificar se enviarán solo las capturas mostradas a trace.moe. '
                                'ERI no guarda las imágenes ni sube el vídeo completo. Los resultados incluyen datos de AniList.',
                            'Identify sends only the displayed frames to trace.moe. ERI does not save your images or upload the full video. Results include AniList data.',
                          ),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          key: const Key('scene-identify'),
                          onPressed: _busy || _frames.isEmpty ? null : _identify,
                          icon: const Icon(Icons.search),
                          label: Text(_t('Identificar anime', 'Identify anime')),
                        ),
                        if (_busy) ...[
                          const SizedBox(height: 10),
                          LinearProgressIndicator(value: _searching && _total > 0 ? _done / _total : null),
                          Text(
                            _searching
                                ? _t('Buscando escena ', 'Searching frame ') +
                                      _done.toString() +
                                      '/' +
                                      _total.toString()
                                : _openingMatch != null
                                ? _t('Buscando el anime en tus extensiones…', 'Finding the anime in your extensions…')
                                : _t('Preparando archivo local…', 'Preparing local file…'),
                          ),
                          TextButton(
                            key: const Key('scene-cancel'),
                            onPressed: () => _operation?.cancel(),
                            child: Text(_t('Cancelar', 'Cancel')),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(_message(_error!), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                if (result != null) ...[
                  const SizedBox(height: 18),
                  Text(_t('Coincidencias', 'Matches'), style: Theme.of(context).textTheme.titleLarge),
                  if (result.warning != null)
                    Text(_t('Búsqueda parcial. ', 'Partial search. ') + _message(result.warning!)),
                  if (result.matches.isEmpty)
                    Text(
                      _t(
                        'No se encontraron coincidencias. Prueba una escena más nítida o un fotograma sin texto.',
                        'No matches found. Try a clearer scene or a frame without overlaid text.',
                      ),
                    ),
                  for (var i = 0; i < result.matches.length; i++) _match(result.matches[i], i),
                  const SizedBox(height: 8),
                  Text(
                    _t(
                      'Pulsa una tarjeta para abrir el anime en tus extensiones. Si se verifica el episodio, empezará la reproducción; '
                          'si no, podrás elegirlo en su ficha. La similitud no garantiza la identidad: las imágenes editadas, fan art o '
                          'animes sin indexar pueden no coincidir. El minuto corresponde a la edición indexada.',
                      'Click a card to open the anime in your extensions. A verified episode starts playing; otherwise, choose one '
                          'from the anime details. Similarity is not certainty: edited images, fan art and unindexed anime may not match. '
                          'The timestamp refers to the indexed edition.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
