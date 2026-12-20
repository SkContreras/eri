import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';

/// A visual lead can identify a character or franchise, never a numbered
/// episode. Do not turn the provider's ordering into a similarity percentage.
class CharacterMatch {
  const CharacterMatch({
    required this.work,
    required this.character,
    required this.uncertain,
  });
  final String work;
  final String character;
  final bool uncertain;
}

/// On-demand, isolated transport. Only an explicit character search can send
/// the selected, already normalized frame. No cookies, profile or disk cache.
class AnimeCharacterLookup {
  AnimeCharacterLookup({HttpClientAdapter? adapter}) {
    if (adapter != null) _client.httpClientAdapter = adapter;
  }

  final _client = Dio(
    BaseOptions(
      baseUrl: 'https://api.animetrace.com/v1/',
      connectTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 25),
      followRedirects: false,
      maxRedirects: 0,
      responseType: ResponseType.stream,
    ),
  );
  String? _model;
  DateTime? _modelAt;

  void close() => _client.close(force: true);

  static String? _text(Object? value) {
    if (value is! String || value.length > 180) return null;
    final text = value.trim();
    if (text.isEmpty ||
        text.contains(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'))) {
      return null;
    }
    return text;
  }

  static List<dynamic> _rows(Object? result) {
    if (result is! Map) throw const SceneLookupFailure('providerResponse');
    final code = int.tryParse(result['code'].toString());
    if (code != 0 && code != 200 && code != 17720) {
      throw SceneLookupFailure(switch (code) {
        17701 => 'imageSize',
        17703 || 17705 => 'invalidImage',
        17708 => 'tooManyFaces',
        429 || 17728 => 'quota',
        _ => 'providerUnavailable',
      });
    }
    final data = result['data'];
    if (data is! List) throw const SceneLookupFailure('providerResponse');
    return data;
  }

  static String selectModel(Object? result) {
    String? first;
    for (final row in _rows(result).whereType<Map<dynamic, dynamic>>()) {
      if (row['enabled'] != true) continue;
      final id = _text(row['id']);
      if (id == null || !RegExp(r'^[a-zA-Z0-9_.-]{1,100}$').hasMatch(id)) {
        continue;
      }
      if (row['default'] == true) return id;
      first ??= id;
    }
    if (first == null) throw const SceneLookupFailure('providerUnavailable');
    return first;
  }

  static List<CharacterMatch> parse(Object? result) {
    final hits = <(String, String), CharacterMatch>{};
    for (final face in _rows(
      result,
    ).take(12).whereType<Map<dynamic, dynamic>>()) {
      final candidates = face['character'];
      if (candidates is! List) continue;
      for (final (index, row) in candidates.take(3).indexed) {
        if (row is! Map) continue;
        final title = _text(row['work']);
        final name = _text(row['character']);
        if (title == null || name == null) continue;
        final key = (title.toLowerCase(), name.toLowerCase());
        final uncertain = index != 0 || face['not_confident'] != false;
        if (hits[key]?.uncertain == false) continue;
        hits[key] = CharacterMatch(
          work: title,
          character: name,
          uncertain: uncertain,
        );
      }
    }
    return List.unmodifiable(
      [
        ...hits.values.where((hit) => !hit.uncertain),
        ...hits.values.where((hit) => hit.uncertain),
      ].take(8),
    );
  }

  Future<Object?> _request(
    String path,
    CancelToken token, {
    FormData? data,
  }) async {
    checkSceneCancellation(token);
    final response = await _client.request<ResponseBody>(
      path,
      data: data,
      cancelToken: token,
      options: Options(method: data == null ? 'GET' : 'POST'),
    );
    final stream = response.data?.stream;
    if (stream == null) throw const SceneLookupFailure('providerResponse');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in stream.timeout(const Duration(seconds: 25))) {
      checkSceneCancellation(token);
      if (bytes.length + chunk.length > 512 * 1024) {
        throw const SceneLookupFailure('providerResponse');
      }
      bytes.add(chunk);
    }
    checkSceneCancellation(token);
    return jsonDecode(utf8.decode(bytes.takeBytes()));
  }

  Future<List<CharacterMatch>> search(Uint8List png, CancelToken token) async {
    checkSceneCancellation(token);
    if (png.isEmpty || png.length > sceneUploadLimit) {
      throw const SceneLookupFailure('imageSize');
    }
    try {
      // The published model list changes. Cache the name only, never input.
      if (_model == null ||
          DateTime.now().difference(_modelAt!) > const Duration(minutes: 30)) {
        _model = selectModel(await _request('model/list', token));
        _modelAt = DateTime.now();
      }
      checkSceneCancellation(token);
      final data = FormData.fromMap({
        'model': _model,
        'is_multi': '1',
        'ai_detect': '0',
        'file': MultipartFile.fromBytes(
          png,
          filename: 'frame.png',
          contentType: DioMediaType('image', 'png'),
        ),
      });
      return parse(await _request('search', token, data: data));
    } on SceneLookupFailure catch (failure) {
      if (failure.code == 'providerUnavailable') _model = null;
      rethrow;
    } on DioException catch (error) {
      checkSceneCancellation(token);
      throw SceneLookupFailure(switch (error.response?.statusCode) {
        429 => 'quota',
        413 => 'imageSize',
        400 || 415 => 'invalidImage',
        null => 'network',
        _ => 'providerUnavailable',
      });
    } on TimeoutException {
      checkSceneCancellation(token);
      throw const SceneLookupFailure('timeout');
    } catch (_) {
      checkSceneCancellation(token);
      throw const SceneLookupFailure('providerResponse');
    }
  }
}
