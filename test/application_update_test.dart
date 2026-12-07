import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/application.dart';

void main() {
  test('only newer stable releases are offered', () {
    expect(ApplicationUtils.isNewerVersion('v0.1.4', '0.1.3'), isTrue);
    expect(ApplicationUtils.isNewerVersion('v0.1.10', '0.1.9'), isTrue);
    expect(ApplicationUtils.isNewerVersion('v0.1.2', '0.1.3'), isFalse);
    expect(ApplicationUtils.isNewerVersion('v0.1.3', '0.1.3'), isFalse);
    expect(ApplicationUtils.isNewerVersion('v0.1.3+2', '0.1.3+1'), isFalse);
    expect(ApplicationUtils.isNewerVersion('v0.2.0-beta', '0.1.3'), isFalse);
    expect(ApplicationUtils.isNewerVersion('latest', '0.1.3'), isFalse);
  });
}
