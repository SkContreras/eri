import 'package:flutter/foundation.dart';
import 'dart:io';
import 'package:dio/dio.dart';
import 'preview_diagnostics.dart';

/// Provider-local cooldown, without sleeping in the resolver's single queue.
class TrailerProviderBackoff {
  TrailerProviderBackoff({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  static final shared = TrailerProviderBackoff();
  final DateTime Function() _clock;
  final _until = <PreviewDiagnosticProvider, DateTime>{};
  static const fallback = Duration(minutes: 1);

  DateTime? retryAt(PreviewDiagnosticProvider provider) {
    final until = _until[provider];
    return until != null && _clock().isBefore(until) ? until : null;
  }

  @visibleForTesting
  void clearForTesting(PreviewDiagnosticProvider provider) => _until.remove(provider);

  bool allows(PreviewDiagnosticProvider provider) => retryAt(provider) == null;

  static Duration retryDelay(String? header, DateTime now) {
    final text = header?.trim();
    if (text == null || text.isEmpty) return fallback;
    final seconds = int.tryParse(text);
    if (seconds != null && seconds >= 0 && seconds <= 315360000) {
      return Duration(seconds: seconds);
    }
    try {
      final date = HttpDate.parse(text);
      final delay = date.difference(now);
      return delay.isNegative ? Duration.zero : delay;
    } catch (_) { return fallback; }
  }

  void note429(PreviewDiagnosticProvider provider, String? header) {
    final now = _clock();
    final delay = retryDelay(header, now);
    final until = now.add(delay > Duration.zero ? delay : const Duration(seconds: 1));
    if (_until[provider] == null || until.isAfter(_until[provider]!)) {
      _until[provider] = until;
    }
    PreviewDiagnostics.record(PreviewDiagnosticEvent.providerLimited, provider:provider);
  }

  Future<T> request<T>(PreviewDiagnosticProvider provider, Future<T> Function() call) async {
    if (!allows(provider)) throw const ProviderCoolingDown();
    try { return await call(); }
    on DioException catch (e) {
      if (e.response?.statusCode == 429) note429(provider, e.response?.headers.value('retry-after'));
      rethrow;
    }
  }
}

class ProviderCoolingDown implements Exception { const ProviderCoolingDown(); }
