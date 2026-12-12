import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/utils/linux_updater.dart';
import 'package:jiruhub/utils/windows_updater.dart';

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

  test('desktop updates require the matching package and checksum', () {
    const installer = 'sameeri-0.1.10-windows-x64-autosetup.exe';
    final assets = [
      {'name': LinuxUpdater.archiveName},
      {'name': LinuxUpdater.manifestName},
      {'name': installer},
    ];
    expect(LinuxUpdater.hasAssets(assets), isTrue);
    expect(WindowsUpdater.hasAssets(assets, 'v0.1.10'), isFalse);

    assets.add({'name': '$installer.sha256'});
    expect(WindowsUpdater.hasAssets(assets, 'v0.1.10'), isTrue);
    expect(WindowsUpdater.hasAssets(assets, 'v0.1.9'), isFalse);
    expect(WindowsUpdater.hasAssets(assets, 'v0.1.10-beta'), isFalse);
  });
}
