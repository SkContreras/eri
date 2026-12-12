import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/services/extension_diagnostics.dart';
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

  Timer? _pollTimer;
  bool _changing=false;
  int? _polling;
  DiscoverCancellation? _command;
  void _cancelCommand() {
    final current = _command;
    _command = null;
    current?.cancel();
  }
  bool _current(int id)=>!isClosed&&extensionLogWindowId.value==id;

  Future<void> toggleExtensionLogWindow(bool open) async {
    if(_changing||open==(extensionLogWindowId.value!=-1))return;
    _changing=true;
    try{
      if(open){
        final window=await DesktopMultiWindow.createWindow(jsonEncode({'name':'debug'}));
        try{
          await window.center();
          await window.setTitle('ERI extension debug');
          await window.show();
          if(isClosed){await window.close();return;}
          final id=window.windowId;
          extensionLogWindowId.value=id;
          _pollTimer?.cancel();
          _pollTimer=Timer.periodic(const Duration(milliseconds:600),(_)=>unawaited(_poll(id)));
        }catch(_){
          try{await window.close();}catch(_){}
          rethrow;
        }
      }else{
        final id=extensionLogWindowId.value;
        if(id<0)return;
        await WindowController.fromWindowId(id).close();
        _clear(id);
      }
    }finally{_changing=false;}
  }

  void _clear(int id){
    if(extensionLogWindowId.value!=id)return;
    _pollTimer?.cancel();_pollTimer=null;
    extensionLogWindowId.value=-1;
    _cancelCommand();
  }

  Future<void> _poll(int id)async{
    if(!_current(id)||_polling!=null||_changing)return;
    _polling=id;
    try{
      await _handleMethods(id);
    }catch(_){if(_current(id))_clear(id);}
    finally{if(_polling==id)_polling=null;}
  }

  @override
  void onClose(){
    _pollTimer?.cancel();
    final id=extensionLogWindowId.value;
    if(id>=0){
      _clear(id);
      unawaited(WindowController.fromWindowId(id).close().catchError((Object _){}));
    }
    super.onClose();
  }

  // 返回执行结果
  Future<void> _invokeMethodResult(int id,String methodKey, dynamic result) async {
    if(!_current(id))return;
    await DesktopMultiWindow.invokeMethod(
      id,
      "result",
      {
        "key": methodKey,
        "result": result,
      },
    ).timeout(const Duration(seconds: 3));
  }

  // 获取方法列表
  Future<List<Map<Object?, Object?>>> _getMethods(int id) async {
    final Object? methods = await DesktopMultiWindow.invokeMethod(
      id,
      "getMethods",
    ).timeout(const Duration(seconds: 3));

    if (methods is! List<Object?>) return [];
    return methods.whereType<Map<Object?, Object?>>().toList();
  }

  // 处理待执行的方法
  Future<void> _handleMethods(int id) async {
    final methods = await _getMethods(id);
    for (final call in methods) {
      if(!_current(id))return;
      final key = call["key"];
      if (key is! String) continue;
      if (call["method"] == "getInstalledExtensions") {
        await _invokeMethodResult(id,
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
          final command = _command = DiscoverCancellation();
          const deadline = Duration(seconds: 20);
          late final String result;
          try {
            result = await command.run(() => extension.runExtension(() async {
              final runtime = extension.runtime;
              final jsResult = await runtime.handlePromise(
                await runtime.evaluateAsync('stringify(()=>{return $method})'),
                timeout: deadline,
              );
              return ExtensionDiagnostics.preview(
                jsResult.stringResult, ExtensionDiagnostics.maxBody,
              );
            })).timeout(deadline, onTimeout: () {
              final error = TimeoutException('Inspector command timed out', deadline);
              command.cancel(error);
              throw error;
            });
          } finally {
            if (identical(_command, command)) _command = null;
          }
          await _invokeMethodResult(id,
            key,
            result,
          );
        } catch (e) {
          await _invokeMethodResult(id,
            key,
            ExtensionDiagnostics.preview(e.toString()),
          );
        }
      }
    }
  }
}
