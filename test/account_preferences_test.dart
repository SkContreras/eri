import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/accounts/account_preferences.dart';
import 'package:jiruhub/services/community/extension_share.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Web links cannot prescribe scripts, files or unverified versions',
    () async {
      final repo = await ExtensionRepository.fromAssets();
      for (final entry in repo.entries) {
        final path = "${entry['package']}/${entry['sha256']}";
        final url = 'sameeri://extension/$path';
        expect(EriLink.parse(url)?.kind, EriDestination.catalog);
        expect(EriLink.parseChat(url), isNull);
        expect(EriLink.parse('$url?token=private'), isNull);
        final wire = await ExtensionShare.catalogWire(path);
        final share = await ExtensionShare.read(wire!);
        if (entry['nsfw'].toString() == 'true') {
          expect(share, isNull);
        } else {
          expect(share?.scriptDigest, entry['sha256']);
        }
      }
      expect(await ExtensionShare.catalogWire('unknown/${'a' * 64}'), isNull);
      expect(EriLink.parse('sameeri://extension/a..b/${'a' * 64}'), isNull);
      expect(
        EriLink.parse('sameeri://accounts/tmdb')?.kind,
        EriDestination.accounts,
      );
      expect(EriLink.parse('sameeri://accounts/tmdb?key=1'), isNull);
      expect(EriLink.parseChat('sameeri://accounts/anilist'), isNull);
    },
  );
  test('Only portable settings enter or leave a profile', () {
    final read = <String>{};
    expect(AccountFields.keys, hasLength(19));
    final data = AccountFields.settings((k) {
      read.add(k);
      return switch (k) {
        SettingKey.language => 'es',
        SettingKey.homeRotationSeconds => 888,
        SettingKey.autoTracking => false,
        _ => 'localpath',
      };
    });
    expect(data, {'Language': 'es', 'AutoTracking': false});
    expect(
      read.intersection({
        'downloadPath',
        SettingKey.proxy,
        SettingKey.aniListToken,
        SettingKey.tmdbKey,
        SettingKey.episodeProgress,
        SettingKey.enableNSFW,
      }),
      isEmpty,
    );
  });
  test(
    'Concurrent changes and service removal cannot resurrect an old session',
    () {
      final secret = <String, dynamic>{'key': 'abc.def.ghi', 'id': '42'};
      final base = {
        'Language': AccountFields.stamp('es'),
        'AutoTracking': AccountFields.stamp(true),
        'anilist': AccountFields.stamp(secret),
      };
      expect(base.toString(), isNot(contains('abc.def.ghi')));
      expect(
        AccountFields.edits(
          {'Language': 'en', 'AutoTracking': true, 'anilist': secret},
          {'Language': 'es', 'AutoTracking': false},
          base,
        ),
        {'Language': 'en'},
      );
      expect(
        AccountFields.edits({'anilist': null}, {'anilist': secret}, base),
        {'anilist': null},
      );
      expect(
        AccountFields.edits(
          {'Language': 'es', 'tmdb': null},
          {'Language': 'en'},
          {},
        ),
        isEmpty,
      );
      expect(AccountFields.edits({'anilist': secret}, {}, {}), {
        'anilist': secret,
      });
      expect(
        AccountFields.edits(
          {
            'anilist': {'key': 'a.b.c', 'id': '21'},
          },
          {},
          base,
        ),
        isEmpty,
      );
    },
  );
}
