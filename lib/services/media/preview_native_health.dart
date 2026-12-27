import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/utils/log.dart';
import 'preview_circuit_breaker.dart';

/// Separate from both the JavaScript bridge and webview_core's generic
/// onViewCreated, which may fire as soon as a texture ID is allocated.
enum NativeStage {
  graphicsInit, registerTexture, environment, capture, controller,
  deviceLost, frame, sharedTexture, resize, gpuExited, rendererExited,
  rendererUnresponsive, browserExited, webkitExited, playbackProgress, nativeWait, htmlLoad, bridgeWait, acknowledge,
}

class PreviewNativeHealth {
  PreviewNativeHealth(this.id, this.onReady, this.onFailure,
      {PreviewCircuitBreaker? circuit, this.probeRenderer})
      : _circuit = circuit ?? PreviewCircuitBreaker.shared;

  static const _channel = MethodChannel('sameeri/preview_health');
  static final _instances = <int, PreviewNativeHealth>{};
  final int id;
  final void Function() onReady;
  final void Function(TrailerError) onFailure;
  final PreviewCircuitBreaker _circuit;
  final Future<bool> Function()? probeRenderer;
  bool _probing = false;
  bool _ready = false;
  bool _failed = false;

  void attach() {
    if (_instances.isEmpty) _channel.setMethodCallHandler(dispatch);
    _instances[id] = this;
  }

  void detach() {
    if (identical(_instances[id], this)) _instances.remove(id);
    if (_instances.isEmpty) _channel.setMethodCallHandler(null);
  }

  static Future<void> dispatch(MethodCall call) async {
    final args = call.arguments;
    if (args is! Map || args['controllerId'] is! int) return;
    final target = _instances[args['controllerId']];
    if (target == null || target._failed) return;
    if (call.method == 'ready') {
      if (!target._ready) {
        target._ready = true;
        target.onReady();
      }
      return;
    }
    if (call.method != 'failure' || args['status'] is! int) return;
    final stage = NativeStage.values.asNameMap()[args['stage']];
    if (stage == null) return;
    if (stage == NativeStage.rendererUnresponsive) {
      if (target._probing) return;
      target._probing = true;
      var responsive = false;
      try {
        responsive = await target.probeRenderer?.call()
            .timeout(const Duration(seconds: 3)) ?? false;
      } catch (_) {
        // A closed or unresponsive renderer cannot answer the liveness probe.
      } finally {
        target._probing = false;
      }
      if (responsive || target._failed || !identical(_instances[target.id], target)) return;
      target._fail(stage, const TrailerError(TrailerErrorKind.infrastructure,
        code: 'nativeTimeout'), args['status'] as int);
      return;
    }
    final kind = switch (stage) {
      NativeStage.environment || NativeStage.controller ||
      NativeStage.rendererExited || NativeStage.browserExited ||
      NativeStage.webkitExited => TrailerErrorKind.infrastructure,
      _ => TrailerErrorKind.graphics,
    };
    final code = _processStage(stage) ? 'processExited' : 'nativeCreation';
    target._fail(stage, TrailerError(kind, code: code), args['status'] as int);
  }

  void timeout(NativeStage stage) {
    if (stage == NativeStage.nativeWait || stage == NativeStage.playbackProgress) {
      _fail(stage, const TrailerError(TrailerErrorKind.infrastructure, code: 'nativeTimeout'), null);
    } else {
      _report(stage, null);
    }
  }

  void _fail(NativeStage stage, TrailerError error, int? status) {
    if (_failed) return;
    _failed = true;
    // Also protect the gap between two uses of a retained surface and the
    // music host, where a featured player listener may not be subscribed.
    _circuit.failure(TrailerSource.youtube, error);
    _report(stage, status);
    onFailure(error);
  }

  static bool _processStage(NativeStage stage) => const {
    NativeStage.gpuExited, NativeStage.rendererExited,
    NativeStage.browserExited, NativeStage.webkitExited, NativeStage.rendererUnresponsive,
  }.contains(stage);

  void _report(NativeStage stage, int? status) {
    logger.warning('[Preview] ${jsonEncode(<String, Object>{
      'event': 'nativeFailure', 'stage': stage.name, 'controller': id,
      if (status == null) 'timeout': true,
      if (status != null && _processStage(stage)) 'processReason': status,
      if (status != null && !_processStage(stage))
        'hresult': '0x${status.toUnsigned(32).toRadixString(16).padLeft(8, '0')}',
    })}');
  }
}
