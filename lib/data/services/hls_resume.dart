part of 'episode_download_transport.dart';

/// A partial VOD is bound to one request, effective playlist URI and exact
/// playlist contents. Neither remote addresses nor headers go in the journal.
class HlsResume {
  String? _identity;
  // Never serialize these. Only a digest computed during this transfer can
  // eliminate a second pass over an unchanged segment at publication.
  final _checked = <String, DownloadFileStamp>{};
  final _files = <String, ({int size, String digest})>{};
  int get bytes => _files.values.fold(0, (sum, file) => sum + file.size);
  bool get hasParts => _files.isNotEmpty;

  // The playlist supplies a count, not a byte length. Only expose a ratio
  // after checking the current playlist and all retained files.
  int _partCount = 0;
  double? get completedFraction =>
      _partCount == 0 ? null : _files.length / _partCount;

  Map<String, Object?>? toCheckpoint() => !hasParts
      ? null
      : {
          'id': _identity,
          'parts': {
            for (final e in _files.entries)
              e.key: [e.value.size, e.value.digest],
          },
        };

  static HlsResume? fromCheckpoint(Object? value) {
    bool hash(Object? s) =>
        s is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(s);
    if (value is! Map || !hash(value['id'])) return null;
    final parts = value['parts'];
    if (parts is! Map ||
        parts.isEmpty ||
        parts.length > EpisodeDownloadTransport._maxSegments + 1) {
      return null;
    }
    final result = HlsResume().._identity = value['id'] as String;
    var total = 0;
    for (final entry in parts.entries) {
      final name = entry.key, row = entry.value;
      if (name is! String ||
          !RegExp(r'^(?:init\.mp4|seg-\d{5}\.(?:ts|m4s))$').hasMatch(name) ||
          row is! List ||
          row.length != 2 ||
          row.first is! int ||
          !hash(row.last)) {
        return null;
      }
      final size = row.first as int;
      if (size <= 0 || size > EpisodeDownloadTransport._segmentLimit) {
        return null;
      }
      total += size;
      if (total > 8 * 1024 * 1024 * 1024) return null;
      result._files[name] = (size: size, digest: row.last as String);
    }
    return result;
  }

  /// Staging belongs only to this job. Never follow a symlink or treat an
  /// interrupted write, a playlist, or a sidecar as a completed segment.
  Future<void> prune(Directory dir) async {
    final found = <String>{};
    await for (final file in dir.list(followLinks: false)) {
      if (file is! File) throw const DownloadFailure('storageError');
      final name = p.basename(file.path);
      if (!EpisodeDownloadTransport.safeFileName(name)) {
        throw const DownloadFailure('storageError');
      }
      if (_files[name]?.size == await file.length()) {
        found.add(name);
      } else {
        await file.delete();
      }
    }
    _files.removeWhere((name, _) => !found.contains(name));
  }

  Future<void> _prepare(
    Directory dir,
    String identity,
    Set<String> names,
    DownloadToken token,
  ) async {
    _partCount = 0;
    _checked.clear();
    if (identity != _identity) _files.clear();
    _identity = identity;
    _files.removeWhere((name, _) => !names.contains(name));
    await prune(dir);
    // Check bytes again after a pause or process restart, even for same-size files.
    for (final name in _files.keys.toList()) {
      token.check();
      final file = File(p.join(dir.path, name));
      final before = downloadFileStamp(await file.stat());
      final digest = await sha256.bind(file.openRead()).first;
      if (digest.toString() != _files[name]!.digest ||
          downloadFileStamp(await file.stat()) != before) {
        _files.remove(name);
        await file.delete();
      } else {
        _checked[name] = before;
      }
    }
    _partCount = names.length;
  }
}
