import 'package:hive/hive.dart';

/// Copy-on-write rows for large progress maps. The original setting remains
/// the single commit point, so existing Hive watchers see a complete snapshot.
/// Small profiles keep the old format and pay for only one Hive frame.
class ProgressSnapshot {
  ProgressSnapshot(this.box, this.key);

  final Box<dynamic> box;
  final String key;
  static const prefix = 'SameeriProgressRowV2:';
  static const _tag = 'progress-v2';
  static const _threshold = 16;

  Object? _manifest;
  Map<Object?, Object?> _rows = const {};
  Map<Object?, int> _ids = const {};
  int _next = 0;

  static bool _split(Object? data) =>
      data is List && data.isNotEmpty && data.first == _tag;

  Object? read() {
    final raw = box.get(key);
    if (!_split(raw)) {
      _reset();
      return raw;
    }
    if (identical(raw, _manifest)) return _rows;
    final header = raw as List;
    if (header.length != 3 || header[1] is! int || header[2] is! List) {
      throw const FormatException('Invalid progress index');
    }
    final ids = <Object?, int>{}, rows = <Object?, Object?>{};
    final next = header[1] as int;
    for (final id in header[2] as List) {
      if (id is! int || id < 0 || id >= next)
        throw const FormatException('Invalid progress ID');
      final row = box.get('$prefix$id');
      if (row is! List || row.length != 2 || ids.containsKey(row.first)) {
        throw const FormatException('Incomplete progress snapshot');
      }
      ids[row.first] = id;
      rows[row.first] = row.last;
    }
    _next = next;
    _ids = ids;
    _manifest = raw;
    return _rows = Map.unmodifiable(rows);
  }

  void _reset() {
    _manifest = null;
    _ids = const {};
    _rows = const {};
    _next = 0;
  }

  /// EpisodeProgressStore serializes writers and copies only edited title
  /// maps. Reusing unchanged references avoids re-encoding other series.
  Future<void> write(Map<Object?, Object?> rows) async {
    read(); // Also refuse to overwrite a broken index.
    if (_manifest == null && rows.length < _threshold) {
      await box.put(key, rows);
      return;
    }
    final frames = <String, dynamic>{};
    final retired = _ids.values.toSet();
    final order = <int>[];
    var next = _next;
    for (final entry in rows.entries) {
      final old = _ids[entry.key];
      if (old != null && identical(_rows[entry.key], entry.value)) {
        order.add(old);
        retired.remove(old);
      } else {
        final id = next++;
        frames['$prefix$id'] = [entry.key, entry.value];
        order.add(id);
      }
    }
    if (frames.isEmpty && retired.isEmpty && _manifest != null) return;
    // Append the index last. An interrupted append can leave unreachable
    // rows, but cannot overwrite a row referenced by the previous index.
    frames[key] = [_tag, next, order];
    await box.putAll(frames);
    _reset();
    if (retired.isNotEmpty)
      await box.deleteAll(retired.map((id) => '$prefix$id').toList());
  }

  Future<void> clear() async {
    await box.delete(key);
    _reset();
    await sweep();
  }

  /// Reclaim rows from an interrupted append or retirement. Never guess
  /// which rows are disposable when the index cannot be verified.
  Future<void> sweep() async {
    read();
    final live = {for (final id in _ids.values) '$prefix$id'};
    final stale = box.keys
        .whereType<String>()
        .where(
          (k) =>
              k.startsWith(prefix) &&
              int.tryParse(k.substring(prefix.length)) != null &&
              !live.contains(k),
        )
        .toList();
    if (stale.isNotEmpty) await box.deleteAll(stale);
  }
}
