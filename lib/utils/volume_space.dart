import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Best-effort native volume query. No shell interpolation of the chosen
/// folder; unsupported environments retain the application quota.
Future<int?> volumeFreeBytes(Directory folder) async {
  Process? process;
  try {
    if (Platform.isLinux || Platform.isAndroid) {
      process = await Process.start(
        Platform.isAndroid ? '/system/bin/df' : 'df',
        ['-Pk', folder.absolute.path],
        runInShell: false,
      );
    } else if (Platform.isWindows) {
      process = await Process.start(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'[System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($env:ERI_DOWNLOAD_ROOT)).AvailableFreeSpace',
        ],
        environment: {'ERI_DOWNLOAD_ROOT': folder.path},
        runInShell: false,
      );
    } else {
      return null;
    }
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.drain<void>();
    final code = await process.exitCode.timeout(const Duration(seconds: 3));
    final value = await stdout;
    await stderr;
    if (code != 0) return null;
    if (Platform.isWindows) return int.tryParse(value.trim());
    final rows = value.trimRight().split('\n');
    final match = RegExp(
      r'\s+\d+\s+\d+\s+(-?\d+)\s+(?:\d+%|-)\s+',
    ).firstMatch(rows.last);
    final available = int.tryParse(match?.group(1) ?? '');
    return available == null ? null : available * 1024;
  } catch (_) {
    process?.kill();
    return null;
  }
}

class InsufficientProfileSpace implements Exception {
  const InsufficientProfileSpace();

  @override
  String toString() =>
      'No hay espacio suficiente en el disco del perfil. Libera espacio y vuelve a abrir Eri. '
      'No necesitas borrar tu biblioteca.';
}

bool diskIsFull(Object error) {
  if (error is InsufficientProfileSpace) return true;
  if (error is! FileSystemException) return false;
  final code = error.osError?.errorCode;
  return Platform.isWindows
      ? code == 112 || code == 39
      : code == 28 || code == 122;
}

/// Isar maps its lock file. On Linux a write to a page without backing
/// space can terminate the process with SIGBUS before Dart can catch it.
/// Leave a small margin for the lock and metadata, not the entire database.
Future<void> checkProfileSpace(
  Directory profile, {
  Future<int?> Function(Directory) probe = volumeFreeBytes,
}) async {
  const margin = 1024 * 1024;
  final available = await probe(profile);
  if (available != null) {
    if (available < margin) throw const InsufficientProfileSpace();
    return;
  }

  // A sandbox may not expose df. Validate a write in a private, temporary
  // subdirectory of the same profile volume and never touch existing files.
  final scratch = await profile.createTemp('.eri-check-');
  try {
    await File(
      '${scratch.path}/probe',
    ).writeAsBytes(Uint8List(margin), flush: true);
  } finally {
    await scratch.delete(recursive: true);
  }
}
