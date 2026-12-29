import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/data/services/anime_character_lookup.dart';
import 'package:jiruhub/data/services/local_character_lookup.dart';
import 'package:jiruhub/views/dialogs/anime_scene_crop_dialog.dart';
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

enum _CharacterOption { device, animeTrace, remove }

class IdentifyAnimePage extends StatefulWidget {
  const IdentifyAnimePage({
    super.key,
    this.lookup,
    this.characterLookup,
    this.localCharacterLookup,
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
  final LocalCharacterLookup? localCharacterLookup;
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
  late final LocalCharacterLookup? _local;
  final _uncropped = <int, Uint8List>{};
  bool _onDevice = false, _hasModel = false, _localHits = false;
  bool _downloading = false;
  int _downloadPercent = 0;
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
    _local = widget.localCharacterLookup ?? LocalCharacterLookup.available();
    _onDevice = _local != null;
    _hasModel = _local?.installed ?? false;
  }

  String _limitMessage() {
    final retry = _characters?.retryAt?.toLocal();
    if (retry == null || !(_characters?.reportedWait ?? false)) {
      return _t(
        'AnimeTrace alcanzó su límite y no indicó cuándo se renueva. Eri pausa los nuevos envíos un minuto.',
        'AnimeTrace reached its limit without a reset time. Eri pauses new uploads for one minute.',
      );
    }
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(retry),
      alwaysUse24HourFormat: true,
    );
    final date = MaterialLocalizations.of(context).formatShortDate(retry);
    return _t(
      'AnimeTrace alcanzó su límite. Vuelve a intentar a partir del $date a las $time.',
      'AnimeTrace reached its limit. Try again after $time on $date.',
    );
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
      'trace.moe ha limitado la búsqueda de escenas. Puedes identificar el personaje con esta captura.',
      'trace.moe limited scene searches. You can identify a character using this frame.',
    ),
    'characterQuota' => _limitMessage(),
    'characterOffline' => _t(
      'No se pudo conectar con AnimeTrace. Comprueba tu conexión o prueba otra opción.',
      'Could not connect to AnimeTrace. Check your connection or try another option.',
    ),
    'characterUnavailable' => _t(
      'AnimeTrace no pudo procesar la captura. Prueba otra opción o inténtalo más tarde.',
      'AnimeTrace could not process the frame. Try another option or retry later.',
    ),
    'providerBusy' => _t(
      'AnimeTrace está ocupado. Inténtalo más tarde.',
      'AnimeTrace is busy. Try again later.',
    ),
    'modelDownload' => _t(
      'No se pudo descargar el modelo. Comprueba tu conexión e inténtalo de nuevo.',
      'Could not download the model. Check your connection and try again.',
    ),
    'modelStorage' => _t(
      'No se pudo guardar el cambio. Comprueba el espacio libre y los permisos.',
      'Could not save the change. Check free space and permissions.',
    ),
    'modelIntegrity' => _t(
      'El modelo local está incompleto o dañado. Descárgalo de nuevo.',
      'The local model is incomplete or damaged. Download it again.',
    ),
    'localTimeout' => _t(
      'El análisis local tardó demasiado. Prueba recortar la imagen.',
      'Local analysis timed out. Try cropping the image.',
    ),
    'localUnavailable' => _t(
      'No se pudo analizar la captura en este equipo. La imagen no se envió a ningún servicio.',
      'This device could not analyze the frame. No image was uploaded.',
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
    for (final old in [..._frames, ..._uncropped.values]) {
      unawaited(MemoryImage(old).evict());
    }
    _uncropped.clear();
    if (_frames.isNotEmpty || frames.isEmpty) _onDevice = _local != null;
    _frames = frames;
    _result = null;
    _frame = 0;
    _characterHits = null;
    _charactersFirst = false;
  }

  void _changeCrop(Uint8List? cropped) {
    final previous = _frames[_frame];
    if (cropped != null) _uncropped.putIfAbsent(_frame, () => previous);
    _frames = List.of(_frames)
      ..[_frame] = cropped ?? _uncropped.remove(_frame)!;
    unawaited(MemoryImage(previous).evict());
    _result = null;
    _characterHits = null;
    _error = null;
    _charactersFirst = false;
    _onDevice = _local != null;
  }

  Future<void> _crop() async {
    if (_busy || _frames.isEmpty) return;
    final original = _frames[_frame];
    final rect = await showDialog<Rect>(
      context: context,
      builder: (_) =>
          AnimeSceneCropDialog(png: original, spanish: _t('es', 'en') == 'es'),
    );
    if (rect == null ||
        !mounted ||
        _busy ||
        _frames.isEmpty ||
        !identical(_frames[_frame], original)) {
      return;
    }
    await _prepare(
      (_) async => [await cropSceneFrame(original, rect)],
      crop: true,
    );
  }

  Future<void> _prepare(
    Future<List<Uint8List>> Function(CancelToken) load, {
    bool crop = false,
  }) async {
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
      setState(
        () => crop ? _changeCrop(frames.single) : _replaceFrames(frames),
      );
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
        !_charactersFirst &&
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

  Future<void> _installModel() async {
    final local = _local;
    if (_busy || local == null) return;
    final token = CancelToken();
    setState(() {
      _operation = token;
      _downloading = true;
      _onDevice = true;
      _downloadPercent = 0;
      _error = null;
    });
    try {
      await local.install(token, (received, total) {
        final percent = received * 100 ~/ total;
        if (percent != _downloadPercent && _current(token)) {
          setState(() => _downloadPercent = percent);
        }
      });
    } on SceneLookupFailure catch (e) {
      if (_current(token)) setState(() => _error = e.code);
    } catch (_) {
      if (_current(token)) setState(() => _error = 'modelDownload');
    } finally {
      if (mounted && identical(_operation, token)) {
        setState(() {
          _operation = null;
          _downloading = false;
          _hasModel = local.installed && _error != 'modelIntegrity';
        });
      }
    }
  }

  Future<void> _chooseEngine(_CharacterOption option) async {
    if (_busy || _local == null) return;
    if (option != _CharacterOption.remove) {
      setState(() {
        _onDevice = option == _CharacterOption.device;
        _error = null;
      });
      return;
    }
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _t('¿Eliminar el modelo local?', 'Remove the local model?'),
        ),
        content: Text(
          _t(
            'Liberarás 200 MiB. Para volver a identificar personajes sin conexión tendrás que descargar el modelo otra vez.',
            'Free up 200 MiB. Download the model again to identify characters offline.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_t('Cancelar', 'Cancel')),
          ),
          FilledButton(
            key: const Key('scene-confirm-remove-model'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(_t('Eliminar', 'Remove')),
          ),
        ],
      ),
    );
    if (!mounted || _busy || remove != true) return;
    setState(() {
      _operation = CancelToken();
      _error = null;
    });
    try {
      await _local.remove();
    } catch (_) {
      if (mounted) setState(() => _error = 'modelStorage');
    } finally {
      if (mounted) {
        setState(() {
          _operation = null;
          _hasModel = _local.installed;
        });
      }
    }
  }

  Future<void> _identifyCharacters() async {
    if (_busy || _frames.isEmpty) return;
    final token = CancelToken();
    final device = _onDevice;
    setState(() {
      _operation = token;
      _findingCharacters = true;
      _charactersFirst = true;
      _error = null;
    });
    try {
      final hits = device
          ? await _local!.search(_frames[_frame], token)
          : await (_characters ??= AnimeCharacterLookup()).search(
              _frames[_frame],
              token,
            );
      if (_current(token)) {
        setState(() {
          _characterHits = hits;
          _localHits = device;
        });
      }
    } on SceneLookupFailure catch (e) {
      if (_current(token)) {
        setState(() {
          if (e.code == 'modelIntegrity') _hasModel = false;
          _error = switch (e.code) {
            'quota' => 'characterQuota',
            'network' || 'timeout' => 'characterOffline',
            'providerUnavailable' ||
            'providerResponse' => 'characterUnavailable',
            _ => e.code,
          };
        });
      }
    } catch (_) {
      if (_current(token)) {
        setState(
          () => _error = device ? 'localUnavailable' : 'characterOffline',
        );
      }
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

  Widget _errorPanel(BuildContext context) {
    final message = _error!;
    final theme = Theme.of(context);
    final limited = message == 'characterQuota' || message == 'providerBusy';
    final canTryLocal =
        _local != null &&
        (limited ||
            message == 'characterOffline' ||
            message == 'characterUnavailable');
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              _message(message),
              style: TextStyle(
                color: limited
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.error,
              ),
            ),
          ),
          if (canTryLocal)
            TextButton.icon(
              key: const Key('scene-local-after-limit'),
              icon: const Icon(Icons.computer_rounded),
              onPressed: _busy
                  ? null
                  : () {
                      setState(() => _onDevice = true);
                      if (_hasModel) {
                        unawaited(_identifyCharacters());
                      } else {
                        unawaited(_installModel());
                      }
                    },
              label: Text(
                _hasModel
                    ? _t(
                        'Identificar en este equipo',
                        'Identify on this device',
                      )
                    : _t(
                        'Descargar modelo local · 200 MiB',
                        'Download local model · 200 MiB',
                      ),
              ),
            ),
        ],
      ),
    );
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
    _local?.close();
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
        _localHits
            ? _t('Resultado en este equipo', 'On-device result')
            : _t('Personajes · AnimeTrace', 'Characters · AnimeTrace'),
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
      for (final (i, hit) in hits.indexed) _characterCard(hit, i),
    ];
  }

  Widget _characterCard(CharacterMatch hit, int index) {
    final theme = Theme.of(context);
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          hit.character.isNotEmpty ? hit.character : hit.work,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (hit.work.isNotEmpty && hit.character.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            hit.work,
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
        if (hit.uncertain)
          Text(
            hit.character.isEmpty
                ? _t(
                    'Posible serie. Recorta el rostro para identificar al personaje.',
                    'Possible series. Crop the face to identify the character.',
                  )
                : hit.work.isEmpty
                ? _t(
                    'Posible personaje. No se pudo identificar la serie.',
                    'Possible character. The series could not be identified.',
                  )
                : _t('Coincidencia incierta', 'Uncertain match'),
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        if (_localHits && hit.uncertain)
          TextButton.icon(
            onPressed: _busy ? null : _crop,
            icon: const Icon(Icons.crop),
            label: Text(_t('Recortar captura', 'Crop frame')),
          ),
        if (hit.work.isNotEmpty)
          FilledButton.tonalIcon(
            key: Key('scene-character-search-$index'),
            onPressed: _busy
                ? null
                : () => _searchTitle(hit.work, character: true),
            icon: const Icon(Icons.search),
            label: Text(_t('Buscar en Eri', 'Search in Eri')),
          ),
      ],
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 680 ||
                MediaQuery.textScalerOf(context).scale(14) > 18) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [details, const SizedBox(height: 10), actions],
              );
            }
            return Row(
              children: [
                Expanded(child: details),
                const SizedBox(width: 18),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * .48,
                  ),
                  child: actions,
                ),
              ],
            );
          },
        ),
      ),
    );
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
                              _onDevice = _local != null;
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
    final message = _downloading
        ? _downloadPercent == 100
              ? _t('Verificando modelo…', 'Verifying model…')
              : _t(
                  'Descargando modelo · $_downloadPercent %',
                  'Downloading model · $_downloadPercent%',
                )
        : _searching
        ? '${_t('Buscando escena', 'Searching frame')} $_done/$_total'
        : _findingCharacters && _onDevice
        ? _t('Analizando en este equipo…', 'Analyzing on this device…')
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
          value: _downloading
              ? _downloadPercent / 100
              : _searching && _total > 0
              ? _done / _total
              : null,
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

  String _disclosure() {
    final multiple = _frames.length > 1;
    final scene = multiple
        ? _t(
            'Para buscar el episodio, Eri envía las capturas a trace.moe.',
            'Scene lookup sends all frames to trace.moe to find the episode.',
          )
        : _t(
            'Para buscar el episodio, Eri envía la imagen a trace.moe.',
            'Scene lookup sends the image to trace.moe to find the episode.',
          );
    if (_onDevice && !_hasModel) {
      return _t(
        'Descarga Camie una vez para reconocer personajes sin conexión. $scene',
        'Download Camie once to identify characters offline. $scene',
      );
    }
    final character = _onDevice
        ? multiple
              ? _t(
                  'Eri analiza la captura ${_frame + 1} sin subirla.',
                  'Eri analyzes frame ${_frame + 1} offline.',
                )
              : _t(
                  'Eri reconoce al personaje sin subir la imagen.',
                  'Eri identifies characters without uploading the image.',
                )
        : multiple
        ? _t(
            'AnimeTrace recibe solo la captura ${_frame + 1}.',
            'AnimeTrace receives only frame ${_frame + 1}.',
          )
        : _t(
            'AnimeTrace recibe la imagen al identificar al personaje.',
            'Character lookup sends the image to AnimeTrace.',
          );
    return '$character $scene';
  }

  Widget _engineSelector(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (_local == null) {
      return Text(
        _t('Identifica sin clave', 'Identify without a key'),
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      );
    }
    final device = _t('En este equipo', 'On this device');
    return Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          _t('Personajes', 'Characters'),
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        PopupMenuButton<_CharacterOption>(
          key: const Key('scene-character-engine'),
          enabled: !_busy,
          tooltip: _t(
            'Elegir cómo identificar personajes',
            'Choose character recognition method',
          ),
          initialValue: _onDevice
              ? _CharacterOption.device
              : _CharacterOption.animeTrace,
          onSelected: _chooseEngine,
          itemBuilder: (context) => [
            PopupMenuItem(
              value: _CharacterOption.device,
              key: const Key('scene-engine-local'),
              child: Text(device),
            ),
            PopupMenuItem(
              value: _CharacterOption.animeTrace,
              key: const Key('scene-engine-animetrace'),
              child: Text(_t('AnimeTrace · en línea', 'AnimeTrace · online')),
            ),
            if (_hasModel) ...[
              const PopupMenuDivider(),
              PopupMenuItem(
                value: _CharacterOption.remove,
                key: const Key('scene-remove-model'),
                child: Text(
                  _t('Eliminar modelo · 200 MiB', 'Remove model · 200 MiB'),
                ),
              ),
            ],
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: colors.secondaryContainer,
            ),
            child: IconTheme(
              data: IconThemeData(size: 17, color: colors.onSecondaryContainer),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _onDevice ? Icons.computer_rounded : Icons.cloud_outlined,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _onDevice ? device : 'AnimeTrace',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.onSecondaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.expand_more_rounded),
                ],
              ),
            ),
          ),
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
            'Elige una escena nítida o un rostro en primer plano.',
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
              TextButton.icon(
                key: const Key('scene-crop'),
                onPressed: _busy ? null : _crop,
                icon: const Icon(Icons.crop, size: 18),
                label: Text(_t('Recortar', 'Crop')),
              ),
            if (_uncropped.containsKey(_frame))
              IconButton(
                key: const Key('scene-undo-crop'),
                tooltip: _t('Restaurar original', 'Restore original'),
                color: colors.primary,
                onPressed: _busy
                    ? null
                    : () => setState(() => _changeCrop(null)),
                icon: const Icon(Icons.undo_rounded, size: 19),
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
        _engineSelector(context),
        const SizedBox(height: 6),
        Text(
          _disclosure(),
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
            if (_onDevice && !_hasModel)
              FilledButton.icon(
                key: const Key('scene-download-model'),
                onPressed: _busy ? null : _installModel,
                icon: const Icon(Icons.download_rounded, size: 19),
                label: Text(
                  _t('Descargar modelo · 200 MiB', 'Download model · 200 MiB'),
                ),
              )
            else
              FilledButton.icon(
                key: const Key('scene-identify-character'),
                onPressed: _busy || !hasFrames ? null : _identifyCharacters,
                icon: const Icon(
                  Icons.face_retouching_natural_outlined,
                  size: 19,
                ),
                label: Text(_t('Identificar personaje', 'Identify character')),
              ),
            FilledButton.tonalIcon(
              key: const Key('scene-identify'),
              onPressed: _busy || !hasFrames ? null : _identify,
              icon: const Icon(Icons.movie_outlined, size: 19),
              label: Text(_t('Identificar escena', 'Identify scene')),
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
                        SizedBox(key: _anchor, height: 1),
                        if (_error != null) _errorPanel(context),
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
                        if (_frames.isNotEmpty) _sources(context),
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
