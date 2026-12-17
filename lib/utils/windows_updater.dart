import 'package:jiruhub/edition.dart';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'release_download.dart';

class WindowsUpdater {
  static bool busy = false;

  static bool get packaged =>
      Platform.isWindows && (isStoreEdition || Platform.environment['SAMEERI_MSIX'] == '1');

  static bool get supported {
    if (packaged) return false;
    final local = Platform.environment['LOCALAPPDATA'];
    if (!Platform.isWindows || local == null) return false;
    final directory = p.join(local, 'Programs', 'Sameeri');
    return p.equals(
          Platform.resolvedExecutable,
          p.join(directory, 'sameeri.exe'),
        ) &&
        File(p.join(directory, 'unins000.exe')).existsSync();
  }

  static String? installerName(String tag) {
    final version = RegExp(r'^v?(\d+\.\d+\.\d+)$').firstMatch(tag)?.group(1);
    return version == null
        ? null
        : 'sameeri-$version-windows-x64-autosetup.exe';
  }

  static bool hasAssets(Object? assets, String tag) {
    final name = installerName(tag);
    return name != null && hasVerifiedReleaseAsset(assets, name);
  }

  static Future<void> install(
    String tag,
    void Function(int, int) progress,
  ) async {
    final name = installerName(tag);
    if (!supported || busy || name == null) {
      throw StateError('Instalación no compatible o actualización en curso');
    }
    busy = true;
    Directory? directory;
    try {
      directory = await Directory.systemTemp.createTemp('sameeri-update-');
      final installer = await downloadReleaseAsset(
        tag: tag,
        name: name,
        directory: directory,
        progress: progress,
      );
      // The installer handles replacement of in-use files and opens Sameeri again.
      await Process.start(installer.path, [], mode: ProcessStartMode.detached);
      exit(0);
    } catch (_) {
      if (directory != null) await directory.delete(recursive: true);
      rethrow;
    } finally {
      busy = false;
    }
  }
}
