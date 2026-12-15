import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/server_choices.dart';
import 'package:jiruhub/views/pages/watch/video/server_choice_panel.dart';

void main() {
  const options = ['SUB · HLS', 'DUB · HLS', 'Subtitulado · Voe',
    'LAT · MP4Upload', 'Castellano · Voe', 'DubCloud', 'VOE'];
  test('automatic retries preserve explicit groups including unknown labels', () {
    expect(ServerChoices.alternatives(options, options.first),
        [options[0], options[2]]);
    expect(ServerChoices.alternatives(options, 'DUB · HLS'), [options[1]]);
    expect(ServerChoices.alternatives(options, 'VOE'), ['DubCloud', 'VOE']);
    expect(ServerChoices.group('JP · Mirror'), 'JP');
    expect(ServerChoices.label('JP · Mirror'), 'Mirror');
    expect(ServerChoices.group('Castellano · Voe'), isNot(ServerChoices.group('LAT · Voe')));
  });

  test('extra choices are bounded and not credentials or local file paths', () {
    expect(ServerChoices.read({
      '': 'https://example.org/',
      'tab\t': 'https://example.org/',
      'http': 'http://example.org/', 'user': 'https://user@example.org/',
      'file': 'file:///not-media', 'SUB · HLS': 'https://example.org/movie',
      'bad': 5,
    }), {'SUB · HLS': 'https://example.org/movie'});
    expect(ServerChoices.read(List.filled(9, 1)), isEmpty);
    expect(ServerChoices.read({for (var n = 0; n < 70; n++) '$n': 'https://a.test/$n'}), hasLength(40));
    expect(EpisodeEngines('a').fingerprint('HLS'), isNot(EpisodeEngines('b').fingerprint('HLS')));
    expect(EpisodeEngines('a').fingerprint(options.first),
        isNot(EpisodeEngines('a').fingerprint(options[1])));
  });

  testWidgets('narrow panel keeps identically named servers independently selectable', (tester) async {
    String? picked;
    final engine = _FakeEngines();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(
      width: 300, child: ServerChoicePanel(names: options, current: options.first,
        source: 'Anime', site: 'https://example.org/', icon: null,
        engines: engine, quality: (_) => '720p', select: (key) => picked = key,
      )))));
    expect(find.text('SUB'), findsOneWidget);
    expect(find.text('DUB'), findsOneWidget);
    expect(find.text('HLS'), findsNWidgets(2));
    await tester.tap(find.text('HLS').last);
    await tester.pumpAndSettle();
    expect(picked, 'DUB · HLS');
    if (EpisodeEngines.supported) {
      await tester.tap(find.byIcon(Icons.star_outline_rounded).first);
      await tester.pumpAndSettle();
      expect(engine.matchFavorite(options), options.first);
      expect(engine.matchFavorite(options.skip(1)), isNull);
      await tester.tap(find.byIcon(Icons.star_rounded).first);
      await tester.pumpAndSettle();
      expect(engine.favorite, isNull);
    }
  });
}

class _FakeEngines extends EpisodeEngines {
  _FakeEngines() : super('demo');
  String? stored;
  @override
  String? get favorite => stored;
  @override
  Future<void> pin(String? name) async {
    stored = name == null ? null : fingerprint(name);
  }
}
