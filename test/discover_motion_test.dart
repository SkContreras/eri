import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/pages/search/discover_glass_theme.dart';
import 'package:jiruhub/views/pages/search/discover_motion.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/widgets/cover.dart';

const posterKey = ValueKey('discover-artwork-transform');
const pressKey = ValueKey('discover-press-feedback');
const haloKey = ValueKey('discover-pill-halo');

Widget poster({VoidCallback? onTap, bool reduced = false, bool tickers = true}) =>
  MaterialApp(home: Scaffold(body: Center(child: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: TickerMode(enabled: tickers, child: SizedBox(width:160,height:246,
      child: DiscoverPoster(title:'Fixture',subtitle:'Source',cover:null,
        headers:null,onTap:onTap ?? () {}),
    )),
  ))));

double scale(WidgetTester tester) =>
    tester.widget<Transform>(find.byKey(posterKey)).transform.storage[0];

double press(WidgetTester tester) =>
    tester.widget<ColoredBox>(find.byKey(pressKey)).color.a;

DiscoverGlassRim rim(WidgetTester tester) => tester.widgetList<CustomPaint>(
  find.descendant(of:find.byType(DiscoverPoster),matching:find.byType(CustomPaint)))
    .map((paint) => paint.foregroundPainter).whereType<DiscoverGlassRim>().single;

void main() {
  test('poster tween interpolates color and interaction without overshooting', () {
    const a = (light:(accent:Color(0xFF78E5FF),alternate:Color(0xFFFF82D9)),
      emphasis:0.0,press:0.0);
    const b = (light:(accent:Color(0xFFFF8822),alternate:Color(0xFF66EE99)),
      emphasis:1.0,press:1.0);
    final tween = DiscoverPosterVisualTween(b)..begin = a;
    expect(tween.transform(0),a);
    expect(tween.transform(1),b);
    final middle = tween.transform(.5);
    expect(middle.emphasis,.5);
    expect(middle.press,.5);
    expect(middle.light.accent,Color.lerp(a.light.accent,b.light.accent,.5));
    final frame = DiscoverGlassTheme.posterFrame(b.light.accent,active:true,emphasis:.5);
    expect(frame.boxShadow!.single.blurRadius,9.5);
    expect(frame.boxShadow!.single.color.a,closeTo(.245,.001));
  });

  testWidgets('hover interpolates artwork and rim, retains cell and thumbnail sizes', (tester) async {
    await tester.pumpWidget(poster());
    expect(scale(tester),1);
    final before = tester.getSize(find.byType(DiscoverPoster));
    final cover = tester.getSize(find.byType(Cover));
    final mouse = await tester.createGesture(kind:PointerDeviceKind.mouse);
    await mouse.addPointer(location:const Offset(0,0));
    await mouse.moveTo(tester.getCenter(find.byType(DiscoverPoster)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds:60));
    expect(scale(tester),greaterThan(1));
    expect(scale(tester),lessThan(DiscoverMotion.maximumZoom));
    expect(rim(tester).emphasis,inExclusiveRange(0,1));
    final artwork = tester.widget<Cover>(find.byType(Cover));
    await tester.pumpAndSettle();
    expect(scale(tester),closeTo(DiscoverMotion.maximumZoom,.00001));
    expect(rim(tester).emphasis,1);
    expect(tester.widget<Cover>(find.byType(Cover)),same(artwork));
    expect(tester.getSize(find.byType(DiscoverPoster)),before);
    expect(tester.getSize(find.byType(Cover)),cover);
    expect(cover,const Size(156,242));
    await mouse.moveTo(const Offset(0,0));
    await tester.pumpAndSettle();
    expect(scale(tester),1);
    expect(rim(tester).emphasis,0);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame,isFalse);
    expect(tester.takeException(),isNull);
  });

  testWidgets('rapid hover reversal resumes from the current frame and removal leaves no animation', (tester) async {
    await tester.pumpWidget(poster());
    final mouse = await tester.createGesture(kind:PointerDeviceKind.mouse);
    await mouse.addPointer(location:const Offset(0,0));
    await mouse.moveTo(tester.getCenter(find.byType(DiscoverPoster)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds:40));
    final middle = scale(tester);
    expect(middle,greaterThan(1));
    await mouse.moveTo(const Offset(0,0));
    await tester.pump();
    expect(scale(tester),closeTo(middle,.0001));
    await tester.pump(const Duration(milliseconds:30));
    expect(scale(tester),lessThan(middle));
    await mouse.moveTo(tester.getCenter(find.byType(DiscoverPoster)));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame,isFalse);
    expect(tester.takeException(),isNull);
  });

  testWidgets('touch press is finite, cancellation cannot activate, and tap activates once', (tester) async {
    var taps = 0;
    await tester.pumpWidget(poster(onTap:()=>taps++));
    final center = tester.getCenter(find.byType(DiscoverPoster));
    final gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds:110));
    await tester.pump(DiscoverMotion.press);
    expect(press(tester),closeTo(.12,.001));
    expect(taps,0);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(press(tester),0);
    expect(taps,0);
    await tester.tap(find.byType(DiscoverPoster));
    await tester.pumpAndSettle();
    expect(taps,1);
    expect(press(tester),0);
    expect(tester.takeException(),isNull);
  });

  testWidgets('reduced motion preserves keyboard focus and activation without artwork zoom', (tester) async {
    var taps = 0;
    await tester.pumpWidget(poster(reduced:true,onTap:()=>taps++));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(rim(tester).active,isTrue);
    expect(rim(tester).emphasis,1);
    expect(scale(tester),1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps,1);
    expect(tester.widget<TweenAnimationBuilder<DiscoverPosterVisual>>(
      find.byType(TweenAnimationBuilder<DiscoverPosterVisual>)).duration,Duration.zero);
    expect(tester.takeException(),isNull);
  });

  testWidgets('muted route tickers disable custom motion and retain immediate styling', (tester) async {
    await tester.pumpWidget(poster(tickers:false));
    final mouse = await tester.createGesture(kind:PointerDeviceKind.mouse);
    await mouse.addPointer(location:const Offset(0,0));
    await mouse.moveTo(tester.getCenter(find.byType(DiscoverPoster)));
    await tester.pump();
    expect(scale(tester),1);
    expect(rim(tester).emphasis,1);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
  });

  testWidgets('category controls glow on hover without resizing or delaying selection', (tester) async {
    bool selected = false;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(
      child:StatefulBuilder(builder:(context,setState)=>DiscoverMotionPill(
        label:'Anime',selected:selected,onTap:()=>setState(()=>selected=!selected),
      )),
    ))));
    final pill = find.byType(DiscoverMotionPill);
    final size = tester.getSize(pill);
    final mouse = await tester.createGesture(kind:PointerDeviceKind.mouse);
    await mouse.addPointer(location:const Offset(0,0));
    await mouse.moveTo(tester.getCenter(pill));
    await tester.pumpAndSettle();
    final halo = tester.widget<AnimatedContainer>(find.byKey(haloKey)).decoration as BoxDecoration;
    expect(halo.boxShadow,isNotEmpty);
    await tester.tap(pill);
    await tester.pump();
    expect(tester.widget<DiscoverMotionPill>(pill).selected,isTrue);
    // Selected categories now use a translucent tint over the dark surface.
    expect(tester.widget<Text>(find.text('Anime')).style!.color, Colors.white);
    await tester.pumpAndSettle();
    expect(tester.getSize(pill),size);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
  });
}
