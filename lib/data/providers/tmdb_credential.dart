import 'package:dio/dio.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';

/// Application credentials for TMDB's v3 endpoints.
class TmdbCredential {
  const TmdbCredential._(this._value, {required bool bearer}) : _bearer = bearer;

  static const managed = 'eri:tmdb';
  static const baseUrl = 'https://api.themoviedb.org/3/';
  static final _apiKeyPattern = RegExp(r'^[0-9a-fA-F]{32}$');
  static final _tokenPattern = RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$');

  final String _value;
  final bool _bearer;

  static TmdbCredential? parse(Object? raw) {
    if (raw is! String) return null;
    final value = raw.trim();
    if (value == managed || _apiKeyPattern.hasMatch(value)) {
      return TmdbCredential._(value, bearer: false);
    }
    if (_tokenPattern.hasMatch(value)) {
      return TmdbCredential._(value, bearer: true);
    }
    return null;
  }

  Future<Response<T>> get<T>(Dio client, String path, {
    Map<String, dynamic> query = const {},
    CancelToken? cancelToken,
  }) {
    if (_value == managed) {
      final endpoint = Uri.parse(partySite);
      if (endpoint.scheme != 'https' || endpoint.host.isEmpty ||
          endpoint.userInfo.isNotEmpty || endpoint.hasQuery || endpoint.hasFragment) {
        throw const FormatException('Invalid Eri service');
      }
      return client.postUri<T>(endpoint.resolve('/api/tmdb'),
        data: {'path':path, 'query':query},
        options: Options(followRedirects:false,contentType:Headers.jsonContentType),
        cancelToken:cancelToken);
    }
    return client.get<T>(
    path,
    queryParameters: {
      ...query,
      if (!_bearer) 'api_key': _value,
    },
    options: Options(
      followRedirects: false,
      headers: _bearer ? {'Authorization': 'Bearer $_value'} : null,
    ),
    cancelToken: cancelToken,
    );
  }
}
