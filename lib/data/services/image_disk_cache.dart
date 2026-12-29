import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:extended_image/extended_image.dart' show cacheImageFolderName;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Only the hashed network images owned by Eri in extended_image's temp folder.
/// No file IO on a provider build. A cold start can use OS access timestamps
/// (or modification time on filesystems without atime).
abstract final class ImageDiskCache {
  static const maxBytes = 192 * 1024 * 1024, maxFiles = 2000;
  static const idleLimit = Duration(days: 30);
  static final _name = RegExp(r'^image-request-v2-[0-9a-f]{64}$');
  static final _recent = LinkedHashMap<String, int>();
  static bool _running = false, _enabled = false, _dirty = false;
  static Timer? _timer;

  static void start() {
    if (_enabled) return;
    _enabled = true;
    _schedule(const Duration(seconds: 10));
  }

  static String? requested(String? key) {
    if (!_enabled || key == null) return key;
    _recent.remove(key);
    _recent[key] = DateTime.now().millisecondsSinceEpoch;
    if (_recent.length > maxFiles) _recent.remove(_recent.keys.first);
    _schedule(const Duration(minutes: 1));
    return key;
  }

  /// Read only the exact file the public image provider just loaded.
  /// Do not scan the cache or trigger a network request on a miss.
  static Future<String?> cachedPath(String key) async {
    if (!_name.hasMatch(key)) return null;
    final dir = await getTemporaryDirectory();
    return p.join(dir.path, cacheImageFolderName, key);
  }

  static void _schedule(Duration delay) {
    _dirty = true;
    if (_timer != null || _running) return;
    _timer = Timer(delay, () async {
      _timer = null;
      _running = true;
      _dirty = false;
      try {
        final dir = await getTemporaryDirectory();
        await prune(dir, recent: Map.of(_recent));
      } catch (_) {
        // OS cache directories may be unavailable or cleared concurrently.
      } finally {
        _running = false;
        if (_dirty) _schedule(const Duration(minutes: 1));
      }
    });
  }

  static Future<void> prune(
    Directory temp, {
    Map<String, int> recent = const {},
    int byteLimit = maxBytes,
    int fileLimit = maxFiles,
    DateTime? now,
  }) {
    final path = p.join(temp.path, cacheImageFolderName);
    final time = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return Isolate.run(() => _sweep(path, recent, byteLimit, fileLimit, time));
  }

  static void _sweep(
    String path,
    Map<String, int> recent,
    int byteLimit,
    int fileLimit,
    int now,
  ) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.directory)
      return;
    final rows = <({File file, int used, FileStat stat})>[];
    var bytes = 0;
    for (final file in Directory(path).listSync(followLinks: false)) {
      if (file is! File) continue;
      final key = p.basename(file.path);
      if (!_name.hasMatch(key)) continue;
      final stat = file.statSync();
      if (stat.type != FileSystemEntityType.file) continue;
      var used = stat.modified.millisecondsSinceEpoch;
      if (stat.accessed.millisecondsSinceEpoch > used)
        used = stat.accessed.millisecondsSinceEpoch;
      if ((recent[key] ?? 0) > used) used = recent[key]!;
      rows.add((file: file, used: used, stat: stat));
      bytes += stat.size;
    }
    final cutoff = now - idleLimit.inMilliseconds;
    var count = rows.length;
    if (bytes <= byteLimit &&
        count <= fileLimit &&
        rows.every((r) => r.used > cutoff))
      return;
    rows.sort((a, b) => a.used.compareTo(b.used));
    for (final row in rows) {
      if (count <= fileLimit && bytes <= byteLimit && row.used > cutoff) break;
      // Recheck before deleting. Skip changed files and never follow a link.
      try {
        if (FileSystemEntity.typeSync(path, followLinks: false) !=
            FileSystemEntityType.directory)
          return;
        if (FileSystemEntity.typeSync(row.file.path, followLinks: false) !=
            FileSystemEntityType.file)
          continue;
        final current = row.file.statSync();
        if (current.modified != row.stat.modified ||
            current.size != row.stat.size ||
            current.accessed != row.stat.accessed)
          continue;
        row.file.deleteSync();
        count--;
        bytes -= current.size;
      } on FileSystemException {
        continue;
      }
    }
  }
}
