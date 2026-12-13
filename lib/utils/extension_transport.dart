import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

const defaultConnectTimeout = Duration(seconds: 9);
const connectionIdleTimeout = Duration(seconds: 60);

/// Use the process HttpOverrides (including flutter_socks_proxy). Dio normally
/// resets the client's idle timeout to 3 seconds unless given a factory.
class ExtensionTransport extends IOHttpClientAdapter {
  ExtensionTransport({Duration idleTimeout = connectionIdleTimeout})
    : super(createHttpClient: () => HttpClient()..idleTimeout = idleTimeout);

  static const timingKey = 'eri.httpClock';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final clock = options.extra[timingKey];
    if (clock is Stopwatch) clock.start();
    return super.fetch(options, requestStream, cancelFuture);
  }
}

/// HEAD uses the same connection pool as searches without going through
/// application interceptors that would attach or persist session cookies.
Future<void> warmOrigin(
  HttpClientAdapter pool,
  Uri origin,
  CancelToken token,
) async {
  final client = Dio()..httpClientAdapter = pool;
  const limit = Duration(seconds: 3);
  await client.headUri<void>(
    origin,
    cancelToken: token,
    options: Options(
      connectTimeout: limit,
      receiveTimeout: limit,
      followRedirects: false,
      validateStatus: (_) => true,
    ),
  );
  // The shared pool belongs to MiruRequest, so do not close it here.
}
