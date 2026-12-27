import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discovery_identity_key.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';

void main() {
  String original(String url) =>
      discoveryIdentityPrefix + jsonEncode(['source', url]);
  final room = 255 - utf8.encode(original('')).length;
  String key(String url) =>
      HomeAnimeIdentityStore.key((package: 'source', url: url));

  test('existing identity keys through 255 UTF-8 bytes stay readable', () {
    for (final url in ['/anime/a', 'é', 'x' * room, 'x' * (room - 4) + '🍎']) {
      expect(key(url), original(url));
    }
  });

  test(
    'overflow uses bytes, including JSON escapes, and retains the purge prefix',
    () {
      for (final url in [
        'x' * (room + 1),
        'é' * room,
        'x' * (room - 1) + '"',
        '🍎' * 170,
        'x' * (room + 38),
      ]) {
        final id = key(url);
        expect(id, startsWith('${discoveryIdentityPrefix}sha256.'));
        expect(utf8.encode(id).length, lessThanOrEqualTo(255));
        expect(id, discoveryIdentityKey('source', url));
        expect(id, isNot(key('${url}b')));
        expect(id, isNot(discoveryIdentityKey('other', url)));
      }
    },
  );

  test(
    'long URLs and later profile settings survive Hive close and reopen',
    () async {
      final dir = await Directory.systemTemp.createTemp('sameeri-identity-');
      addTearDown(() async {
        await Hive.close();
        await dir.delete(recursive: true);
      });
      final urls = ['x' * (room + 38), 'x' * room, '🍎' * 129, 'y' * 1024];
      expect(utf8.encode(original(urls.first)).length, 293);
      for (var round = 0; round < 2; round++) {
        final box = await Hive.openBox<dynamic>(
          'settings',
          path: dir.path,
          crashRecovery: false,
        );
        if (round == 0) {
          for (var i = 0; i < urls.length; i++) {
            await box.put(key(urls[i]), {
              'id': i + 1,
              'aliases': ['test'],
            });
          }
          await box.put('DatabaseVersion', 2);
        }
        expect(box.length, urls.length + 1);
        for (var i = 0; i < urls.length; i++) {
          expect(box.get(discoveryIdentityKey('source', urls[i]))['id'], i + 1);
        }
        expect(box.get('DatabaseVersion'), 2);
        await box.close();
      }
    },
  );
}
