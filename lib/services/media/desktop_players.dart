import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:win32_registry/win32_registry.dart';

/// Resolve the same executable for the settings menu and episode playback.
/// Never try to launch an application to determine if it is installed.
abstract final class DesktopPlayers {
  static bool get supported => Platform.isWindows || Platform.isLinux;
  static Map<String, String> get names => {
    'vlc': 'VLC',
    'mpv': 'mpv',
    if (Platform.isWindows) 'potplayer': 'PotPlayer',
  };

  static const _windowsFiles = {
    'mpv': ['mpv.exe'],
    'vlc': ['vlc.exe'],
    'potplayer': ['PotPlayerMini64.exe', 'PotPlayerMini.exe', 'PotPlayer.exe'],
  };

  static Iterable<String> _appPaths(String name) sync* {
    for (final hive in [RegistryHive.currentUser, RegistryHive.localMachine]) {
      for (final root in [r'SOFTWARE', r'SOFTWARE\WOW6432Node']) {
        RegistryKey? key;
        String? value;
        try {
          key = Registry.openPath(
            hive,
            path: '$root\\Microsoft\\Windows\\CurrentVersion\\App Paths\\$name',
          );
          value = key.getStringValue('', expandPaths: true);
        } on Exception {
          // Many portable players only appear on PATH.
        } finally {
          key?.close();
        }
        if (value != null) yield value;
      }
    }
  }

  static Iterable<String> candidates(
    String player,
    Map<String, String> env, {
    required bool windows,
    required Iterable<String> Function(String) appPaths,
  }) sync* {
    final paths = windows ? p.windows : p.posix;
    bool absolute(String path) => windows
        ? RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path)
        : paths.isAbsolute(path);
    String clean(String value) => value.trim().replaceAll('"', '');
    if (!_windowsFiles.containsKey(player)) return;
    final files = windows ? _windowsFiles[player]! : [player];
    if (windows) {
      for (final file in files) {
        for (final entry in appPaths(file)) {
          final path = clean(entry);
          if (absolute(path) &&
              paths.basename(path).toLowerCase() == file.toLowerCase()) {
            yield path;
          }
        }
      }
      final folders = switch (player) {
        'vlc' => [r'VideoLAN\VLC'],
        'potplayer' => [r'DAUM\PotPlayer', 'PotPlayer'],
        _ => ['mpv'],
      };
      final local = env['LOCALAPPDATA'];
      for (final root in {
        env['ProgramW6432'],
        env['ProgramFiles'],
        env['ProgramFiles(x86)'],
        if (local != null) paths.join(local, 'Programs'),
      }.whereType<String>().where(absolute)) {
        for (final folder in folders) {
          for (final file in files) {
            yield paths.join(root, folder, file);
          }
        }
      }
    }
    // Ignore empty/relative PATH entries and never use shell scripts on Windows.
    final path = env['PATH'] ?? env['Path'] ?? '';
    for (final dir
        in path.split(windows ? ';' : ':').map(clean).where(absolute)) {
      for (final file in files) {
        yield paths.join(dir, file);
      }
    }
  }

  static String? _find(String player) {
    if (!names.containsKey(player)) return null;
    for (final path in candidates(
      player,
      Platform.environment,
      windows: Platform.isWindows,
      appPaths: _appPaths,
    )) {
      final stat = FileStat.statSync(path);
      if (stat.type == FileSystemEntityType.file &&
          (Platform.isWindows || stat.mode & 0x49 != 0)) {
        return path;
      }
    }
    return null;
  }

  // Registry and filesystem calls stay off the UI thread. Do not cache misses.
  static Future<Map<String, String>> installed() => Isolate.run(
    () => {
      for (final player in names.keys)
        if (_find(player) case final path?) player: path,
    },
  );

  static Future<String?> executable(String player) async {
    try {
      return await Isolate.run(() => _find(player));
    } on Exception {
      return null;
    }
  }
}
