import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_sources.dart';
import 'package:jiruhub/services/external_browser_service.dart';

sealed class SceneAction {}

enum SceneImport implements SceneAction { clipboard, file }

final class SceneTitle implements SceneAction {
  const SceneTitle(this.query);
  final String query;
}

class AnimeSceneSourcesDialog extends StatefulWidget {
  const AnimeSceneSourcesDialog({
    super.key,
    required this.source,
    required this.frames,
    required this.spanish,
    this.lookup,
    this.initialFrame = 0,
  });

  final SceneSource source;
  final List<Uint8List> frames;
  final bool spanish;
  final int initialFrame;
  final AnimeSceneSources? lookup;

  @override
  State<AnimeSceneSourcesDialog> createState() =>
      _AnimeSceneSourcesDialogState();
}

class _AnimeSceneSourcesDialogState extends State<AnimeSceneSourcesDialog> {
  static const _channel = MethodChannel('sameeri/anime_scene_clipboard');
  static const _viewer = MethodChannel('sameeri/scene_search_web');
  AnimeSceneSources? _localLookup;
  final _key = TextEditingController();
  final _folder = TextEditingController();
  late int _index = widget.initialFrame;
  final _title = TextEditingController();
  final _results = GlobalKey();
  bool _opening = false;
  CancelToken? _query;
  List<SceneSourceHit>? _hits;
  String? _error;
  bool _sentToBrowser = false;

  SceneSource get _source => widget.source;
  bool get _desktop => Platform.isLinux || Platform.isWindows;
  bool get _busy => _query != null || _opening;
  String _t(String es, String en) => widget.spanish ? es : en;

  @override
  void dispose() {
    _query?.cancel();
    _localLookup?.close();
    _key.dispose();
    _folder.dispose();
    _title.dispose();
    super.dispose();
  }

  String _failure(String code) => switch (code) {
    'quota' => _t(
      'Límite de búsquedas alcanzado. Inténtalo más tarde.',
      'Search limit reached. Try again later.',
    ),
    'access' => _t(
      'Revisa la clave y los datos de acceso del servicio.',
      'Check your API key and access settings.',
    ),
    'imageSize' => _t(
      'Prueba con una captura más pequeña.',
      'Try a smaller frame.',
    ),
    'clipboard' => _t(
      'No se pudo copiar la captura. Puedes guardar el PNG.',
      'Could not copy this frame. You can save the PNG instead.',
    ),
    'save' => _t('No se pudo guardar el archivo.', 'Could not save the file.'),
    'link' => _t('No se pudo abrir el enlace.', 'Could not open this link.'),
    'title' => _t('Escribe un título válido.', 'Enter a valid title.'),
    'viewer' => _t(
      'No se pudo abrir el visor. Prueba IQDB o la búsqueda por personaje.',
      'Could not open the viewer. Try IQDB or a character search.',
    ),
    _ => _t(
      'El servicio no respondió. Prueba otra búsqueda o inténtalo más tarde.',
      'The service did not respond. Try another search or retry later.',
    ),
  };

  void _returnTitle(String value) {
    final title = value.trim();
    if (title.isEmpty ||
        title.runes.length > 180 ||
        title.contains(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'))) {
      setState(() => _error = 'title');
      return;
    }
    Navigator.pop(context, SceneTitle(title));
  }

  Future<void> _embedded() async {
    if (_busy) return;
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final title = await _viewer.invokeMethod<String>('open', {
        'source': _source.name,
        'frame': widget.frames[_index],
        'spanish': widget.spanish,
      });
      if (mounted &&
          title != null &&
          (ModalRoute.isCurrentOf(context) ?? true)) {
        _returnTitle(title);
      }
    } on PlatformException {
      if (mounted) setState(() => _error = 'viewer');
    } on MissingPluginException {
      if (mounted) setState(() => _error = 'viewer');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _showResults() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _results.currentContext;
      if (mounted && target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 200),
        );
      }
    });
  }

  Future<void> _search() async {
    if (_busy) return;
    final request = CancelToken();
    setState(() {
      _query = request;
      _title.clear();
      _hits = null;
      _error = null;
    });
    try {
      final engine = widget.lookup ?? (_localLookup ??= AnimeSceneSources());
      final hits = await engine.search(
        _source,
        widget.frames[_index],
        request,
        apiKey: _key.text,
        folder: _folder.text,
      );
      if (mounted && !request.isCancelled) {
        setState(() {
          _hits = hits;
          _title.text = hits.firstOrNull?.suggestedTitle ?? '';
        });
      }
    } catch (e) {
      if (mounted && !request.isCancelled) {
        setState(() => _error = e is SceneLookupFailure ? e.code : 'browser');
      }
    } finally {
      if (mounted && identical(request, _query)) {
        setState(() => _query = null);
        _showResults();
      }
    }
  }

  Future<void> _open(Uri uri, {bool copy = false}) async {
    if (_busy) return;
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      if (copy) {
        await _channel.invokeMethod<void>('copyFrame', widget.frames[_index]);
        if (!mounted) return;
      }
      if (!await ExternalBrowserService.open(uri)) {
        if (mounted) setState(() => _error = 'link');
      } else if (mounted) {
        setState(() => _sentToBrowser = true);
      }
    } catch (_) {
      if (mounted) setState(() => _error = copy ? 'clipboard' : 'link');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final path = await FilePicker.platform.saveFile(
        fileName: 'sameeri-${_index + 1}.png',
        type: FileType.custom,
        allowedExtensions: const ['png'],
      );
      if (!mounted || path == null) return;
      if (!path.toLowerCase().endsWith('.png')) {
        setState(() => _error = 'save');
        return;
      }
      await File(path).writeAsBytes(widget.frames[_index]);
    } catch (_) {
      if (mounted) setState(() => _error = 'save');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _direct() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_source != SceneSource.iqdb) ...[
        Text(
          _t(
            'La clave solo se usa en esta ventana. El proveedor puede aplicar cuotas o cargos.',
            'The key is used only in this dialog. Provider quotas or charges may apply.',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _key,
          enabled: !_busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: _t('Clave API', 'API key')),
        ),
        if (_source == SceneSource.yandex)
          TextField(
            controller: _folder,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: _t(
                'ID de carpeta de Yandex Cloud',
                'Yandex Cloud folder ID',
              ),
            ),
          ),
      ],
      const SizedBox(height: 10),
      Text(
        _t(
          'Solo se enviará la captura seleccionada a ${_source.label}.',
          'Only the selected frame will be sent to ${_source.label}.',
        ),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        key: const Key('scene-source-submit'),
        onPressed: _busy ? null : _search,
        icon: const Icon(Icons.image_search_rounded, size: 20),
        label: Text(
          _t('Buscar con ${_source.label}', 'Search with ${_source.label}'),
        ),
      ),
    ],
  );

  Widget _hit(SceneSourceHit hit) {
    final theme = Theme.of(context);
    final author = hit.author;
    final score = hit.similarity;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hit.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
          if (author != null) Text(_t('Artista · $author', 'Artist · $author')),
          Text(
            [
              hit.page.host,
              if (score != null) '${score.toStringAsFixed(1)}%',
            ].join(' · '),
            style: theme.textTheme.bodySmall,
          ),
          Wrap(
            children: [
              if (hit.suggestedTitle != null)
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () {
                          _title.text = hit.suggestedTitle!;
                          _showResults();
                        },
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: Text(_t('Usar título', 'Use title')),
                ),
              TextButton.icon(
                onPressed: _busy ? null : () => _open(hit.page),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: Text(_t('Fuente externa', 'External source')),
              ),
              if (hit.image != null && hit.image != hit.page)
                TextButton(
                  onPressed: _busy ? null : () => _open(hit.image!),
                  child: Text(_t('Imagen externa', 'External image')),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iqdb = _source == SceneSource.iqdb;
    final website = Uri.parse(_source.website);
    return AlertDialog(
      scrollable: true,
      title: Text(_source.label),
      content: SizedBox(
        width: 490,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(switch (_source) {
              SceneSource.yandex => _t(
                'Busca escenas parecidas y el nombre de la serie.',
                'Find similar scenes and the name of the show.',
              ),
              SceneSource.sauce => _t(
                'Busca al artista y la publicación original de una ilustración o fanart.',
                'Look for the artist and original post of an illustration or fan art.',
              ),
              SceneSource.iqdb => _t(
                'Busca ilustraciones, personajes y fondos similares en varios sitios de anime.',
                'Look for artwork, characters and similar wallpapers across anime sites.',
              ),
            }),
            const SizedBox(height: 14),
            Row(
              children: [
                for (final (index, frame) in widget.frames.indexed)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Semantics(
                        selected: index == _index,
                        label: _t('Captura ${index + 1}', 'Frame ${index + 1}'),
                        child: InkWell(
                          key: ValueKey('source-frame-$index'),
                          onTap: _busy
                              ? null
                              : () => setState(() {
                                  _index = index;
                                  _title.clear();
                                  _hits = null;
                                  _error = null;
                                  _sentToBrowser = false;
                                }),
                          child: Container(
                            height: widget.frames.length > 1 ? 86 : 138,
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: index == _index
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.outlineVariant,
                                width: 2,
                              ),
                            ),
                            padding: const EdgeInsets.all(3),
                            child: Image.memory(frame, fit: BoxFit.contain),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (iqdb) _direct(),
            if (Platform.isLinux) ...[
              if (iqdb) const SizedBox(height: 8),
              if (!iqdb)
                FilledButton.icon(
                  key: const Key('scene-source-embedded'),
                  onPressed: _busy ? null : _embedded,
                  icon: const Icon(Icons.travel_explore_rounded, size: 19),
                  label: Text(
                    _t('Abrir en Eri sin clave', 'Open in Eri without a key'),
                  ),
                )
              else
                TextButton.icon(
                  key: const Key('scene-source-embedded'),
                  onPressed: _busy ? null : _embedded,
                  icon: const Icon(Icons.web, size: 18),
                  label: Text(_t('Usar el visor de Eri', 'Use the Eri viewer')),
                ),
              const SizedBox(height: 6),
              Text(
                _t(
                  'Pulsa «Adjuntar captura» para compartir la imagen con la web. Marca el título y pulsa «Usar selección» para buscarlo en Eri.',
                  'Press Attach frame to share the image with the site. Highlight a title and press Use selection to look it up in Eri.',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ] else if (!iqdb)
              Text(
                _t(
                  'Este buscador requiere un navegador externo o una clave propia en este dispositivo. Para buscar dentro de Eri sin clave, usa IQDB o Identificar personaje.',
                  'This provider needs an external browser or your API key on this device. Use IQDB or Identify character to search in Eri without a key.',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(_t('Más opciones', 'More options')),
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (_desktop)
                      TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _open(website, copy: true),
                        icon: const Icon(Icons.copy, size: 17),
                        label: Text(
                          _t(
                            'Copiar y abrir en navegador externo',
                            'Copy and open in external browser',
                          ),
                        ),
                      ),
                    TextButton.icon(
                      onPressed: _busy ? null : () => _open(website),
                      icon: const Icon(Icons.open_in_new, size: 17),
                      label: Text(
                        _t(
                          'Abrir en navegador externo',
                          'Open in external browser',
                        ),
                      ),
                    ),
                    if (_desktop)
                      TextButton(
                        onPressed: _busy ? null : _save,
                        child: Text(_t('Guardar PNG', 'Save PNG')),
                      ),
                  ],
                ),
                if (!iqdb)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      _t('API propia (opcional)', 'Your own API (optional)'),
                    ),
                    children: [_direct()],
                  ),
              ],
            ),
            SizedBox(key: _results, height: 4),
            if (_query != null) ...[
              const LinearProgressIndicator(),
              TextButton(
                onPressed: () {
                  _query?.cancel();
                  setState(() => _query = null);
                },
                child: Text(_t('Cancelar búsqueda', 'Cancel search')),
              ),
            ],
            if (_error != null)
              Text(
                _failure(_error!),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            if (_hits case final hits?) ...[
              Text(
                hits.isEmpty
                    ? _t(
                        'Sin coincidencias en este servicio.',
                        'No matches from this service.',
                      )
                    : _t('Posibles fuentes', 'Possible sources'),
                style: theme.textTheme.titleSmall,
              ),
              if (hits.isNotEmpty) ...[
                const SizedBox(height: 10),
                TextField(
                  key: const Key('scene-source-title'),
                  controller: _title,
                  enabled: !_busy,
                  maxLength: 180,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _returnTitle,
                  decoration: InputDecoration(
                    labelText: _t('Título del anime', 'Anime title'),
                    hintText: _t(
                      'Escribe o corrige el título',
                      'Enter or edit the title',
                    ),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  key: const Key('scene-source-catalog'),
                  onPressed: _busy ? null : () => _returnTitle(_title.text),
                  icon: const Icon(Icons.search),
                  label: Text(_t('Buscar en Eri', 'Search in Eri')),
                ),
                for (final hit in hits) _hit(hit),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_t('Cerrar', 'Close')),
        ),
        if (_sentToBrowser && !_busy)
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              _desktop ? SceneImport.clipboard : SceneImport.file,
            ),
            child: Text(
              _desktop
                  ? _t('Usar imagen copiada', 'Use copied image')
                  : _t('Elegir nueva imagen', 'Choose new image'),
            ),
          ),
      ],
    );
  }
}
