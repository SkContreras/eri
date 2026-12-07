import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/startup_options.dart';

void main() {
  test('valid and corrupt window sizes', () {
    expect(StartupOptions.windowSize('1400,900'), const Size(1400,900));
    for (final value in [null, 123, '', '1', 'a,b', 'NaN,720',
      'Infinity,720', '-1,720', '1280,0', '999999,720', '1,2,3']) {
      expect(StartupOptions.windowSize(value), const Size(1280,720));
    }
  });
  test('window positions allow negative monitor coordinates', () {
    expect(StartupOptions.windowPosition('-1920,20'), const Offset(-1920,20));
    for (final value in [null, '', 'NaN,0', '1,2,3', '999999,0']) {
      expect(StartupOptions.windowPosition(value), isNull);
    }
  });
  test('only valid debug window arguments are accepted', () {
    expect(StartupOptions.debugWindowId(['multi_window','2','{"name":"debug"}']), 2);
    for (final args in <List<String>>[
      [], ['multi_window'], ['multi_window','x','{}'],
      ['multi_window','-1','{"name":"debug"}'],
      ['multi_window','2','{'], ['multi_window','2','[]'],
      ['multi_window','2','{"name":"unknown"}'],
    ]) {
      expect(StartupOptions.debugWindowId(args), isNull);
    }
  });
}
