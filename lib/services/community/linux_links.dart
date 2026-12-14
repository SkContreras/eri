import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:jiruhub/utils/linux_updater.dart';

/// The Linux in-app updater swaps the bundle, keeping the previous launcher
/// and shortcut. Only upgrade the exact, unmodified shortcut from install.sh.
class LinuxLinks {
  static const _desktop = 'com.skcontreras.sameeri.desktop';
  static const _handler = 'x-scheme-handler/sameeri';

  static Future<void> migrate() async {
    if (!Platform.isLinux || !LinuxUpdater.supported) return;
    try {
      final parent = p.dirname(LinuxUpdater.appDir);
      if (!await upgradeShortcut(parent)) return;
      final environment = ExternalBrowserService.desktopEnvironment(
        Platform.environment,
      );
      Future<ProcessResult> run(String name, List<String> args) => Process.run(
        name,
        args,
        includeParentEnvironment: false,
        environment: environment,
      ).timeout(const Duration(seconds: 4));
      try {
        await run('update-desktop-database', [p.join(parent, 'applications')]);
      } on ProcessException {
        /* Optional utility. */
      }
      final current = await run('xdg-mime', ['query', 'default', _handler]);
      if (current.exitCode == 0 && current.stdout.toString().trim().isEmpty) {
        await run('xdg-mime', ['default', _desktop, _handler]);
      }
    } catch (_) {
      // A custom or read-only desktop must not prevent startup.
    }
  }

  static Future<bool> upgradeShortcut(String parent) async {
    final folder = p.join(parent, 'applications'),
        file = File(p.join(folder, _desktop));
    final app = p.join(parent, 'sameeri');
    if (!p.isAbsolute(parent) ||
        RegExp(r'[\x00-\x1f]').hasMatch(parent) ||
        await FileSystemEntity.type(folder, followLinks: false) !=
            FileSystemEntityType.directory ||
        await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() > 8192) {
      return false;
    }
    final contents = await file.readAsString();
    if (contents.contains('MimeType=') ||
        !contents.startsWith(
          '[Desktop Entry]\nType=Application\nName=サメeri\n',
        ) ||
        !contents.endsWith(
          'Terminal=false\nCategories=AudioVideo;Player;Network;\nStartupWMClass=sameeri\n',
        )) {
      return false;
    }
    final path = p.join(app, 'launch-sameeri');
    final quoted = path
        .replaceAllMapped(RegExp(r'[\\\"$`]'), (m) => '\\${m[0]}')
        .replaceAll('%', '%%')
        .replaceAll('\\', '\\\\');
    final command = 'Exec="$quoted"\n';
    final icon = p.join(app, 'icon.png').replaceAll('\\', '\\\\');
    if (!contents.contains('\n${command}Icon=$icon\n') ||
        contents.split('\n').length != 9) {
      return false;
    }
    final updated = contents.replaceFirst(
      command,
      'Exec="$quoted" %u\nMimeType=$_handler;\n',
    );
    final staging = await Directory(folder).createTemp('.eri-shortcut-');
    try {
      final tmp = File(p.join(staging.path, _desktop));
      await tmp.writeAsString(updated, flush: true);
      if (await file.readAsString() != contents) return false;
      await tmp.rename(file.path);
      return true;
    } finally {
      await staging.delete(recursive: true);
    }
  }
}
