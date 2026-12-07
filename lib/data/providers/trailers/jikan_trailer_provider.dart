import 'package:dio/dio.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'trailer_provider.dart';

class JikanTrailerProvider implements TrailerProvider {
  JikanTrailerProvider({Dio? dio}) : _dio = dio ?? Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 4), receiveTimeout: const Duration(seconds: 5)));
  final Dio _dio;

  @override
  Future<TrailerAsset?> resolve(Map<dynamic, dynamic> media, {required bool recommendation}) async {
    bool allowed() => recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled;
    final id = media['idMal'];
    if (!allowed() || id is! int || id <= 0) return null;
    final token = media['cancelToken'] as CancelToken?;
    final response = await TrailerProviderBackoff.shared.request<Response<dynamic>>(PreviewDiagnosticProvider.jikan,
      () => _dio.get<dynamic>('https://api.jikan.moe/v4/anime/$id', cancelToken: token));
    if (!allowed() || token?.isCancelled == true) return null;
    final body = response.data;
    if (body is! Map<dynamic, dynamic> || body['data'] is! Map<dynamic, dynamic>) throw StateError('Invalid Jikan response');
    final row = body['data'] as Map<dynamic, dynamic>;
    if (row['mal_id'] != id) return null;
    final trailer = row['trailer'];
    return TrailerAsset.youtube(trailer is Map<dynamic, dynamic> && trailer['youtube_id'] is String
      ? trailer['youtube_id'] as String : null, provider: 'jikan');
  }
}
