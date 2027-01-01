import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'reader_library.dart';

/// Only this native runtime can supply filesystem paths. It never runs JS.
final class OfflineReader extends ExtensionService {
  OfflineReader(this.chapters) {
    extension = Extension(
      package: 'eri.offline',
      author: 'Eri',
      version: '1',
      lang: '',
      license: '',
      type: chapters.first.novel ? ExtensionType.fikushon : ExtensionType.manga,
      webSite: '',
      name: 'Lecturas',
    );
  }
  final List<ShelfChapter> chapters;
  List<ExtensionEpisode> get playlist => [
    for (final c in chapters)
      ExtensionEpisode(name: c.name, url: c.id, episodeNumber: c.number),
  ];
  @override
  Future<Object> watch(String url) =>
      chapters.firstWhere((c) => c.id == url).read();
}
