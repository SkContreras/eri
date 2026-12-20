import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;
import 'anime_scene_lookup.dart';

enum SceneSource {
  yandex('Yandex Visual Search', 'https://yandex.com/images/'),
  sauce('SauceNAO', 'https://saucenao.com/'),
  iqdb('IQDB', 'https://iqdb.org/');

  const SceneSource(this.label, this.website);
  final String label;
  final String website;
}

class SceneSourceHit {
  const SceneSourceHit(
    this.page,
    this.title, {
    this.author,
    this.image,
    this.similarity,
    this.suggestedTitle,
  });
  final Uri page;
  final String title;
  final String? author;
  final Uri? image;
  final double? similarity;

  /// A query the user can edit. This is never a verified series or episode ID.
  final String? suggestedTitle;
}

/// Reverse search results are attribution leads, never episode IDs. Only
/// explicit user actions can open an external page or send a frame.
class AnimeSceneSources {
  AnimeSceneSources({HttpClientAdapter? adapter}) {
    if (adapter != null) _client.httpClientAdapter = adapter;
  }
  final _client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 35),
      followRedirects: false,
      maxRedirects: 0,
      responseType: ResponseType.stream,
    ),
  );

  void close() => _client.close(force: true);

  static Uri? _link(Object? value) {
    if (value is! String ||
        value.length > 2048 ||
        value.contains(RegExp(r'[\x00-\x20\\]'))) {
      return null;
    }
    final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        !RegExp(r'^[a-z0-9.-]+\.[a-z]{2,}$').hasMatch(uri.host) ||
        uri.host.endsWith('.local') ||
        uri.host.endsWith('.localhost')) {
      return null;
    }
    return uri;
  }

  static String? _text(Object? value) {
    if (value is! String) return null;
    final clean = value
        .replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e]'), ' ')
        .trim();
    return clean.isEmpty ? null : String.fromCharCodes(clean.runes.take(180));
  }

  static double? _percent(Object? value) {
    final n = double.tryParse('$value');
    return n != null && n >= 0 && n <= 100 ? n : null;
  }

  // IQDB often exposes a flat list rather than separate series tags. Some
  // character tags include their work in parentheses. Only suggest that text
  // when the same work also appears as an independent tag.
  static String? _seriesTag(String tags) {
    final tokens = tags.split(RegExp(r'\s+')).take(180).toSet();
    final pattern = RegExp(r'_\(([^()]{2,120})\)$');
    final matches = <String>{};
    for (final tag in tokens) {
      final hint = pattern.firstMatch(tag)?.group(1);
      if (hint != null && tokens.contains(hint)) matches.add(hint);
    }
    return matches.length == 1
        ? _text(matches.single.replaceAll('_', ' '))
        : null;
  }

  static List<SceneSourceHit> parse(SceneSource engine, String response) {
    final hits = <Uri, SceneSourceHit>{};
    void add(SceneSourceHit hit) => hits.putIfAbsent(hit.page, () => hit);

    if (engine == SceneSource.iqdb) {
      final document = html.parse(response);
      final tables = document.querySelectorAll(
        '#pages table, .img-match-detail',
      );
      final pattern = RegExp(r'(\d{1,3}(?:\.\d+)?)\s*%');
      var recognized = false;
      for (final table in tables) {
        final score = _percent(pattern.firstMatch(table.text)?.group(1));
        if (score == null) continue;
        final page = _link(
          table.attributes['href'] ??
              table.querySelector('a[href]')?.attributes['href'],
        );
        if (page == null || page.host == 'iqdb.org') continue;
        recognized = true;
        final attributes = table.querySelector('img')?.attributes;
        final raw = attributes?['title'] ?? attributes?['alt'] ?? '';
        if (RegExp(
          r'\brating:\s*(?:e(?:xplicit)?|q(?:uestionable)?|sensitive)\b',
          caseSensitive: false,
        ).hasMatch(raw)) {
          continue;
        }
        final tags = raw.replaceFirst(
          RegExp(r'^.*?\btags:\s*', caseSensitive: false),
          '',
        );
        final series =
            _text(table.querySelector('.tag-series')?.text) ?? _seriesTag(tags);
        final title =
            series ??
            _text(table.querySelector('.tag-character')?.text) ??
            _text(tags.replaceAll('_', ' ')) ??
            page.host;
        add(
          SceneSourceHit(
            page,
            title,
            similarity: score,
            suggestedTitle: series,
            author: _text(table.querySelector('.tag-creator')?.text),
          ),
        );
        if (hits.length >= 8) break;
      }
      if (!recognized &&
          !RegExp(
            r'no (relevant )?matches?',
            caseSensitive: false,
          ).hasMatch(document.body?.text ?? '')) {
        throw const SceneLookupFailure('browser');
      }
    } else {
      final body = jsonDecode(response);
      if (body is! Map<String, dynamic>) {
        throw const SceneLookupFailure('providerResponse');
      }
      if (engine == SceneSource.yandex) {
        final images = body['images'];
        if (images is! List<dynamic>) {
          throw const SceneLookupFailure('providerResponse');
        }
        for (final entry in images.whereType<Map<String, dynamic>>()) {
          final image = _link(entry['url']);
          final page = _link(entry['pageUrl']) ?? image;
          if (page == null) continue;
          final title = _text(entry['pageTitle']);
          add(
            SceneSourceHit(
              page,
              title ?? page.host,
              image: image,
              suggestedTitle: title,
            ),
          );
          if (hits.length >= 8) break;
        }
      } else {
        final header = body['header'];
        final results = body['results'];
        if (header is Map<String, dynamic> &&
            (int.tryParse("${header['status']}") ?? 0) < 0) {
          final limited = RegExp(
            r'limit|quota',
            caseSensitive: false,
          ).hasMatch(header['message'].toString());
          throw SceneLookupFailure(limited ? 'quota' : 'access');
        }
        if (results is! List<dynamic>) {
          throw const SceneLookupFailure('providerResponse');
        }
        for (final result in results.whereType<Map<String, dynamic>>()) {
          final info = result['header'], data = result['data'];
          if (info is! Map<String, dynamic> ||
              data is! Map<String, dynamic> ||
              (int.tryParse("${info['hidden']}") ?? 0) != 0) {
            continue;
          }
          final links = data['ext_urls'];
          final page =
              (links is List<dynamic>
                  ? links.map(_link).whereType<Uri>().firstOrNull
                  : null) ??
              _link(data['source']) ??
              _link(data['author_url']);
          if (page == null) continue;
          final artist = data['creator'];
          final series =
              _text(data['material']) ??
              (_link(data['source']) == null ? _text(data['source']) : null);
          add(
            SceneSourceHit(
              page,
              _text(data['title']) ?? series ?? page.host,
              suggestedTitle: series ?? _text(data['title']),
              author:
                  _text(data['member_name']) ??
                  _text(data['author_name']) ??
                  _text(data['twitter_user_handle']) ??
                  _text(
                    artist is List<dynamic>
                        ? artist.whereType<String>().join(', ')
                        : artist,
                  ),
              similarity: _percent(info['similarity']),
            ),
          );
          if (hits.length >= 8) break;
        }
      }
    }
    return hits.values.toList(growable: false);
  }

  Future<List<SceneSourceHit>> search(
    SceneSource engine,
    Uint8List png,
    CancelToken token, {
    String apiKey = '',
    String folder = '',
  }) async {
    checkSceneCancellation(token);
    if (png.isEmpty || png.length > sceneUploadLimit) {
      throw const SceneLookupFailure('imageSize');
    }
    final secret = apiKey.trim();
    if (engine != SceneSource.iqdb &&
        (secret.isEmpty ||
            secret.contains(RegExp(r'\s')) ||
            (engine == SceneSource.yandex && folder.trim().isEmpty))) {
      throw const SceneLookupFailure('access');
    }
    final yandex = engine == SceneSource.yandex;
    if (yandex && png.length > 3 * 1024 * 1024) {
      throw const SceneLookupFailure('imageSize');
    }
    final endpoint = switch (engine) {
      SceneSource.yandex =>
        'https://searchapi.api.cloud.yandex.net/v2/image/search_by_image',
      SceneSource.sauce => 'https://saucenao.com/search.php',
      SceneSource.iqdb => 'https://iqdb.org/',
    };
    final Object payload = yandex
        ? {
            'folderId': folder.trim(),
            'data': base64Encode(png),
            'familyMode': 'FAMILY_MODE_STRICT',
          }
        : FormData.fromMap({
            'file': MultipartFile.fromBytes(
              png,
              filename: 'frame.png',
              contentType: DioMediaType('image', 'png'),
            ),
            if (engine == SceneSource.sauce) ...{
              'api_key': secret,
              'output_type': '2',
              'db': '999',
              'numres': '8',
              'hide': '3',
            },
          });
    try {
      final response = await _client.post<ResponseBody>(
        endpoint,
        data: payload,
        cancelToken: token,
        options: Options(
          headers: yandex
              ? {HttpHeaders.authorizationHeader: 'Api-Key $secret'}
              : null,
          responseType: ResponseType.stream,
        ),
      );
      final bytes = BytesBuilder(copy: false);
      final stream = response.data?.stream;
      if (stream == null) throw const SceneLookupFailure('providerResponse');
      await for (final chunk in stream.timeout(const Duration(seconds: 35))) {
        checkSceneCancellation(token);
        if (bytes.length + chunk.length > 2 * 1024 * 1024) {
          throw const SceneLookupFailure('providerResponse');
        }
        bytes.add(chunk);
      }
      checkSceneCancellation(token);
      return parse(
        engine,
        utf8.decode(bytes.takeBytes(), allowMalformed: true),
      );
    } on SceneLookupFailure {
      rethrow;
    } on DioException catch (e) {
      checkSceneCancellation(token);
      throw SceneLookupFailure(switch (e.response?.statusCode) {
        429 => 'quota',
        401 || 403 when engine != SceneSource.iqdb => 'access',
        413 => 'imageSize',
        _ => 'browser',
      });
    } catch (_) {
      checkSceneCancellation(token);
      throw const SceneLookupFailure('browser');
    }
  }
}
