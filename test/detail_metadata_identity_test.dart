import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/detail_metadata_identity.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/models/extension.dart';

import 'discover_identity_test.dart' show anime, source;

void main() {
  test('a locally corroborated Home ID can resolve a fresh source alias', () {
    final detail = ExtensionDetail(title: 'Estrella');
    expect(
      DetailMetadataIdentity.homeId({
        'id': 42,
        'aliases': ['Hoshi', 'Estrella'],
      }, detail),
      42,
    );
    expect(
      DetailMetadataIdentity.homeId({
        'id': 42,
        'aliases': ['Unrelated'],
      }, detail),
      isNull,
    );
  });

  test(
    'Home identity cannot replace a different manual or verified season',
    () {
      final saved = {
        'id': 42,
        'aliases': ['Hoshi'],
      };
      final detail = ExtensionDetail(title: 'Hoshi');
      expect(
        DetailMetadataIdentity.homeId(saved, detail, linkedId: 43),
        isNull,
      );
      expect(
        DetailMetadataIdentity.homeId(saved, detail, verifiedId: 43),
        isNull,
      );
      expect(DetailMetadataIdentity.homeId(saved, detail, linkedId: 42), 42);
      expect(
        DetailMetadataIdentity.homeId({
          'id': -1,
          'aliases': ['Hoshi'],
        }, detail),
        isNull,
      );
    },
  );

  test(
    'Home transient hints are revalidated against fresh source and release',
    () {
      final item = ExtensionListItem(
        title: 'Hoshi',
        url: '/home',
        episodeCount: 12,
        releaseDate: '2024',
        anilistId: 42,
      );
      final ext = source('home-test', [item]).runitme.extension;
      final hint = SearchCatalogHint(
        source: ext,
        item: item,
        releaseId: 42,
        sourceIdentityConfirmed: false,
      );
      final detail = ExtensionDetail(title: 'Estrella');
      final release = OfficialInstallment.decode({
        ...anime(42),
        'format': 'TV',
        'status': 'FINISHED',
      })!;
      expect(hint.applies(ext, '/home', detail), isTrue);
      expect(hint.confirms(release, detail), isTrue);
      expect(hint.sourceIdentityConfirmed, isFalse);
      expect(
        hint.confirms(release, ExtensionDetail(title: 'Another season')),
        isFalse,
      );
      expect(hint.applies(ext, '/home', detail, knownIds: [43]), isFalse);
    },
  );
}
