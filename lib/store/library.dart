import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:jiruhub/data/services/episode_progress.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:path/path.dart' as p;

/// Only user-picked local video paths and compiled film IDs are persisted.
/// No server responses, executable source, credentials or arbitrary URLs.
class LibraryVideo {
  const LibraryVideo._({
    this.path,
    this.film,
    this.favorite = false,
    this.progress,
  });

  static const formats = ['mp4', 'm4v', 'mov', 'mkv', 'webm', 'ogv', 'avi'];
  final String? path;
  final OpenAnimation? film;
  final bool favorite;
  final EpisodeProgress? progress;

  static LibraryVideo? local(String path, {p.Context? context}) {
    final fs = context ?? p.context;
    if (!fs.isAbsolute(path) ||
        path.length > 32767 ||
        RegExp(r'[\x00-\x1f]').hasMatch(path) ||
        path.startsWith('//') ||
        path.startsWith(r'\\') ||
        !formats.contains(
          fs.extension(path).toLowerCase().replaceFirst('.', ''),
        )) {
      return null;
    }
    if (fs.style == p.Style.windows &&
        (!RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path) ||
            path.substring(2).contains(':'))) {
      return null;
    }
    return LibraryVideo._(path: fs.normalize(path));
  }

  factory LibraryVideo.open(OpenAnimation film) => LibraryVideo._(film: film);

  String get id => film != null
      ? 'open/${film!.name}'
      : 'local/${p.style == p.Style.windows ? path!.toLowerCase() : path!}';
  String get title => film?.title ?? p.basenameWithoutExtension(path!);
  String get format =>
      p.extension(film?.filename ?? path!).substring(1).toUpperCase();
  bool get inProgress =>
      progress != null && !progress!.completed && progress!.position > 0;

  LibraryVideo withFavorite(bool value) => LibraryVideo._(
    path: path,
    film: film,
    favorite: value,
    progress: progress,
  );
  LibraryVideo withProgress(EpisodeProgress? value) => LibraryVideo._(
    path: path,
    film: film,
    favorite: favorite,
    progress: value,
  );

  Map<String, Object> toJson() => {
    if (path != null) 'path': path!,
    if (film != null) 'film': film!.name,
    'favorite': favorite,
    if (progress != null) 'progress': progress!.toMap(),
  };

  static LibraryVideo? decode(Object? row) {
    if (row is! Map<String, dynamic>) return null;
    final key = row['film'], path = row['path'];
    LibraryVideo? video;
    if (key is String && path == null) {
      final film = OpenAnimation.values.where((f) => f.name == key).firstOrNull;
      if (film != null) video = LibraryVideo.open(film);
    } else if (path is String && key == null) {
      video = local(path);
    }
    return video
        ?.withFavorite(row['favorite'] == true)
        .withProgress(EpisodeProgress.decode(row['progress']));
  }
}

typedef WriteProfile = Future<void> Function(String? data);

class StoreLibrary extends ChangeNotifier {
  StoreLibrary(this._write, {String? data}) {
    if (data == null) return;
    final raw = jsonDecode(data);
    if (raw is! List<dynamic> || raw.length > maxItems) {
      throw const FormatException('Invalid video library');
    }
    for (final row in raw) {
      final item = LibraryVideo.decode(row);
      if (item == null) throw const FormatException('Invalid item');
      _items[item.id] = item;
    }
  }

  static const maxItems = 5000;
  final WriteProfile _write;
  Map<String, LibraryVideo> _items = {};
  Future<void> _tail = Future.value();
  Future<void> get flushed => _tail;
  Iterable<LibraryVideo> get items => _items.values;
  LibraryVideo? byId(String id) => _items[id];

  List<LibraryVideo> get resume {
    final entries = items.where((item) => item.inProgress).toList();
    return entries
      ..sort((a, b) => b.progress!.savedAt.compareTo(a.progress!.savedAt));
  }

  /// Commit in order. A failed write cannot publish a half-saved snapshot or
  /// undo an intervening change (for example, removing a still-closing item).
  Future<void> _change(void Function(Map<String, LibraryVideo>) edit) {
    final next = _tail.then((_) async {
      final updated = Map.of(_items);
      edit(updated);
      if (updated.length > maxItems) throw StateError('Library limit');
      if (mapEquals(updated, _items)) return;
      await _write(
        updated.isEmpty ? null : jsonEncode(updated.values.toList()),
      );
      _items = updated;
      notifyListeners();
    });
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> add(Iterable<LibraryVideo> additions) => _change((rows) {
    for (final item in additions) {
      rows.putIfAbsent(item.id, () => item);
    }
  });

  Future<void> remove(String id) => _change((rows) => rows.remove(id));
  Future<void> clear() => _change((rows) => rows.clear());

  Future<void> toggleFavorite(String id) => _change((rows) {
    final item = rows[id];
    if (item != null) rows[id] = item.withFavorite(!item.favorite);
  });

  Future<void> setProgress(String id, EpisodeProgress? progress) =>
      _change((rows) {
        final item = rows[id];
        if (item != null) rows[id] = item.withProgress(progress);
      });
}
