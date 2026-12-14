import 'dart:async';
import 'dart:convert';

import 'package:jiruhub/models/extension.dart';

/// Limit the copy sent to the inspector. Never truncate the extension's data.
class ExtensionDiagnostics {
  static const maxLogs = 200, maxRequests = 64;
  static const maxBody = 16384, maxText = 4096;
  static const _marker = '… [truncated]';
  final logs = <ExtensionLog>[];
  final requests = <String, ExtensionNetworkLog>{};

  static String preview(String value, [int limit = maxText]) {
    if (value.length <= limit) return value;
    var end = limit - _marker.length;
    if ((value.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
    return value.substring(0, end) + _marker;
  }

  static Map<String, String>? _headers(Map<String, dynamic>? data) {
    if (data == null) return null;
    final result = <String, String>{};
    var remaining = maxText;
    for (final entry in data.entries.take(32)) {
      final key = preview(entry.key, 128);
      remaining -= key.length;
      if (remaining < 32) break;
      final sensitive = const {
        'authorization',
        'proxy-authorization',
        'cookie',
        'set-cookie',
        'x-api-key',
      }.contains(key.toLowerCase());
      final value = sensitive
          ? '[redacted]'
          : preview('${entry.value}', remaining);
      result[key] = value;
      remaining -= value.length;
    }
    return result;
  }

  static ExtensionNetworkLog snapshot(ExtensionNetworkLog log) =>
      ExtensionNetworkLog(
        extension: log.extension,
        url: preview(log.url),
        method: preview(log.method, 64),
        requestHeaders: _headers(log.requestHeaders),
        responseHeaders: _headers(log.responseHeaders),
        requestBody: log.requestBody == null ? null : preview(log.requestBody!),
        responseBody: log.responseBody == null
            ? null
            : preview(log.responseBody!, maxBody),
        statusCode: log.statusCode,
        queueUs: log.queueUs,
        durationUs: log.durationUs,
        httpUs: log.httpUs,
        decodeUs: log.decodeUs,
        failure: log.failure == null ? null : preview(log.failure!),
      );

  /// Never serialize the inspector snapshot for sharing. Even the path,
  /// method, error text, and custom package name can contain private data.
  static String report(Iterable<ExtensionNetworkLog> rows) {
    final sources = <String, int>{};
    return const JsonEncoder.withIndent('  ').convert({
      'format': 'sameeri-network-v1',
      'requests': [
        for (final row in rows.take(maxRequests))
          {
            'source': sources.putIfAbsent(
              row.extension.package,
              () => sources.length + 1,
            ),
            'method':
                const {
                  'GET',
                  'POST',
                  'HEAD',
                  'PUT',
                  'PATCH',
                  'OPTIONS',
                  'DELETE',
                }.contains(row.method.toUpperCase())
                ? row.method.toUpperCase()
                : 'OTHER',
            'status': row.statusCode,
            'failed': row.failure != null || (row.statusCode ?? 0) >= 400,
            'queueUs': row.queueUs,
            'httpUs': row.httpUs,
            'decodeUs': row.decodeUs,
            'durationUs': row.durationUs,
          },
      ],
    });
  }

  void add(ExtensionLog log) {
    if (logs.length >= maxLogs) logs.removeAt(0);
    logs.add(log);
  }

  void update(String key, ExtensionNetworkLog row) {
    if (!requests.containsKey(key) && requests.length >= maxRequests) {
      requests.remove(requests.keys.first);
    }
    requests[key] = row;
  }
}

/// One queue per inspector, with at most one outstanding call per method.
/// A late response from an old window cannot complete a new request.
class InspectorCalls {
  InspectorCalls({this.timeout = const Duration(seconds: 25)});
  final Duration timeout;
  final _queue = <Map<String, dynamic>>[];
  final _pending = <String, Completer<Object?>>{};
  final _methods = <String>{};
  int _sequence = 0;
  bool _closed = false;

  Future<Object?> call(String method, [Object? arguments]) async {
    if (_closed || !_methods.add(method)) return null;
    final key = '${++_sequence}';
    final result = _pending[key] = Completer<Object?>();
    _queue.add({'key': key, 'method': method, 'arguments': arguments});
    try {
      return await result.future.timeout(timeout, onTimeout: () => null);
    } finally {
      _pending.remove(key);
      _queue.removeWhere((row) => row['key'] == key);
      _methods.remove(method);
    }
  }

  List<Map<String, dynamic>> take() {
    final calls = _queue.toList();
    _queue.clear();
    return calls;
  }

  void resolve(Object? key, Object? value) {
    _pending.remove(key)?.complete(value);
  }

  void close() {
    _closed = true;
    _queue.clear();
    for (final result in _pending.values) {
      result.complete(null);
    }
    _pending.clear();
  }
}
