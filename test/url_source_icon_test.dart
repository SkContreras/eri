import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';

void main() {
  testWidgets('known sites have distinct offline icons even with custom names', (tester) async {
    final symbols = <IconData?>{};
    for (final host in ['jkanime.net', 'ww1.animefenix.vip', 'animeyt.cc',
        'cuevana3n.pro', 'animeflv.at', 'tiohentai.com', 'animex.one']) {
      await tester.pumpWidget(MaterialApp(home: Center(child: SourceIcon(
          'Alias', 'https://$host/icon.png', webSite: 'https://$host/',
          size: 45, enabled: false))));
      expect(find.byType(CacheNetWorkImagePic), findsNothing);
      symbols.add(tester.widget<Icon>(find.byType(Icon)).icon);
    }
    expect(symbols, hasLength(7));
  });

  testWidgets('uses a local symbol if the provider has no icon', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Center(
        child: SourceIcon('AnimeYT', null, size: 45))));
    expect(find.byIcon(Icons.smart_display_rounded), findsOneWidget);
  });
}
