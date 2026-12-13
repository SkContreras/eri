// Manual release check. Hash the exact works to verify them independently
// of a browser, resolver, local cache, or the community extension.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/services/open_animation.dart';

Future<void> main() async {
  for (final film in OpenAnimation.values) {
    final client = HttpClient()
      ..userAgent =
          'Sameeri/1.0 (https://github.com/SkContreras/eri; catalog verification)';
    try {
      final request = await client.getUrl(film.media);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != 200 ||
          response.contentLength > 80 * 1024 * 1024) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      var size = 0;
      final digest = await sha256
          .bind(
            response.timeout(const Duration(seconds: 20)).map((chunk) {
              size += chunk.length;
              if (size > 80 * 1024 * 1024) {
                throw const FormatException('Too large');
              }
              return chunk;
            }),
          )
          .first;
      stdout.writeln('${film.title} · $size bytes · SHA-256 $digest');
      if (size != film.bytes || digest.toString() != film.sha256) {
        throw const FormatException(
          'El original cambió. Revisar obra y licencia.',
        );
      }
    } catch (error) {
      stderr.writeln('${film.title} · $error');
      exitCode = 1;
    } finally {
      client.close(force: true);
    }
  }
}
