import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/home/preview_visibility.dart';

void main() {
  test('strictly more than half and minimum YouTube dimensions', () {
    const bounds = Rect.fromLTWH(0, 0, 480, 270);
    expect(PreviewVisibility.sufficient(bounds, [const Rect.fromLTWH(0,0,240,270)], youtube:true), isFalse);
    expect(PreviewVisibility.sufficient(bounds, [const Rect.fromLTWH(0,0,241,270)], youtube:true), isTrue);
    expect(PreviewVisibility.sufficient(const Rect.fromLTWH(0,0,480,199), [bounds], youtube:true), isFalse);
    expect(PreviewVisibility.fraction(bounds, [const Rect.fromLTWH(0,0,480,135), const Rect.fromLTWH(0,0,240,270)]), .25);
  });
  testWidgets('scroll clips the Hero within its own viewport', (tester) async {
    final key = GlobalKey();
    final controller = ScrollController();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(
      alignment: Alignment.topLeft,
      child:SizedBox(width:400, height:300,
        child:SingleChildScrollView(controller:controller, child:Column(children:[
          SizedBox(key:key,width:400,height:300),
          const SizedBox(height:800),
        ]))),
    ))));
    expect(PreviewVisibility.check(key.currentContext), isTrue);
    controller.jumpTo(151);
    await tester.pump();
    expect(PreviewVisibility.check(key.currentContext), isFalse);
    controller.jumpTo(0);
    await tester.pump();
    expect(PreviewVisibility.check(key.currentContext), isTrue);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
