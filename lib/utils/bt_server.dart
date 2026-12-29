import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:get/get.dart';
import 'package:jiruhub/controllers/bt_dialog_controller.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/providers/bt_server_provider.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:path/path.dart' as path;

class BTServerUtils {
  static Timer? timer;
  static MainController? _monitorOwner;
  static Future<void>? _probeTask;
  static int _revision = 0;
  static bool _starting = false;
  static bool _stopping = false;
  static bool _updating = false;
  static Process? _process;

  static String get _filename =>
      Platform.isWindows ? 'btserver.exe' : 'btserver';
  static File get _binary =>
      File(path.join(JiruHubDirectory.getDirectory, _filename));

  static Future<String> _releaseTag() async {
    const url =
        'https://api.github.com/repos/miru-project/bt-server/releases/latest';
    final response = await dio.get<Map<String, dynamic>>(url);
    final tag = response.data?['tag_name'];
    if (tag is! String ||
        !RegExp(r'^[0-9A-Za-z][0-9A-Za-z.+_-]*$').hasMatch(tag)) {
      throw const FormatException('Invalid bt-server release');
    }
    return tag;
  }

  static Future<void> downloadLatestBTServer({
    void Function(int, int)? onReceiveProgress,
  }) async {
    if (_starting || _stopping || _updating || _process != null) {
      throw StateError('BT-Server is busy');
    }
    final arch = switch (Abi.current()) {
      Abi.androidArm => 'armv7a',
      Abi.androidArm64 || Abi.linuxArm64 => 'arm64',
      Abi.androidX64 || Abi.linuxX64 => 'amd64',
      Abi.windowsX64 || Abi.windowsArm64 => 'amd64.exe',
      _ => throw UnsupportedError('Unsupported bt-server platform'),
    };
    _updating = true;
    Directory? staging;
    try {
      final tag = await _releaseTag();
      final url =
          'https://github.com/miru-project/bt-server/releases/download/'
          '$tag/bt-server-$tag-${Platform.operatingSystem}-$arch';
      final target = _binary;
      // Keep the installed executable intact until the transfer completes.
      staging = await target.parent.createTemp('.bt-update-');
      final file = File(path.join(staging.path, _filename));
      final result = await dio.download(
        url,
        file.path,
        onReceiveProgress: onReceiveProgress,
      );
      final size = await file.length();
      final expected = int.tryParse(
        result.headers.value('content-length') ?? '',
      );
      if (result.statusCode != 200 ||
          size == 0 ||
          (expected != null &&
              expected != size &&
              result.headers.value('content-encoding') == null)) {
        throw const FormatException('Incomplete bt-server download');
      }
      await file.rename(target.path);
    } finally {
      _updating = false;
      if (staging != null) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException catch (error) {
          logger.warning(
            'Could not clear bt-server staging (${error.osError?.errorCode})',
          );
        }
      }
    }
  }

  static Future<void> _drain(Stream<List<int>> stream) async {
    try {
      await stream.drain<void>();
    } catch (error) {
      logger.warning('Could not drain bt-server output (${error.runtimeType})');
    }
  }

  static Future<void> startServer() async {
    final owner = Get.find<MainController>();
    if (_updating || _stopping) throw StateError('BT-Server is busy');
    if (owner.btServerisRunning.value || _starting || _process != null) return;

    final target = _binary;
    _starting = true;
    _invalidateProbe();
    try {
      if (!Platform.isWindows) {
        final result = await Process.run('chmod', ['+x', target.path]);
        if (result.exitCode != 0) {
          throw const FileSystemException('chmod failed');
        }
      }
      final process = await Process.start(
        target.path,
        const [],
        workingDirectory: target.parent.path,
      );
      _process = process;
      // Native pipes have finite capacity even if the UI never reads a log.
      unawaited(_drain(process.stdout));
      unawaited(_drain(process.stderr));
      unawaited(
        process.exitCode.then((_) {
          if (identical(_process, process)) {
            _process = null;
            _invalidateProbe();
            if (!_stopping && identical(_monitorOwner, owner)) {
              owner.btServerisRunning.value = false;
              owner.btServerVersion.value = '';
            }
          }
        }),
      );
    } catch (_) {
      if (!await target.exists() && Get.isRegistered<BTDialogController>()) {
        Get.find<BTDialogController>().isInstalled.value = false;
      }
      throw StartServerException('Start bt-server failed');
    } finally {
      _starting = false;
    }
    if (!owner.isClosed) await checkServer();
  }

  static Future<void> stopServer() async {
    if (_starting || _stopping || _updating) {
      throw StateError('BT-Server is busy');
    }
    final process = _process;
    if (process == null) return; // Only stop the instance started by this app.
    _stopping = true;
    _invalidateProbe();
    try {
      process.kill();
      await process.exitCode.timeout(const Duration(seconds: 6));
      if (identical(_process, process)) _process = null;
      if (Get.isRegistered<MainController>()) {
        final owner = Get.find<MainController>();
        owner.btServerisRunning.value = false;
        owner.btServerVersion.value = '';
      }
    } finally {
      _stopping = false;
    }
  }

  static void _invalidateProbe() {
    _revision++;
    _probeTask = null;
  }

  static Future<void> checkServer() async {
    if (!Get.isRegistered<MainController>() || _stopping || _starting) return;
    final owner = Get.find<MainController>();
    if (!identical(_monitorOwner, owner)) {
      stopMonitoring();
      _monitorOwner = owner;
    }
    // Callers must observe the same final status, including during a poll.
    await (_probeTask ??= _probe(owner, _revision));
  }

  static Future<void> _probe(MainController owner, int revision) async {
    bool current() => revision == _revision && !owner.isClosed;
    String? version;
    try {
      final installed = await isInstalled();
      if (!current()) return;
      if (installed) {
        timer ??= Timer.periodic(const Duration(seconds: 10), (_) {
          if (identical(_monitorOwner, owner)) unawaited(checkServer());
        });
        version = await BTServerApi.getVersion();
      } else {
        // Installation and the settings dialog explicitly restart monitoring.
        timer?.cancel();
        timer = null;
      }
    } catch (_) {
      // A stopped server can still be installed.
    } finally {
      if (revision == _revision) _probeTask = null;
      if (current()) {
        owner.btServerVersion.value = version ?? '';
        owner.btServerisRunning.value = version != null;
      }
    }
  }

  static void stopMonitoring([MainController? owner]) {
    if (owner != null && !identical(owner, _monitorOwner)) return;
    _invalidateProbe();
    timer?.cancel();
    timer = null;
    _monitorOwner = null;
  }

  static Future<String> getRemoteVersion() async {
    try {
      return (await _releaseTag()).replaceFirst(RegExp('^v'), '');
    } catch (_) {
      return Get.find<MainController>().btServerVersion.value;
    }
  }

  static Future<void> uninstall() async {
    await stopServer();
    await checkServer();
    if (Get.isRegistered<MainController>() &&
        Get.find<MainController>().btServerisRunning.value) {
      throw StateError('Server is still running');
    }
    await _binary.delete();
    stopMonitoring();
  }

  static Future<bool> isInstalled() => _binary.exists();
}

class StartServerException implements Exception {
  final String message;
  StartServerException(this.message);
  @override
  String toString() => message;
}
