// Synthetic interoperability fixture for test_library_browser.mjs.
// Nothing from a real account is read, written or logged.
import 'dart:convert';
import 'dart:io';
import 'package:jiruhub/services/profiles/vault.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    final code = ProfileKey.generate();
    final profile = await ProfileKey.parse(code);
    final rows = <String, dynamic>{
      'profile': [
        0,
        ['Eri', 0],
      ],
      '["f","demo","/catalog/7"]': [
        1234,
        ['bangumi', 'Desde la app', null],
      ],
      '["h","demo","/catalog/7"]': [
        1235,
        ['bangumi', 'Desde la app', null, 0, 1, 'Episodio 2', '7', '10'],
      ],
      jsonEncode([
        'p',
        jsonEncode(['demo', '/catalog/7']),
        jsonEncode([0, 'Episodio 2', '/ep/2']),
      ]): [
        1236,
        [7, 10, false, null, null],
      ],
    };
    stdout.write(
      jsonEncode({
        'seed': code.substring(7),
        'sealed': await profile.seal(rows, 1),
      }),
    );
  } else {
    final payload = jsonDecode(await utf8.decoder.bind(stdin).join()) as Json;
    final profile = await ProfileKey.parse('ERI-P1.${payload['seed']}');
    final rows = await profile.open(
      payload['sealed'] as String,
      payload['revision'] as int,
    );
    if (rows.length != 5 ||
        !rows.keys.any((id) => id.contains('eri.anilist')) ||
        !rows.keys.any((id) => id.startsWith('["p"')) ||
        !rows.keys.any((id) => id.startsWith('["h"')) ||
        rows['["f","demo","/catalog/7"]']?[1]?[1] != 'Desde la app') {
      throw StateError('Missing records after browser save');
    }
  }
}
