import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:path/path.dart' as p;
import 'release_download.dart';

class LinuxUpdater {
  static const archiveName = 'sameeri-linux-x86_64.tar.gz';
  static const manifestName = '$archiveName.sha256';
  static bool busy = false;

  static String get appDir => p.dirname(Platform.resolvedExecutable);
  static bool get supported {
    if (!Platform.isLinux || p.basename(appDir) != 'sameeri') return false;
    final parent = p.dirname(appDir);
    final profile = p.join(parent, 'sameeri-profile');
    return File(p.join(appDir, '.sameeri-install')).existsSync() &&
        File(p.join(appDir, 'update-sameeri')).existsSync() &&
        Platform.environment['XDG_CONFIG_HOME'] == p.join(profile, 'config') &&
        Platform.environment['XDG_DATA_HOME'] == p.join(profile, 'data');
  }

  static bool hasAssets(Object? assets) =>
      hasVerifiedReleaseAsset(assets, archiveName);

  /// Run cancelable cleanup before starting the helper's bounded PID wait.
  /// The required native exit then returns control to the desktop runner.
  @visibleForTesting
  static Future<void> finishInstallation(
      Future<void> Function() startHelper) async {
    final binding = WidgetsBinding.instance;
    final response = await binding.handleRequestAppExit();
    if (response != AppExitResponse.exit) {
      throw StateError('No se pudo completar el cierre. La actualización se canceló.');
    }
    await startHelper();
    final exit = await binding.exitApplication(AppExitType.required);
    if (exit != AppExitResponse.exit) {
      throw StateError('No se pudo cerrar la aplicación para instalar la actualización.');
    }
  }

  static Future<void> install(String tag, void Function(int, int) progress) async {
    if (!supported || busy) throw StateError('Instalación no compatible o actualización en curso');
    busy = true;
    Directory? work;
    var helperStarted = false;
    try {
      for (final command in ['python3', 'flock', 'sha256sum', 'bash']) {
        final result = await Process.run('which', [command]);
        if (result.exitCode != 0) throw StateError('Falta $command');
      }
      final arch = await Process.run('uname', ['-m']);
      if (arch.stdout.toString().trim() != 'x86_64') {
        throw StateError('Solo se admite Linux x86-64');
      }
      final py = await Process.run('python3', ['-c', 'import sys; assert sys.version_info >= (3,12)']);
      if (py.exitCode != 0) throw StateError('Se requiere Python 3.12 o posterior');
      work = await Directory(p.dirname(appDir)).createTemp('.sameeri-update.');
      final archive = await downloadReleaseAsset(
        tag: tag,
        name: archiveName,
        directory: work,
        progress: progress,
      );
      final manifest = p.join(work.path, manifestName);
      // Copy the trusted helper outside the directory it will replace.
      final helper = p.join(work.path, 'apply.sh');
      await File(p.join(appDir, 'update-sameeri')).copy(helper);
      await finishInstallation(() async {
        await Process.start('bash', [helper, appDir, archive.path, manifest, '$pid'],
            mode: ProcessStartMode.detached, workingDirectory: work!.path);
        helperStarted = true;
      });
    } catch (_) {
      // Once started, the helper owns staging and waits for this PID and the
      // installation lock. Do not delete files while it may still be reading.
      if (work != null && !helperStarted) await work.delete(recursive: true);
      rethrow;
    } finally {
      busy = false;
    }
  }
}
