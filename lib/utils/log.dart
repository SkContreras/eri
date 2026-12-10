import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/buffered_log_writer.dart';
import 'package:path/path.dart' as path;

final logger = Logger('Miru');

class MiruLog {
  static final logFilePath = path.join(
    JiruHubDirectory.getDirectory,
    'jiruhub.log',
  );

  static bool _initialized = false;
  static bool _storageReady = false;
  static final _writer = BufferedLogWriter(
    File(logFilePath),
    onError: (error, stack) => debugPrint('Unable to write log: $error'),
  );

  static Future<void> flush() => _writer.flush();

  static void enableFileLogging() => _storageReady = true;

  static void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    Logger.root.level = Level.ALL;
    Logger.root.onRecord.listen((record) {
      final log =
          '${record.loggerName} ${record.level.name} ${record.time}: ${record.message} ${record.error ?? ''} ${record.stackTrace ?? ''}';
      // 如果是开发环境则打印到控制台
      if (kReleaseMode && _storageReady) {
        try {
          writeLogToFile(log);
        } catch (error) {
          debugPrint('Unable to write log: $error');
          debugPrint(log);
        }
        return;
      }

      debugPrint(log);
    });
  }

  // 写入日志到文件
  static void writeLogToFile(String log) {
    if (!_storageReady ||
        JiruHubStorage.getSetting(SettingKey.saveLog) != true) {
      return;
    }
    _writer.add(log);
  }
}
