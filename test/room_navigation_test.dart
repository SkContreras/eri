import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import '../tools/watch_party/verify_navigation.dart';

void main() {
  test(
    'three clients follow the host across routes, wait for decoders and leave together',
    () async {
      await verifyNavigation(online: false);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  test(
    'destinations are confidential and authenticated for a specific room and revision',
    () async {
      final room = newPartyKey(), id = newPartyKey();
      final detail = PartyDestination.catalog(
        'eriopenanimation',
        'caminandes',
      )!;
      final trip = await detail.seal(room, id);
      expect(PartyDestination.validEnvelope(trip), isTrue);
      expect(trip.toString(), isNot(contains('caminandes')));
      expect(
        detail.sameEpisode(await PartyDestination.open(room, trip)),
        isTrue,
      );
      expect(await PartyDestination.open(newPartyKey(), trip), isNull);
      expect(
        await PartyDestination.open(room, {...trip, 'id': newPartyKey()}),
        isNull,
      );
      expect(
        await PartyDestination.open(room, {...trip, 'extra': 'url'}),
        isNull,
      );
      expect(
        await PartyDestination.open(room, {...trip, 'box': 'a' * 50}),
        isNull,
      );
    },
  );
  test(
    'rooms cannot open files, stream URLs, unknown extensions, queries or partial episodes',
    () {
      for (final detail in [
        'file:///home/eri',
        'http://localhost:8080/',
        'https://animeav1.com/media/foo?bar',
        'https://animeav1.com/media/../other',
        'https://animeav1.com.evil.example/media/fake',
        'https://animeav1.com/media/x#invite',
        'https://animeav1.com/media/a.mp4',
        'https://animeav1.com/media/ab%2fcd',
      ]) {
        expect(PartyDestination.catalog('animeav1.com', detail), isNull);
      }
      expect(PartyDestination.catalog('other', 'caminandes'), isNull);
      expect(
        PartyDestination.catalog('eriopenanimation', 'caminandes', group: 1),
        isNull,
      );
      expect(
        PartyDestination.catalog(
          'eriopenanimation',
          'caminandes',
          group: -1,
          sourceKey: newPartyKey(),
          episode: newPartyKey(),
        ),
        isNull,
      );
    },
  );
}
