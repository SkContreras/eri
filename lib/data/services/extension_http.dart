import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension_transport.dart';

/// One bridge call. All exit paths publish the final timing to the same row.
Future<String?> requestExtension({
  required Dio client,
  required Extension extension,
  required String url,
  required Map<String, dynamic> headers,
  required Map<String, dynamic> options,
  required Duration queueWait,
  required DiscoverCancellation? scope,
  bool? discovery,
  required void Function(ExtensionNetworkLog)? publish,
}) async {
  scope?.throwIfCancelled();
  final method = options['method'] as String? ?? 'get';
  final public = options['publicSource'] == true;
  final log = publish == null ? null : ExtensionNetworkLog(
    extension: extension,
    url: public ? Uri.tryParse(url)?.host ?? '' : url,
    method: method,
    queueUs: queueWait.inMicroseconds,
    requestHeaders: public ? null : headers,
  );
  if (log != null) publish!(log);
  final clock = log == null ? null : (Stopwatch()..start());
  final http = log == null ? null : Stopwatch();
  Timer? timer;
  void Function()? detach;
  try {
    if (public) {
      if (method.toLowerCase() != 'get' || options['data'] != null) {
        throw const SourcePageException('unsupported');
      }
      final page = await PublicSourcePage.read(
        url,
        referer: headers['Referer'] as String?,
        cancellation: scope,
      );
      log?.statusCode = HttpStatus.ok;
      return page;
    }

    final requested = options['timeoutMs'];
    final explicit = requested is int && requested > 0 ? requested : null;
    // Discover keeps its existing 12 s per-call cap inside the 15 s job.
    final ms = (discovery ?? (scope != null)) && (explicit == null || explicit > 12000)
        ? 12000
        : explicit;
    final limit = ms == null ? null : Duration(milliseconds: ms);
    final token = limit == null && scope == null ? null : CancelToken();
    if (token != null) detach = scope?.onCancel(token.cancel);
    if (token != null && limit != null) {
      timer = Timer(limit, () => token.cancel('Request timed out'));
    }
    final response = await client.request<String>(
      url,
      data: options['data'],
      cancelToken: token,
      queryParameters: Map<String, dynamic>.from(
        options['queryParameters'] as Map? ?? {},
      ),
      options: Options(
        headers: headers,
        method: method,
        extra: http == null ? null : {ExtensionTransport.timingKey: http},
        connectTimeout: explicit == null ? null : limit,
        receiveTimeout: limit ?? const Duration(seconds: 30),
        // Match Dio's default String decoder. The transport starts the HTTP
        // clock after cookie lookup. Stop it before decoding or saving cookies.
        responseDecoder: (bytes, _, _) {
          http?.stop();
          final decode = log == null ? null : (Stopwatch()..start());
          try {
            return utf8.decode(bytes, allowMalformed: true);
          } finally {
            log?.decodeUs = decode?.elapsedMicroseconds;
          }
        },
      ),
    );
    clock?.stop();
    if (log != null) {
      log.requestHeaders = response.requestOptions.headers;
      _recordResponse(log, response);
    }
    return response.data;
  } on DioException catch (error) {
    clock?.stop();
    http?.stop();
    if (log == null) rethrow;
    log.failure = error.type.name;
    log.url = error.requestOptions.uri.toString();
    log.requestHeaders = error.requestOptions.headers;
    _recordResponse(log, error.response);
    rethrow;
  } catch (error) {
    log?.failure = error is SourcePageException
        ? error.code
        : error.runtimeType.toString();
    rethrow;
  } finally {
    timer?.cancel();
    detach?.call();
    if (log != null) {
      if (!public) log.httpUs = http?.elapsedMicroseconds;
      log.durationUs = clock?.elapsedMicroseconds;
      publish!(log);
    }
  }
}

void _recordResponse(ExtensionNetworkLog log, Response<dynamic>? response) {
  log.responseBody = response?.data?.toString();
  log.responseHeaders = response?.headers.map.map(
    (key, values) => MapEntry(key, values.join(';')),
  );
  log.statusCode = response?.statusCode;
}
