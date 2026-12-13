import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:jiruhub/store/library.dart';
import 'package:jiruhub/store/media_files.dart';

extension StoreText on BuildContext {
  String words(String es, String en) =>
      Localizations.localeOf(this).languageCode == 'es' ? es : en;
}

String timestamp(int seconds) {
  final hours = seconds ~/ 3600;
  final minutes = seconds ~/ 60 % 60;
  final rest = (seconds % 60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$rest'
      : '$minutes:$rest';
}

Future<bool> confirmRemoval(BuildContext context, {LibraryVideo? item}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          item == null
              ? context.words('¿Vaciar la biblioteca?', 'Clear your library?')
              : context.words(
                  '¿Quitar «${item.title}»?',
                  'Remove “${item.title}”?',
                ),
        ),
        content: Text(
          item == null
              ? context.words(
                  'Se borrarán las entradas, los favoritos, el progreso y las copias de Caminandes. Tus archivos originales se conservarán.',
                  'This removes entries, favorites, progress and downloaded Caminandes copies. Your original files will be kept.',
                )
              : item.film == null
              ? context.words(
                  'El archivo seguirá en tu equipo.',
                  'Your file will stay on this device.',
                )
              : context.words(
                  'Se eliminará también la copia descargada.',
                  'The downloaded copy will also be deleted.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.words('Cancelar', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.words('Quitar', 'Remove')),
          ),
        ],
      ),
    ) ??
    false;

Future<void> showPrivacy(BuildContext context) {
  final policy = rootBundle.loadString(
    context.words('assets/privacy.es.txt', 'assets/privacy.en.txt'),
  );
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        context.words('Privacidad y licencias', 'Privacy and licenses'),
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: FutureBuilder<String>(
            future: policy,
            builder: (context, snapshot) => SelectableText(
              snapshot.data ??
                  (snapshot.hasError
                      ? context.words(
                          'No se pudo abrir el aviso.',
                          'Could not open the notice.',
                        )
                      : '…'),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => showLicensePage(
            context: context,
            applicationName: 'Eri',
            applicationVersion: const String.fromEnvironment(
              'ERI_MSIX_VERSION',
            ),
            applicationLegalese:
                'Eri · AGPL-3.0 · SkContreras / Sameeri / JiruHub',
          ),
          child: Text(context.words('Licencias', 'Licenses')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.words('Cerrar', 'Close')),
        ),
      ],
    ),
  );
}

OpenAnimation? matchSource(String value) {
  final raw = value.trim();
  if (raw.isEmpty || raw.length > 512 || raw.contains('\\')) return null;
  try {
    final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    return uri == null ? null : OpenAnimation.recognize(uri);
  } on FormatException {
    return null;
  }
}

class FilmCredit extends StatelessWidget {
  const FilmCredit(this.film, {super.key});
  final OpenAnimation film;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Caminandes · ${film.title}',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 6),
      SelectableText(
        '${film.credits}\n${film.license} · ${context.words('Original sin cambios', 'Unmodified original')}\n'
        '${film.licenseUrl}\n${film.page}',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.55),
      ),
    ],
  );
}

/// Only a recognized, compiled film can reach the download method. Editing
/// the text never makes a network request, even for an allowed work.
class SourceDialog extends StatefulWidget {
  const SourceDialog({
    super.key,
    required this.files,
    required this.library,
    this.initial,
  });
  final StoreFiles files;
  final StoreLibrary library;
  final OpenAnimation? initial;

  @override
  State<SourceDialog> createState() => _SourceDialogState();
}

class _SourceDialogState extends State<SourceDialog> {
  late final _address = TextEditingController(text: widget.initial?.page);
  int? _received;
  bool _failed = false, _cancelled = false, _saving = false;

  @override
  void dispose() {
    if (_received != null && !_saving) unawaited(widget.files.cancel());
    _address.dispose();
    super.dispose();
  }

  void _cancel() {
    if (_saving || _cancelled) return;
    if (_received == null) {
      Navigator.pop(context);
    } else {
      setState(() => _cancelled = true);
      unawaited(widget.files.cancel());
    }
  }

  Future<void> _submit(OpenAnimation film) async {
    if (_received != null) return;
    setState(() {
      _received = 0;
      _failed = false;
    });
    try {
      await widget.files.download(film, (bytes) {
        if (mounted && !_cancelled && bytes - _received! >= 256 * 1024) {
          setState(() => _received = bytes);
        }
      });
      if (!mounted || _cancelled) return;
      setState(() => _saving = true);
      final item = LibraryVideo.open(film);
      await widget.library.add([item]);
      if (mounted) Navigator.pop(context, item.id);
    } catch (_) {
      if (mounted && !_cancelled) {
        setState(() {
          _failed = true;
          _saving = false;
          _received = null;
        });
      }
    } finally {
      if (mounted && _cancelled) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
    child: Focus(autofocus: true, child: _dialog(context)),
  );

  Widget _dialog(BuildContext context) {
    final film = matchSource(_address.text);
    final busy = _received != null;
    final invalid = film == null && _address.text.trim().isNotEmpty;
    return PopScope(
      canPop: !busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: AlertDialog(
        scrollable: true,
        title: Text(context.words('Agregar fuente', 'Add source')),
        content: SizedBox(
          width: 530,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.words(
                  'Elige un corto de Caminandes o pega el enlace de su ficha en Wikimedia Commons. Solo se admiten estas tres obras con licencia abierta.',
                  'Pick a Caminandes short or paste its Wikimedia Commons file link. Only these three openly licensed works are supported.',
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final choice in OpenAnimation.values)
                    ChoiceChip(
                      label: Text(choice.title),
                      selected: choice == film,
                      onSelected: busy
                          ? null
                          : (_) => setState(() {
                              _address.text = choice.page;
                              _failed = false;
                            }),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('store-source-url'),
                controller: _address,
                autofocus: widget.initial == null,
                enabled: !busy,
                autocorrect: false,
                keyboardType: TextInputType.url,
                onChanged: (_) => setState(() => _failed = false),
                decoration: InputDecoration(
                  labelText: context.words('Enlace de la obra', 'Work URL'),
                  hintText: 'https://commons.wikimedia.org/…',
                  errorText: invalid
                      ? context.words(
                          'Enlace no reconocido. Elige un corto de la lista.',
                          'Unknown link. Choose one of the listed shorts.',
                        )
                      : null,
                  errorMaxLines: 3,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (film != null) ...[
                const SizedBox(height: 16),
                FilmCredit(film),
                const SizedBox(height: 12),
                Text(
                  context.words(
                    'Al descargar, Wikimedia recibirá tu dirección IP y la petición del archivo. La copia se guardará en este equipo.',
                    'When you download, Wikimedia receives your IP address and the file request. A copy will be saved on this device.',
                  ),
                ),
                if (busy) ...[
                  const SizedBox(height: 14),
                  LinearProgressIndicator(
                    value: _received! / film.bytes,
                    semanticsLabel: context.words('Descargando', 'Downloading'),
                  ),
                ],
              ],
              if (_failed) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.words(
                      'No se pudo verificar o guardar el corto. Revisa la conexión y el espacio libre.',
                      'Could not verify or save the short. Check your connection and available storage.',
                    ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving || _cancelled ? null : _cancel,
            child: Text(context.words('Cancelar', 'Cancel')),
          ),
          FilledButton.icon(
            key: const Key('store-download'),
            icon: const Icon(Icons.download_rounded, size: 19),
            onPressed: film == null || busy ? null : () => _submit(film),
            label: Text(
              busy
                  ? context.words('Guardando…', 'Saving…')
                  : context.words('Descargar y agregar', 'Download and add') +
                        (film == null
                            ? ''
                            : ' · ${(film.bytes / 1000000).ceil()} MB'),
            ),
          ),
        ],
      ),
    );
  }
}
