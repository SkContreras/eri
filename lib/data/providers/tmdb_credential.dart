import 'package:dio/dio.dart';

/// Application credentials for TMDB's v3 endpoints.
class TmdbCredential {
  const TmdbCredential._(this._value, {required bool bearer}) : _bearer = bearer;

  static const baseUrl = 'https://api.themoviedb.org/3/';
  static final _apiKeyPattern = RegExp(r'^[0-9a-fA-F]{32}$');
  static final _tokenPattern = RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$');

  final String _value;
  final bool _bearer;

  static TmdbCredential? parse(Object? raw) {
    if (raw is! String) return null;
    final value = raw.trim();
    if (_apiKeyPattern.hasMatch(value)) {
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
  }) => client.get<T>(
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
