import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/models/extension.dart';

enum ReadingService {
  aniList('AniList'),
  mal('MyAnimeList'),
  kitsu('Kitsu');

  const ReadingService(this.label);
  final String label;
}

int? chapterNumber(ExtensionEpisode ep) {
  if (ep.episodeNumber != null) return ep.episodeNumber;
  final match = RegExp(
    r'^(?:(?:cap[ií]tulo|chapter|cap\.?|ch\.?)\s*)?(\d+)$',
    caseSensitive: false,
  ).firstMatch(ep.name.trim());
  return match == null ? null : int.tryParse(match[1]!);
}

/// Only send the explicit provider ID and completed chapter. Never forward
/// script URLs, source headers or local filenames to tracking services.
class ReadingTracker {
  ReadingTracker([Dio? client])
    : _client =
          client ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 15),
            ),
          );
  final Dio _client;
  void close() => _client.close(force: true);

  Future<int> sync(
    ReadingService service,
    int id,
    int chapter, {
    String token = '',
  }) async {
    if (id <= 0 || chapter <= 0 || id > 2147483647 || chapter > 2147483647) {
      throw const FormatException('Revisa el ID y el capítulo.');
    }
    if (service == ReadingService.aniList) {
      final session = AniListProvider.anilistToken;
      if (session.isEmpty) {
        throw const FormatException('Conecta AniList en Ajustes.');
      }
      final media = await AniListProvider.getMediaList('$id');
      if (media == null ||
          media['type'] != 'MANGA' ||
          session != AniListProvider.anilistToken) {
        throw const FormatException('Comprueba tu sesión y el ID de manga.');
      }
      final entry = media['mediaListEntry'] as Map?;
      final old = entry?['progress'] as int? ?? 0;
      if (old >= chapter) return old;
      final status = entry == null ? 'status:CURRENT,' : '';
      final res = await AniListProvider.postRequest(
        queryString:
            'mutation { SaveMediaListEntry(mediaId:$id,${status}progress:$chapter){progress} }',
        accessToken: session,
      );
      if (res?['data']?['SaveMediaListEntry']?['progress'] != chapter) {
        throw StateError('AniList');
      }
      AniListProvider.collectionChanges.value++;
      return chapter;
    }
    if (token.trim().isEmpty) {
      throw const FormatException('Falta el token de acceso.');
    }
    Options auth(String type) => Options(
      contentType: type,
      followRedirects: false,
      headers: {'Authorization': 'Bearer ${token.trim()}'},
    );
    if (service == ReadingService.mal) {
      final url = 'https://api.myanimelist.net/v2/manga/$id';
      final response = await _client.get<Map<String, dynamic>>(
        url,
        queryParameters: {'fields': 'my_list_status'},
        options: auth(Headers.jsonContentType),
      );
      final entry = response.data?['my_list_status'];
      if (entry == null) {
        throw const FormatException(
          'Añade la obra a tu lista de MyAnimeList primero.',
        );
      }
      final old = entry['num_chapters_read'] as int;
      if (old >= chapter) return old;
      final saved = await _client.put<Map<String, dynamic>>(
        '$url/my_list_status',
        data: {'num_chapters_read': chapter},
        options: auth(Headers.formUrlEncodedContentType),
      );
      if (saved.data?['num_chapters_read'] != chapter) {
        throw StateError('MyAnimeList');
      }
      return chapter;
    }
    Future<Map<String, dynamic>> graphql(
      String query,
      Map<String, Object> variables,
    ) async {
      final response = await _client.post<Map<String, dynamic>>(
        'https://kitsu.app/api/graphql',
        options: auth(Headers.jsonContentType),
        data: {'query': query, 'variables': variables},
      );
      if (response.data?['errors'] != null) throw StateError('Kitsu');
      return response.data!['data'] as Map<String, dynamic>;
    }

    final current = await graphql(
      r'query($id: ID!){findMangaById(id:$id){myLibraryEntry{id progress}}}',
      {'id': '$id'},
    );
    final entry = current['findMangaById']?['myLibraryEntry'];
    if (entry == null) {
      throw const FormatException('Añade la obra a tu lista de Kitsu primero.');
    }
    final old = entry['progress'] as int;
    if (old >= chapter) return old;
    final saved = await graphql(
      r'mutation($id: ID!, $n:Int!){libraryEntry{update(input:{id:$id,progress:$n}){libraryEntry{progress} errors{message}}}}',
      {'id': entry['id'] as String, 'n': chapter},
    );
    if (saved['libraryEntry']?['update']?['libraryEntry']?['progress'] !=
        chapter) {
      throw StateError('Kitsu');
    }
    return chapter;
  }
}
