import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/official_stream.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/community/anime_share.dart';
import 'package:jiruhub/views/community/shared_anime_card.dart';
import 'package:jiruhub/views/widgets/detail/official_streams.dart';

void main() {
  test(
    'official providers require a streaming URI and a matching destination',
    () {
      final links = OfficialStream.decode([
        for (final address in [
          'http://www.crunchyroll.com/series/abc',
          'https://crunchyroll.com/series/duplicate',
          'https://www.netflix.com/title/123',
          'https://netflix.com.evil.example/title/123',
          'https://netflix.com@other.example/video',
          'https://www.hulu.com/redirect?to=foo',
          'file://netflix.com/foo',
        ])
          {
            'url': address,
            'site': 'An untrusted label',
            'type': 'STREAMING',
            'icon': 'https://other.example/icon.png',
          },
        {'url': 'https://max.com/show/foo', 'type': 'SOCIAL'},
      ]);
      expect(links.map((l) => l.site), ['Crunchyroll', 'Netflix']);
      expect(
        links.first.url.toString(),
        'https://www.crunchyroll.com/series/abc',
      );
      expect(links.first.icon, isNull);
    },
  );

  test(
    'profile recommendation preserves existing Unicode and the exact release',
    () {
      final link = EriLink.title(478, '夜の物語' * 16)!;
      final bio = SharedAnime.appendToBio('Hola 🌸', link)!;
      expect(bio.startsWith('Hola 🌸\n'), isTrue);
      expect(bio.runes.length, lessThanOrEqualTo(200));
      expect(EriLink.parse(bio.split('\n').last)?.animeId, 478);
      expect(SharedAnime.appendToBio(bio, link), bio);
      expect(SharedAnime.appendToBio('x' * 192, link), isNull);
    },
  );

  testWidgets('Reusing a chat row removes old details before the next lookup', (
    tester,
  ) async {
    Widget chat(int id, Future<SharedAnime> result) => MaterialApp(
      home: Scaffold(
        body: SharedAnimeCard(
          link: EriLink.title(id, 'Anime $id')!,
          es: true,
          load: result,
        ),
      ),
    );
    await tester.pumpWidget(
      chat(
        12,
        Future.value(const SharedAnime('Anterior', overview: 'Texto anterior')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Texto anterior'), findsOneWidget);
    final next = Completer<SharedAnime>();
    await tester.pumpWidget(chat(28, next.future));
    expect(find.text('Anime 28'), findsOneWidget);
    expect(find.text('Anterior'), findsNothing);
    expect(find.text('Texto anterior'), findsNothing);
    next.complete(const SharedAnime('Segundo'));
    await tester.pumpAndSettle();
    expect(find.text('Segundo'), findsOneWidget);
  });

  for (final width in [238.0, 500.0]) {
    testWidgets('view, cover fallback and hidden link at $width', (
      tester,
    ) async {
      final link = EriLink.title(456, 'Winter Light')!;
      int opened = 0;
      Uri? browser;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: width,
                child: Column(
                  children: [
                    SharedAnimeCard(
                      link: link,
                      es: true,
                      open: () => opened++,
                      load: Future.value(
                        const SharedAnime(
                          'Winter Light',
                          metadata: ['24 episodios', 'Studio'],
                          overview:
                              'Una historia de aventuras en un mundo diferente.',
                        ),
                      ),
                    ),
                    OfficialStreams(
                      links: [
                        OfficialStream(
                          'Netflix',
                          Uri.parse('https://www.netflix.com/title/9'),
                          null,
                          null,
                        ),
                      ],
                      open: (uri) async {
                        browser = uri;
                        return true;
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ver anime'), findsOneWidget);
      expect(find.text(link.shareUrl), findsNothing);
      expect(find.textContaining('Una historia'), findsOneWidget);
      await tester.tap(find.text('Winter Light'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver anime'));
      expect(opened, 2);
      await tester.tap(find.byTooltip('Netflix'));
      expect(browser?.path, '/title/9');
      expect(tester.takeException(), isNull);
    });
  }
}
