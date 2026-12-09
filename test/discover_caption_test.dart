import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/pages/search/discover_glass_theme.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/discover_poster_caption.dart';
import 'package:jiruhub/views/widgets/cover.dart';

const warm = (accent: Color(0xFFF57837), alternate: Color(0xFF34DDA2));
const cool = (accent: Color(0xFF41A8F1), alternate: Color(0xFFE9A3F4));

double contrast(Color a, Color b) {
  final l1 = a.computeLuminance(), l2 = b.computeLuminance();
  return l1 > l2 ? (l1 + .05) / (l2 + .05) : (l2 + .05) / (l1 + .05);
}

Widget card({required String title, required String subtitle,
    double width = 160, double height = 246, double scale = 1,
    TextDirection direction = TextDirection.ltr}) =>
  MaterialApp(home: Scaffold(body: Center(child: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Directionality(textDirection: direction, child: SizedBox(
      width: width, height: height, child: DiscoverPoster(
        title: title, subtitle: subtitle, cover: null, headers: null, onTap: () {},
      ),
    )),
  ))));

void main() {
  test('typography grows with width without replacing application font fallback', () {
    final small = DiscoverPosterTypography.forWidth(130);
    final regular = DiscoverPosterTypography.forWidth(156);
    final large = DiscoverPosterTypography.forWidth(190);
    expect([small.titleSize,regular.titleSize,large.titleSize],[14,15.5,16.5]);
    expect([small.sourceSize,regular.sourceSize,large.sourceSize],[12,12.5,13]);
    expect(regular.titleStyle.fontWeight, FontWeight.w700);
    expect(regular.sourceStyle.fontWeight, FontWeight.w500);
    expect(regular.titleStyle.fontFamily, isNull);
    expect(regular.titleStyle.inherit,isTrue);
  });

  test('both artwork colors tint the caption without breaking contrast or the gradient join', () {
    for (final palette in [warm,cool,DiscoverArtworkColors.fallback]) {
      final fade = DiscoverCaptionGlass.fade(palette);
      final surface = DiscoverCaptionGlass.surface(palette);
      expect(fade.colors.first.a,0);
      expect(fade.colors.last,surface.colors.first);
      expect(surface.colors.first.a,closeTo(.90,.001));
      expect(surface.colors.last.a,closeTo(.98,.001));
      for (final shade in surface.colors) {
        final worstCase = Color.alphaBlend(shade,Colors.white);
        expect(contrast(DiscoverPosterTypography.titleColor,worstCase),greaterThan(7));
        expect(contrast(DiscoverPosterTypography.sourceColor,worstCase),greaterThan(4.5));
      }
    }
    expect(DiscoverCaptionGlass.top(warm),isNot(DiscoverCaptionGlass.top(cool)));
  });

  testWidgets('caption grows for a wrapped title and keeps the same source baseline and cover dimensions', (tester) async {
    const surface = ValueKey('discover-caption-surface');
    const source = 'Provider';
    await tester.pumpWidget(card(title:'One',subtitle:source));
    final shortHeight = tester.getSize(find.byKey(surface)).height;
    final sourceBottom = tester.getBottomLeft(find.text(source)).dy;
    final coverSize = tester.getSize(find.byType(Cover));
    const title = 'A very long title that wraps across two lines and ends with ellipsis';
    await tester.pumpWidget(card(title:title,subtitle:source));
    await tester.pumpAndSettle();
    final text = tester.widget<Text>(find.text(title));
    expect(text.maxLines,2);
    expect(text.overflow,TextOverflow.ellipsis);
    expect(tester.getSize(find.byKey(surface)).height,greaterThan(shortHeight));
    expect(tester.getBottomLeft(find.text(source)).dy,closeTo(sourceBottom,.01));
    expect(tester.getSize(find.byType(Cover)),coverSize);
    expect(coverSize,const Size(156,242));
    expect(tester.widget<Text>(find.text(source)).maxLines,1);
    expect(find.byType(BackdropFilter),findsNothing);
    expect(tester.takeException(),isNull);
  });

  testWidgets('long Spanish, Japanese and RTL titles remain within the card at large text scales', (tester) async {
    final cases = [
      (title:'Reencarnación de un aventurero con una historia extraordinariamente larga',
        subtitle:'Nombre muy largo del proveedor',direction:TextDirection.ltr),
      (title:'無職転生異世界行ったら本気だす長いタイトルの第二期',
        subtitle:'日本語の配信元',direction:TextDirection.ltr),
      (title:'عنوان طويل جدا للمسلسل مع كلمات إضافية',
        subtitle:'مصدر طويل',direction:TextDirection.rtl),
    ];
    for (final scale in [1.0,1.5,2.0,3.0]) {
      for (final row in cases) {
        await tester.pumpWidget(card(title:row.title,subtitle:row.subtitle,
          width:160,height:246 + (scale-1)*42,scale:scale,direction:row.direction));
        await tester.pumpAndSettle();
        final poster = tester.getRect(find.byType(DiscoverPoster));
        final caption = tester.getRect(find.byKey(const ValueKey('discover-caption-surface')));
        expect(caption.top,greaterThanOrEqualTo(poster.top));
        expect(caption.bottom,lessThanOrEqualTo(poster.bottom));
        expect(find.text(row.title),findsOneWidget);
        expect(find.text(row.subtitle),findsOneWidget);
        expect(tester.takeException(),isNull);
      }
    }
  });

  testWidgets('full original title and source remain available through tooltip and semantics', (tester) async {
    const title = 'Demons’ Crest: an unusually long name';
    const source = '3 fuentes';
    final semantics = tester.ensureSemantics();
    addTearDown(semantics.dispose);
    await tester.pumpWidget(card(title:title,subtitle:source));
    final tip = tester.widget<Tooltip>(find.byType(Tooltip));
    expect(tip.message,'$title\n$source');
    expect(tip.excludeFromSemantics,isTrue);
    expect(find.bySemanticsLabel('$title, $source'),findsOneWidget);
    final poster = tester.widget<DiscoverPoster>(find.byType(DiscoverPoster));
    expect(poster.title,title);
    expect(poster.subtitle,source);
    expect(DiscoverGlassTheme.posterInset,2);
  });

  testWidgets('empty metadata and pathologically narrow cards do not create overflow', (tester) async {
    await tester.pumpWidget(card(title:'Only title',subtitle:'',width:100,height:154));
    expect(find.text('Only title'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(card(title:'Tiny',subtitle:'Source',width:25,height:30,scale:2));
    expect(find.byType(DiscoverPosterCaption),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
