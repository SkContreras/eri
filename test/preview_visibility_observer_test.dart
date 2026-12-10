import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/home/preview_visibility_observer.dart';

void main() {
  testWidgets(
    'static artwork coalesces geometry events and has no idle polling',
    (tester) async {
      var checks = 0;
      final observer = PreviewVisibilityObserver(() => checks++);
      observer.request();
      observer.request();
      observer.request();
      await tester.pump();
      expect(checks, 1);
      await tester.pump(const Duration(minutes: 1));
      expect(checks, 1);
      observer.dispose();
    },
  );

  testWidgets('native watchdog stops when its surface is released', (
    tester,
  ) async {
    var checks = 0;
    final observer = PreviewVisibilityObserver(() => checks++);
    observer.watchNativeSurface(true);
    observer.watchNativeSurface(true);
    await tester.pump(const Duration(milliseconds: 150));
    expect(checks, 1);
    await tester.pump(const Duration(milliseconds: 150));
    expect(checks, 2);
    observer.watchNativeSurface(false);
    await tester.pump(const Duration(seconds: 5));
    expect(checks, 2);
    observer.request();
    await tester.pump();
    expect(checks, 3);
    observer.dispose();
  });

  testWidgets('disposing rejects queued geometry callbacks', (tester) async {
    var checks = 0;
    final observer = PreviewVisibilityObserver(() => checks++);
    observer.request();
    observer.watchNativeSurface(true);
    observer.dispose();
    await tester.pump(const Duration(seconds: 1));
    expect(checks, 0);
  });
}
