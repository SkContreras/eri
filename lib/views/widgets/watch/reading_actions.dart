import 'package:flutter/material.dart';
import 'package:jiruhub/services/reader/reader_library.dart';
import 'package:jiruhub/controllers/watch/reader_controller.dart';
import 'package:jiruhub/services/reader/reading_tracker.dart';

class ReadingActions extends StatefulWidget {
  const ReadingActions(this.reader, {super.key});
  final ReaderController<Object?> reader;
  @override
  State<ReadingActions> createState() => _ReadingActionsState();
}

class _ReadingActionsState extends State<ReadingActions> {
  final id = TextEditingController(),
      chapter = TextEditingController(),
      token = TextEditingController();
  ReadingService service = ReadingService.aniList;
  ChapterTransfer? transfer;
  double? fraction;
  bool busy = false;
  String? message;
  @override
  void initState() {
    super.initState();
    final reader = widget.reader;
    id.text = reader.anilistID;
    chapter.text =
        chapterNumber(reader.playList[reader.index.value])?.toString() ?? '';
  }

  @override
  void dispose() {
    transfer?.cancel();
    id.dispose();
    chapter.dispose();
    token.dispose();
    super.dispose();
  }

  Future<void> run(bool download) async {
    setState(() {
      transfer = download ? ChapterTransfer() : null;
      fraction = null;
      busy = true;
      message = null;
    });
    try {
      if (download) {
        await widget.reader.downloadChapter(transfer!, (n, total) {
          if (mounted) setState(() => fraction = n / total);
        });
        message = 'Guardado en Mi biblioteca → Lecturas.';
      } else {
        final tracker = ReadingTracker();
        try {
          final n = await tracker.sync(
            service,
            int.tryParse(id.text.trim()) ?? 0,
            int.tryParse(chapter.text.trim()) ?? 0,
            token: token.text,
          );
          message = '${service.label} · Hasta el capítulo $n';
        } finally {
          tracker.close();
        }
      }
    } on FormatException catch (e) {
      message = e.message;
    } catch (_) {
      message = transfer?.cancelled == true
          ? 'Descarga cancelada.'
          : download
          ? 'No se completó la descarga. Revisa la fuente y el espacio disponible.'
          : 'No se pudo sincronizar. Comprueba el ID, la conexión y la sesión.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('Lectura'),
      content: SizedBox(
        width: 390,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.reader.offline) ...[
                FilledButton.icon(
                  onPressed: busy ? null : () => run(true),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Descargar este capítulo'),
                ),
                const Divider(height: 30),
              ],
              Text(
                'Actualizar mi lista',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              DropdownButton<ReadingService>(
                isExpanded: true,
                value: service,
                items: [
                  for (final s in ReadingService.values)
                    DropdownMenuItem(value: s, child: Text(s.label)),
                ],
                onChanged: busy
                    ? null
                    : (s) => setState(() {
                        service = s!;
                        token.clear();
                        message = null;
                        id.text = s == ReadingService.aniList
                            ? widget.reader.anilistID
                            : '';
                      }),
              ),
              TextField(
                controller: id,
                enabled: !busy,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'ID de la obra en ${service.label}',
                ),
              ),
              TextField(
                controller: chapter,
                enabled: !busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Último capítulo completado',
                ),
              ),
              if (service != ReadingService.aniList) ...[
                TextField(
                  controller: token,
                  enabled: !busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Token OAuth de acceso',
                  ),
                ),
                const Text(
                  'La obra debe estar en tu lista. El token solo se usa en esta ventana.',
                ),
              ],
              const SizedBox(height: 12),
              const Text(
                'Solo se enviarán el ID y el progreso. Si ya avanzaste más, se conserva tu progreso en la cuenta.',
              ),
              OutlinedButton(
                onPressed: busy ? null : () => run(false),
                child: const Text('Sincronizar progreso'),
              ),
              if (busy) LinearProgressIndicator(value: fraction),
              if (busy && transfer != null)
                TextButton(
                  onPressed: transfer!.cancel,
                  child: const Text('Cancelar descarga'),
                ),
              if (message != null) Text(message!),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cerrar'),
        ),
      ],
    ),
  );
}
