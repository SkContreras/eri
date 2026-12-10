import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:webview_core/webview_core.dart';
import 'preview_diagnostics.dart';

/// Compatibility adapter for the pinned webview_core 1.1.0 release/profile
/// build. Upstream skips channel registration when debugBindingType is null.
/// Only ERI-owned preview controllers register here; debug uses upstream.
class DesktopReleaseWebViewEvents {
  static const _channel = MethodChannel('com.infradise.webview_core');
  static final _controllers = <int, WebViewController>{};
  static bool _installed = false;

  static void register(WebViewController controller) {
    if (kDebugMode || !(Platform.isLinux || Platform.isWindows)) return;
    _controllers[controller.controllerId] = controller;
    if (_installed) return;
    _channel.setMethodCallHandler(dispatch);
    _installed = true;
    PreviewDiagnostics.trace(PreviewTraceStage.releaseEventHandler);
  }

  static void unregister(int id) {
    _controllers.remove(id);
  }

  // Unknown controllers and malformed navigation requests fail closed.
  static Future<Object?> dispatch(MethodCall call) async {
    final args = call.arguments;
    final navigation = call.method == 'onNavigationRequest';
    if (args is! Map<Object?, Object?>) return navigation ? false : null;
    final id = args['controllerId'];
    if (id is! int) return navigation ? false : null;
    final controller = _controllers[id];
    if (controller == null || controller.isDisposed) {
      return navigation ? false : null;
    }
    PreviewDiagnostics.trace(PreviewTraceStage.nativeEventReceived,
      nativeMethod: call.method, progress: args['progress'] is int ? args['progress'] as int : null);
    switch (call.method) {
      case 'onViewCreated':
        controller.handleViewCreated(id);
        break;
      case 'onPageStarted':
        controller.handlePageStarted(id, args['url'] is String ? args['url'] as String : '');
        break;
      case 'onPageFinished':
        controller.handlePageFinished(id, args['url'] is String ? args['url'] as String : '');
        break;
      case 'onUrlChange':
        controller.handleUrlChange(id, args['url'] is String ? args['url'] as String : null);
        break;
      case 'onProgress':
        final progress = args['progress'];
        if (progress is int) controller.handleProgress(id, progress.clamp(0, 100).toInt());
        break;
      case 'onNavigationRequest':
        final url = args['url'];
        final main = args['isMainFrame'];
        if (url is! String || main is! bool) return false;
        try {
          return await controller.handleNavigationRequest(id,
            NavigationRequest(url: url, isMainFrame: main));
        } catch (_) { return false; }
      case 'onWebResourceError':
        final code = args['errorCode'];
        final main = args['isForMainFrame'];
        controller.handleWebResourceError(id, WebResourceError(
          errorCode: code is int ? code : -1,
          description: 'Native WebView resource error',
          errorType: WebResourceErrorType.unknown,
          isForMainFrame: main is bool ? main : null,
          url: args['url'] is String ? args['url'] as String : null,
        ));
        break;
      case 'onJavaScriptMessage':
        final channel = args['channel'];
        final message = args['message'];
        if (channel == 'SameeriPreview' && message is String && message.length <= 1024) {
          controller.handleJavaScriptMessage(id, 'SameeriPreview', message);
        }
        break;
    }
    return null;
  }
}
