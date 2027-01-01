import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html;
import 'package:jiruhub/data/services/imported_extension.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:koni_archive_core/io.dart';

import 'package:koni_rar/koni_rar.dart';
import 'package:koni_zip/koni_zip.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

const _mb = 1024 * 1024;
const _maxBook = 512 * _mb;
const _maxPage = 24 * _mb;
const _maxPages = 3000;
String readerId(List<Object> parts) =>
    sha256.convert(utf8.encode(jsonEncode(parts))).toString();

int pageOrder(String a, String b) {
  final parts = RegExp(r'\d+|\D+');
  final x = parts.allMatches(a.toLowerCase()).iterator,
      y = parts.allMatches(b.toLowerCase()).iterator;
  while (x.moveNext()) {
    if (!y.moveNext()) return 1;
    final l = x.current[0]!, r = y.current[0]!;
    final n = int.tryParse(l), m = int.tryParse(r);
    final diff = n != null && m != null ? n.compareTo(m) : l.compareTo(r);
    if (diff != 0) return diff;
  }
  return y.moveNext() ? -1 : a.compareTo(b);
}

class ShelfChapter {
  final Directory folder;
  final String title, name, series;
  final int pages;
  final int? number;
  ShelfChapter(
    this.folder,
    this.title,
    this.name,
    this.series,
    this.pages,
    this.number,
  );
  String get id => p.basename(folder.path);
  bool get novel => pages == 0;
  File get folderPage => File(p.join(folder.path, '0.page'));
  File get bookmark => File(p.join(folder.path, 'position'));
  Future<int> position() async => await bookmark.exists()
      ? int.tryParse(await bookmark.readAsString()) ?? 0
      : 0;
  Future<Object> read() async {
    if (novel) {
      return ExtensionFikushonWatch.fromJson(
        jsonDecode(await File(p.join(folder.path, 'novel.json')).readAsString())
            as Map<String, dynamic>,
      );
    }
    return ExtensionMangaWatch(
      urls: [for (var i = 0; i < pages; i++) p.join(folder.path, '$i.page')],
    );
  }
}

class ChapterTransfer {
  bool cancelled = false;
  HttpClient? _client;
  void cancel() {
    cancelled = true;
    _client?.close(force: true);
  }

  void check() {
    if (cancelled) throw const FormatException('Descarga cancelada.');
  }
}

class ReaderLibrary {
  final Directory root;
  ReaderLibrary(this.root, {this.readPage});
  final Stream<List<int>> Function(String)? readPage;
  factory ReaderLibrary.profile() => ReaderLibrary(
    Directory(p.join(JiruHubDirectory.getDirectory, 'reading')),
  );
  Future<List<ShelfChapter>> list() async {
    final items = <ShelfChapter>[];
    if (!await root.exists()) return items;
    await for (final dir in root.list(followLinks: false)) {
      if (dir is! Directory ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(p.basename(dir.path))) {
        continue;
      }
      try {
        final data = jsonDecode(
          await File(p.join(dir.path, 'book.json')).readAsString(),
        );
        final pages = data['pages'] as int;
        if (pages < 0 || pages > _maxPages) continue;
        items.add(
          ShelfChapter(
            dir,
            data['title'] as String,
            data['name'] as String,
            data['series'] as String,
            pages,
            data['number'] as int?,
          ),
        );
      } catch (_) {
        continue;
      }
    }
    return items..sort((a, b) {
      final order = pageOrder(a.title, b.title);
      if (order != 0) return order;
      if (a.number != null && b.number != null) {
        return a.number!.compareTo(b.number!);
      }
      return pageOrder(a.name, b.name);
    });
  }

  Future<void> _publish(
    String id,
    String series,
    String title,
    String name,
    int? number,
    Future<int> Function(Directory) build,
  ) async {
    await root.create(recursive: true);
    final dest = p.join(root.path, id);
    if (await Directory(dest).exists()) {
      throw const FormatException('Ya está en Lecturas.');
    }
    final temp = await root.createTemp('.import-');
    try {
      final pages = await build(temp);
      await File(p.join(temp.path, 'book.json')).writeAsString(
        jsonEncode({
          'series': series,
          'title': title,
          'name': name,
          'number': number,
          'pages': pages,
        }),
      );
      await temp.rename(dest);
    } finally {
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  }

  Future<void> importBook(String path) => Isolate.run(() => _import(path));
  Future<void> _import(String path) async {
    final file = File(path);
    if (await file.length() > _maxBook) {
      throw const FormatException('El archivo supera 512 MiB.');
    }
    final id = (await sha256.bind(file.openRead()).first).toString();
    final ext = p.extension(path).toLowerCase();
    final title = p.basenameWithoutExtension(path);
    await _publish(id, id, title, ext.substring(1).toUpperCase(), null, (
      dir,
    ) async {
      if (ext == '.txt') {
        if (await file.length() > 8 * _mb) {
          throw const FormatException('Texto demasiado grande');
        }
        return _text(
          dir,
          ExtensionFikushonWatch(
            title: title,
            content: await file.readAsLines(),
          ),
        );
      }
      final source = await FileByteSource.open(path);
      try {
        final ArchiveFormat format = const ['.rar', '.cbr'].contains(ext)
            ? const RarFormat()
            : const ZipFormat();
        if (!await format.matches(source)) {
          throw const FormatException('Formato incorrecto');
        }
        final book = await format.openReader(
          source,
          const ArchiveReadOptions(
            maxEntrySize: _maxPage,
            maxContainerDecodeSize: _maxBook,
            maxEntryCount: 6000,
            verifyChecksums: true,
          ),
        );
        try {
          final entries = book.entries.where(
            (e) =>
                e.isFile &&
                !e.pathEscapedRoot &&
                !e.path.startsWith('__MACOSX/'),
          );
          if (ext == '.epub') {
            return await _epub(dir, title, book, {
              for (final e in entries) e.path: e,
            });
          }
          final pages =
              entries
                  .where(
                    (e) => RegExp(
                      r'\.(png|jpe?g|webp|gif|bmp)$',
                      caseSensitive: false,
                    ).hasMatch(e.path),
                  )
                  .toList()
                ..sort((a, b) => pageOrder(a.path, b.path));
          return await _pages(
            dir,
            pages
                .map(
                  (e) =>
                      () => book.openRead(e),
                )
                .toList(),
          );
        } finally {
          await book.close();
        }
      } finally {
        await source.close();
      }
    });
  }

  Future<void> download({
    required String series,
    required String chapter,
    required String title,
    required String name,
    required int? number,
    required Object? data,
    ChapterTransfer? transfer,
    void Function(int, int)? progress,
  }) async {
    await _publish(readerId([series, chapter]), series, title, name, number, (
      dir,
    ) async {
      transfer?.check();
      if (data is ExtensionFikushonWatch) return _text(dir, data);
      if (data is! ExtensionMangaWatch) {
        throw const FormatException(
          'La fuente no permite descargar este capítulo.',
        );
      }
      final client = PublicSourcePage.extensionClient();
      transfer?._client = client;
      try {
        return await _pages(
          dir,
          [
            for (final url in data.urls)
              () => _fetch(client, url, data.headers),
          ],
          transfer: transfer,
          progress: progress,
        );
      } finally {
        transfer?._client = null;
        client.close(force: true);
      }
    });
  }

  Stream<List<int>> _fetch(
    HttpClient client,
    String url,
    Map<String, String>? headers,
  ) async* {
    if (!ImportedExtension.web(url)) {
      throw const FormatException('Página no pública');
    }
    final reader = readPage;
    if (reader != null) {
      yield* reader(url);
      return;
    }
    const timeout = Duration(seconds: 20);
    final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
    PublicCoverRequest.headers(
      url,
      headers,
    )?.forEach((k, v) => request.headers.set(k, v));
    final response = await request.close().timeout(timeout);
    if (response.statusCode != 200) {
      throw const FormatException('No se pudo descargar una página');
    }
    yield* response.timeout(timeout);
  }

  Future<int> _pages(
    Directory dir,
    List<Stream<List<int>> Function()> pages, {
    ChapterTransfer? transfer,
    void Function(int, int)? progress,
  }) async {
    if (pages.isEmpty || pages.length > _maxPages) {
      throw const FormatException('Se requieren entre 1 y 3000 páginas.');
    }
    var total = 0;
    for (var i = 0; i < pages.length; i++) {
      transfer?.check();
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in pages[i]()) {
        total += chunk.length;
        if (total > _maxBook || bytes.length + chunk.length > _maxPage) {
          throw const FormatException('Se superó el límite de lectura.');
        }
        bytes.add(chunk);
      }
      final b = bytes.takeBytes();
      if (b.length < 12 ||
          !(b[0] == 255 && b[1] == 216 && b[2] == 255 ||
              b[0] == 137 &&
                  ascii.decode(b.sublist(1, 4), allowInvalid: true) == 'PNG' ||
              String.fromCharCodes(b.take(3)) == 'GIF' ||
              b[0] == 66 && b[1] == 77 ||
              String.fromCharCodes(b.sublist(8, 12)) == 'WEBP')) {
        throw const FormatException('Página de imagen inválida.');
      }
      await File(p.join(dir.path, '$i.page')).writeAsBytes(b);
      transfer?.check();
      progress?.call(i + 1, pages.length);
      transfer?.check();
    }
    return pages.length;
  }

  Future<int> _text(Directory dir, ExtensionFikushonWatch novel) async {
    final lines = novel.content
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (lines.isEmpty || lines.length > 100000) {
      throw const FormatException('Texto vacío o demasiado largo');
    }
    final data = jsonEncode({...novel.toJson(), 'content': lines});
    if (data.length > 8 * _mb) {
      throw const FormatException('Texto demasiado largo');
    }
    await File(p.join(dir.path, 'novel.json')).writeAsString(data);
    return 0;
  }

  Future<int> _epub(
    Directory dir,
    String title,
    ArchiveReader archive,
    Map<String, ArchiveEntry> entries,
  ) async {
    var remaining = 16 * _mb;
    Future<String> read(String key) async {
      final entry = entries[key];
      if (entry == null) throw const FormatException('EPUB incompleto');
      final data = BytesBuilder(copy: false);
      await for (final chunk in archive.openRead(entry)) {
        remaining -= chunk.length;
        if (remaining < 0) throw const FormatException('EPUB demasiado grande');
        data.add(chunk);
      }
      return utf8.decode(data.takeBytes());
    }

    Future<Iterable<XmlElement>> xml(String path) async {
      final text = await read(path);
      if (text.contains('<!ENTITY')) {
        throw const FormatException('Entidad XML no admitida');
      }
      return XmlDocument.parse(text).descendants.whereType<XmlElement>();
    }

    final opf = (await xml(
      'META-INF/container.xml',
    )).firstWhere((e) => e.name.local == 'rootfile').getAttribute('full-path')!;
    final nodes = await xml(opf);
    final paths = {
      for (final node in nodes.where((n) => n.name.local == 'item'))
        node.getAttribute('id'): node.getAttribute('href'),
    };
    final lines = <String>[];
    for (final ref in nodes.where((n) => n.name.local == 'itemref')) {
      final href = paths[ref.getAttribute('idref')];
      if (href == null) continue;
      final key = p.posix.normalize(
        p.posix.join(
          p.posix.dirname(opf),
          Uri.decodeComponent(href.split('#').first),
        ),
      );
      final doc = html.parse(await read(key));
      for (final e in doc.querySelectorAll('script,style,nav')) {
        e.remove();
      }
      final blocks = doc.querySelectorAll('h1,h2,h3,h4,h5,h6,p,pre');
      if (blocks.isEmpty) {
        lines.add(doc.body?.text ?? '');
      } else {
        lines.addAll(blocks.map((e) => e.text));
      }
    }
    return _text(dir, ExtensionFikushonWatch(title: title, content: lines));
  }
}
