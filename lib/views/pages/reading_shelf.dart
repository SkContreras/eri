import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/reader/offline_reader.dart';
import 'package:jiruhub/services/reader/reader_library.dart';
import 'watch/reader/comic/comic_reader.dart';
import 'watch/reader/novel/novel_reader.dart';

class ReadingShelfButton extends StatelessWidget {
  const ReadingShelfButton({super.key, this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext context) {
    void open() => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const ReadingShelf()));
    return compact
        ? IconButton(
            onPressed: open,
            tooltip: 'Lecturas',
            icon: const Icon(Icons.menu_book_rounded),
          )
        : OutlinedButton.icon(
            onPressed: open,
            icon: const Icon(Icons.menu_book_rounded),
            label: const Text('Lecturas'),
          );
  }
}

class ReadingShelf extends StatefulWidget {
  const ReadingShelf({super.key});
  @override
  State<ReadingShelf> createState() => _ReadingShelfState();
}

class _ReadingShelfState extends State<ReadingShelf> {
  final library = ReaderLibrary.profile();
  late Future<List<ShelfChapter>> entries = library.list();
  bool busy = false;
  String? error;
  Future<void> pickBook() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.any);
      if (result == null) return;
      final path = result.files.single.path;
      if (path == null ||
          !RegExp(
            r'\.(cbz|zip|rar|cbr|txt|epub)$',
            caseSensitive: false,
          ).hasMatch(path)) {
        throw const FormatException('Elige un CBZ, CBR, ZIP, RAR, TXT o EPUB.');
      }
      await library.importBook(path);
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error =
          'No se pudo importar. Comprueba que el archivo esté completo y sin contraseña.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          entries = library.list();
        });
      }
    }
  }

  Future<void> open(ShelfChapter item, List<ShelfChapter> all) async {
    final group = all
        .where((c) => c.series == item.series && c.novel == item.novel)
        .toList();
    final runtime = OfflineReader(group);
    final index = group.indexOf(item);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: item.novel
              ? NovelReader(
                  title: item.title,
                  playList: runtime.playlist,
                  detailUrl: item.series,
                  playerIndex: index,
                  episodeGroupId: 0,
                  runtime: runtime,
                  anilistID: '',
                )
              : ComicReader(
                  title: item.title,
                  playList: runtime.playlist,
                  detailUrl: item.series,
                  playerIndex: index,
                  episodeGroupId: 0,
                  runtime: runtime,
                  anilistID: '',
                ),
        ),
      ),
    );
    if (mounted) {
      setState(() {
        entries = library.list();
      });
    }
  }

  Future<void> remove(ShelfChapter item) async {
    if (await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('¿Eliminar la copia local?'),
            content: Text(
              '${item.title} · ${item.name}\nSe perderá su posición de lectura. El archivo original se conserva.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Eliminar'),
              ),
            ],
          ),
        ) !=
        true) {
      return;
    }
    try {
      await item.folder.delete(recursive: true);
    } catch (_) {
      error = 'No se pudo eliminar la copia.';
    }
    if (mounted) {
      setState(() {
        entries = library.list();
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Lecturas'),
      actions: [
        TextButton.icon(
          onPressed: busy ? null : pickBook,
          icon: const Icon(Icons.add),
          label: const Text('Importar'),
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 850),
          child: Column(
            children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              Expanded(
                child: FutureBuilder<List<ShelfChapter>>(
                  future: entries,
                  builder: (ctx, snap) {
                    if (snap.hasError) {
                      return const Center(
                        child: Text('No se pudo abrir la biblioteca.'),
                      );
                    }
                    final data = snap.data;
                    if (data == null) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (data.isEmpty) {
                      return const Center(
                        child: Padding(
                          padding: EdgeInsets.all(28),
                          child: Text(
                            'Importa un CBZ, CBR, ZIP, RAR, EPUB o TXT.\nAquí también encontrarás los capítulos que descargues desde el lector.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      );
                    }
                    return ListView.builder(
                      itemCount: data.length,
                      itemBuilder: (ctx, i) {
                        final item = data[i];
                        return ListTile(
                          leading: item.novel
                              ? const Icon(Icons.article_outlined)
                              : Image.file(
                                  item.folderPage,
                                  width: 42,
                                  height: 56,
                                  fit: BoxFit.cover,
                                  cacheWidth: 100,
                                  errorBuilder: (_, __, ___) =>
                                      const Icon(Icons.broken_image_outlined),
                                ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: FutureBuilder<int>(
                            future: item.position(),
                            builder: (_, pos) {
                              final page = pos.data ?? 0;
                              return Text(
                                '${item.name} · ${item.novel ? (page > 1 ? "Párrafo ${page - 1}" : "Texto") : "Página ${page + 1} de ${item.pages}"}',
                              );
                            },
                          ),
                          onTap: () => open(item, data),
                          trailing: IconButton(
                            tooltip: 'Eliminar copia',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => remove(item),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
