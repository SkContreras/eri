import 'dart:io';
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

  static Future<void> install(String tag, void Function(int, int) progress) async {
    if (!supported || busy) throw StateError('Instalación no compatible o actualización en curso');
    busy = true;
    Directory? work;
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
      await Process.start('bash', [helper, appDir, archive.path, manifest, '$pid'],
          mode: ProcessStartMode.detached, workingDirectory: work.path);
      exit(0);
    } catch (_) {
      if (work != null) await work.delete(recursive: true);
      rethrow;
    } finally {
      busy = false;
    }
  }
}
