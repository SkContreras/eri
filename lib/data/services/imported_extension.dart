import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:quickjs_engine/extensions/xhr.dart' show xhrJsCode;

import 'episode_playback_options.dart';
import 'extension_javascript_runtime.dart';
import 'public_source_page.dart';

/// One pool per imported runtime. Never install the app-wide cookie manager
/// or the JS plugin's separate, unrestricted HTTP client.
class ImportedExtension {
  final client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 9),
      receiveTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 15),
      maxRedirects: 3,
    ),
  )..httpClientAdapter = _PublicAdapter();

  void close() => client.close(force: true);

  static bool web(String address) {
    if (address.length > 8192 || !EpisodePlaybackOptions.web(address)) {
      return false;
    }
    final uri = Uri.parse(address);
    return PublicSourcePage.validUri(uri) &&
        uri.host.contains('.') &&
        !uri.host.endsWith('.lan') &&
        !uri.host.endsWith('.home');
  }

  static void validateSource(Extension extension) {
    if (!web(extension.webSite)) {
      throw const FormatException('Expected a public site');
    }
    // A package identity cannot silently opt into fetching a remote icon or update.
    extension.icon = null;
    extension.url = null;
  }

  static bool playable(ExtensionBangumiWatch item) =>
      web(item.url) ||
      (item.type == ExtensionWatchBangumiType.mp4 &&
          EpisodePlaybackOptions.alternateMp4(item.url));

  static void validatePlayback(ExtensionBangumiWatch watch) {
    for (final item in [watch, ...watch.downloadAlternatives]) {
      final headers = item.headers ?? const <String, String>{};
      // Some readers return an unavailable primary with playable alternatives.
      if (!(identical(item, watch) ? playable(item) : web(item.url)) &&
          !(item.url.startsWith('error://') &&
              EpisodePlaybackOptions.delivery(item) ==
                  EpisodeDelivery.alternatives)) {
        throw const SourcePageException('blocked');
      }
      if (headers.entries.any((e) => _invalidHeader(e.key, e.value)) ||
          (item.subtitles?.any((track) => !web(track.url)) ?? false) ||
          (item.audioTrack != null &&
              item.audioTrack!.isNotEmpty &&
              !web(item.audioTrack!)) ||
          EpisodePlaybackOptions.serverMap(
            headers['X-Servers'],
          ).values.any((url) => !web(url)) ||
          EpisodePlaybackOptions.streams(item).any((url) => !web(url))) {
        throw const SourcePageException('blocked');
      }
    }
  }

  // Use the same checked adapter for this.request(), fetch and XHR. Responses
  // cross the promise bridge as data, never as interpolated JavaScript.
  Future<void> enableFetch(ExtensionJavascriptRuntime runtime) async {
    runtime.onMessage('publicXhr', (args) async {
      final response = await client.request<String>(
        args[1] as String,
        data: args[3],
        options: Options(
          method: args[0] as String,
          responseType: ResponseType.plain,
          headers: Map<String, dynamic>.from(args[2] as Map),
          validateStatus: (_) => true,
        ),
      );
      return jsonEncode([
        {
          'statusCode': response.statusCode,
          'statusText': response.statusMessage ?? '',
          'responseHeaders': [
            for (final entry in response.headers.map.entries)
              if (entry.key.toLowerCase() != 'set-cookie')
                [entry.key, entry.value.join(', ')],
          ],
        },
        response.data ?? '',
      ]);
    });
    final polyfill = await rootBundle.loadString(
      'packages/quickjs_engine/assets/js/fetch.js',
    );
    final result = runtime.evaluate('''
      function XMLHttpRequestExtension_send_native(method,url,headers,body,callback) {
        const args = JSON.stringify([method,url,Object.fromEntries(headers),body]);
        sendMessage("publicXhr", args).then(JSON.parse).then(
          ([info,text]) => callback(info,text,null),
          () => callback({statusCode:0,statusText:""}, "", "Request failed")
        );
      }
      $xhrJsCode
      $polyfill
    ''');
    if (result.isError) throw StateError(result.stringResult);
  }
}

bool _invalidHeader(String key, String value) =>
    !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(key) ||
    const {
      'host',
      'content-length',
      'transfer-encoding',
      'connection',
      'proxy-authorization',
      'upgrade',
    }.contains(key.toLowerCase()) ||
    RegExp(r'[\x00\r\n]').hasMatch(value);

class _PublicAdapter extends IOHttpClientAdapter {
  _PublicAdapter() : super(createHttpClient: PublicSourcePage.extensionClient);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (!ImportedExtension.web(options.uri.toString()) ||
        !const {'GET', 'POST', 'HEAD'}.contains(options.method.toUpperCase()) ||
        options.headers.entries.any(
          (e) =>
              // Dio calculates this value for a serialized POST body.
              !(requestStream != null &&
                  e.key.toLowerCase() == 'content-length') &&
              _invalidHeader(e.key, e.value.toString()),
        )) {
      throw const SourcePageException('blocked');
    }
    final response = await super.fetch(options, requestStream, cancelFuture);
    response.stream = _bounded(response.stream);
    return response;
  }

  Stream<Uint8List> _bounded(Stream<Uint8List> source) async* {
    var size = 0;
    await for (final bytes in source) {
      size += bytes.length;
      if (size > PublicSourcePage.maxBytes) {
        throw const SourcePageException('size');
      }
      yield bytes;
    }
  }
}
