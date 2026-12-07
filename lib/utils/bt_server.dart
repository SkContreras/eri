import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/bt_server_provider.dart';
import 'package:jiruhub/controllers/bt_dialog_controller.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:path/path.dart' as path;

class BTServerUtils {
  static Timer? timer;
  static MainController? _monitorOwner;
  static bool _checking = false;
  static int _monitorGeneration = 0;
  static bool _starting = false;
  static Process? _process;

  // 下载 bt-server
  static downloadLatestBTServer({
    Function(int, int)? onReceiveProgress,
  }) async {
    debugPrint("检测最新版本");
    // 获取最新版本
    const url =
        "https://api.github.com/repos/miru-project/bt-server/releases/latest";

    final res = dio.get(url);
    final remoteVersion = (await res).data["tag_name"] as String;
    debugPrint("最新版本: $remoteVersion");
    late String arch;
    late String platform;
    if (Platform.isAndroid) {
      final supportedAbis = androidDeviceInfo.supportedAbis;
      if (supportedAbis.contains("armeabi-v7a")) {
        arch = "armv7a ";
      }
      if (supportedAbis.contains("x86_64")) {
        arch = "amd64";
      }
      if (supportedAbis.contains("arm64-v8a")) {
        arch = "arm64";
      }
      platform = "android";
    }
    if (Platform.isWindows) {
      arch = "amd64.exe";
      platform = "windows";
    }
    if (Platform.isLinux) {
      platform = "linux";
      final architecture = await Process.run('uname', ['-m']);
      if (architecture.stdout.toString().contains("x86_64")) {
        arch = "amd64";
      }
      if (architecture.stdout.toString().contains("arm64") ||
          architecture.stdout.toString().contains("aarch64")) {
        arch = "arm64";
      }
    }

    debugPrint("下载 bt-server $remoteVersion $platform $arch");
    final downloadUrl =
        "https://github.com/miru-project/bt-server/releases/download/$remoteVersion/bt-server-$remoteVersion-$platform-$arch";
    final savePath = JiruHubDirectory.getDirectory;
    await dio.download(
      downloadUrl,
      path.join(savePath, _getBTServerFilename()),
      onReceiveProgress: onReceiveProgress,
    );
  }

  // 启动服务器
  static startServer() async {
    final mainController = Get.find<MainController>();
    final isRunner = mainController.btServerisRunning.value;

    if (isRunner || _starting || _process != null) {
      return;
    }

    final savePath = JiruHubDirectory.getDirectory;
    final btServerPath = path.join(savePath, _getBTServerFilename());

    _starting = true;
    try {
      if (Platform.isWindows) {
        _process = await Process.start(
          btServerPath,
          [],
          workingDirectory: savePath,
        );
      } else {
        // 添加运行权限
        await Process.run("chmod", ["+x", btServerPath]);
        _process = await Process.start(
          btServerPath,
          [],
          workingDirectory: savePath,
        );
        logger.info("bt-server started");
      }
    } catch (e) {
      final error = e.toString();
      if (error.contains("cannot find the file") ||
          error.contains("No such file or directory")) {
        if (Get.isRegistered<BTDialogController>()) {
          Get.find<BTDialogController>().isInstalled.value = false;
        }
      }
      throw StartServerException('Start bt-server failed');
    } finally {
      _starting = false;
    }
    final process = _process;
    if (process != null) {
      process.exitCode.then((_) {
        if (identical(_process, process)) {
          _process = null;
        }
      });
    }
    await checkServer();
  }

  static stopServer() async {
    _process?.kill();
    if (Get.isRegistered<MainController>()) {
      Get.find<MainController>().btServerisRunning.value = false;
    }
  }

  // One monitor per controller; no work tied to rendering frames.
  static Future<void> checkServer() async {
    if (!Get.isRegistered<MainController>()) return;
    final owner = Get.find<MainController>();
    if (!identical(_monitorOwner, owner)) {
      stopMonitoring();
      _monitorOwner = owner;
    }
    if (timer?.isActive == true) return;
    final generation = _monitorGeneration;
    timer = Timer.periodic(const Duration(seconds: 10), (_) {
      _probe(owner, generation);
    });
    await _probe(owner, generation);
  }

  static Future<void> _probe(MainController owner, int generation) async {
    if (_checking || generation != _monitorGeneration) return;
    _checking = true;
    try {
      if (!await isInstalled()) {
        if (generation == _monitorGeneration) {
          owner.btServerisRunning.value = false;
          owner.btServerVersion.value = '';
        }
        return;
      }
      final version = await BTServerApi.getVersion();
      if (generation != _monitorGeneration) return;
      owner.btServerVersion.value = version;
      owner.btServerisRunning.value = true;
    } catch (_) {
      if (generation == _monitorGeneration) {
        owner.btServerisRunning.value = false;
        owner.btServerVersion.value = '';
      }
    } finally {
      _checking = false;
    }
  }

  static void stopMonitoring([MainController? owner]) {
    if (owner != null && !identical(owner, _monitorOwner)) return;
    _monitorGeneration++;
    timer?.cancel();
    timer = null;
    _monitorOwner = null;
  }

  // 检查更新
  static Future<String> getRemoteVersion() async {
    try {
      const url =
          "https://api.github.com/repos/miru-project/bt-server/releases/latest";
      final res = dio.get(url);
      final remoteVersion = (await res).data["tag_name"] as String;
      return remoteVersion.replaceFirst("v", '');
    } catch (e) {
      return Get.find<MainController>().btServerVersion.value;
    }
  }

  // 卸载 bt-server
  static Future<void> uninstall() async {
    stopServer();
    final savePath = JiruHubDirectory.getDirectory;
    final btServerPath = path.join(savePath, _getBTServerFilename());
    await File(btServerPath).delete();
  }

  static Future<bool> isInstalled() async {
    final savePath = JiruHubDirectory.getDirectory;
    final btServerPath = path.join(savePath, _getBTServerFilename());
    return File(btServerPath).existsSync();
  }

  // 获取 bt-server 可执行文件名
  static String _getBTServerFilename() {
    if (Platform.isWindows) {
      return "btserver.exe";
    }
    return "btserver";
  }
}

class StartServerException implements Exception {
  final String message;
  StartServerException(this.message);
  @override
  String toString() {
    return message;
  }
}
