import 'dart:convert';

import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';

/// Hover reads are local and decorative. They never supply playback URLs,
/// history, bindings or permissions to the controller.
abstract final class DetailPreviewCache {
  static final _entries = <(ExtensionService, String),
      ({DateTime at, ExtensionDetail detail, String raw})>{};
  static final _pending = <(ExtensionService, String)>{};

  static Future<void> warm(String package, String url) async {
    final runtime = ExtensionUtils.runtimes[package];
    if (runtime == null || runtime.extension.type != ExtensionType.bangumi ||
        runtime.extension.nsfw || _pending.length >= 2) return;
    final key = (runtime, url);
    if (peek(runtime, url) != null || !_pending.add(key)) return;
    try {
      final row = await DatabaseService.getJiruHubDetail(package, url);
      if (row == null || row.data.length > 65536 ||
          !identical(runtime, ExtensionUtils.runtimes[package])) return;
      final data = jsonDecode(row.data);
      if (data is! Map<String, dynamic>) return;
      final parsed = ExtensionDetail.fromJson(data);
      if (_entries.length >= 6) _entries.remove(_entries.keys.first);
      _entries[key] = (at: DateTime.now(), detail: parsed, raw: row.data);
    } catch (_) {
      // Optional read. The normal page load handles errors and stale rows.
    } finally {
      _pending.remove(key);
    }
  }

  static ExtensionDetail? peek(ExtensionService? runtime, String url, {String? raw}) {
    if (runtime == null) return null;
    final key = (runtime, url);
    final entry = _entries[key];
    if (entry == null) return null;
    if ((raw != null && entry.raw != raw) ||
        DateTime.now().difference(entry.at) > const Duration(seconds: 20)) {
      _entries.remove(key);
      return null;
    }
    return entry.detail;
  }
}
