import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';

void main() {
  test('reads persisted seconds and clock formats', () {
    expect(parseVideoProgress('125'), const Duration(seconds: 125));
    expect(parseVideoProgress('02:05'), const Duration(seconds: 125));
    expect(parseVideoProgress('01:02:05'), const Duration(seconds: 3725));
    expect(parseVideoProgress('0'), Duration.zero);
  });

  test('rejects invalid and negative progress', () {
    for (final value in ['', '-1', 'abc', '1:60', '1:-2', '1:2:3:4']) {
      expect(parseVideoProgress(value), isNull, reason: value);
    }
  });
}
