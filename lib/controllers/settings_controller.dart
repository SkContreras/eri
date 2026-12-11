import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:quickjs_engine/quickjs_engine.dart';
import 'package:get/get.dart';
import 'package:jiruhub/utils/extension.dart';

class SettingsController extends GetxController {
  final contributors = const {
    'SkContreras': 'https://github.com/SkContreras',
    'jephersonRD': 'https://github.com/jephersonRD/JiruHub',
  };
  final extensionLogWindowId = (-1).obs;

  final links = const {'GitHub': 'https://github.com/SkContreras/eri'};

  void toggleExtensionLogWindow(bool open) async {
    if (open && extensionLogWindowId.value == -1) {
      final window = await DesktopMultiWindow.createWindow(jsonEncode({
        "name": 'debug',
      }));
      extensionLogWindowId.value = window.windowId;
      window
        ..center()
        ..setTitle("jiruhub extension debug")
        ..show();

      // 用于检测窗口是否关闭
      Timer.periodic(const Duration(seconds: 1), (timer) async {
        try {
          await DesktopMultiWindow.invokeMethod(
            extensionLogWindowId.value,
            "state",
          );
        } catch (e) {
          extensionLogWindowId.value = -1;
          timer.cancel();
        }
      });
      // 轮询带执行的方法并执行方法
      Timer.periodic(const Duration(milliseconds: 500), (timer) async {
        if (extensionLogWindowId.value == -1) {
          timer.cancel();
          return;
        }
        await _handleMethods();
      });

      return;
    }
    WindowController.fromWindowId(extensionLogWindowId.value).close();
    extensionLogWindowId.value = -1;
  }

  // 返回执行结果
  _invokeMethodResult(String methodKey, dynamic result) async {
    await DesktopMultiWindow.invokeMethod(
      extensionLogWindowId.value,
      "result",
      {
        "key": methodKey,
        "result": result,
      },
    );
  }

  // 获取方法列表
  Future<List<Map<Object?, Object?>>> _getMethods() async {
    final Object? methods = await DesktopMultiWindow.invokeMethod(
      extensionLogWindowId.value,
      "getMethods",
    );

    if (methods is! List<Object?>) return [];
    return methods.whereType<Map<Object?, Object?>>().toList();
  }

  // 处理待执行的方法
  Future<void> _handleMethods() async {
    final methods = await _getMethods();
    for (final call in methods) {
      final key = call["key"];
      if (key is! String) continue;
      if (call["method"] == "getInstalledExtensions") {
        _invokeMethodResult(
          key,
          ExtensionUtils.runtimes.values
              .toList()
              .map((e) => e.extension.toJson())
              .toList(),
        );
      }

      if (call["method"] == "debugExecute") {
        final arguments = call["arguments"];
        try {
          if (arguments is! Map<Object?, Object?> || arguments["method"] is! String) {
            throw const FormatException('Invalid debug arguments');
          }
          final extension = ExtensionUtils.runtimes[arguments["package"]];
          final method = arguments["method"] as String;
          if (extension == null) throw StateError('Extension unavailable');
          final result = await extension.runExtension(() async {
            final runtime = extension.runtime;
            final jsResult = await runtime.handlePromise(
              await runtime.evaluateAsync('stringify(()=>{return $method})'),
            );
            return jsResult.stringResult;
          });
          _invokeMethodResult(
            key,
            result,
          );
        } catch (e) {
          _invokeMethodResult(
            key,
            e.toString(),
          );
        }
      }
    }
  }
}
