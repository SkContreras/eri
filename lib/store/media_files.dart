import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:jiruhub/store/library.dart';
import 'package:path/path.dart' as p;

/// File picker filters are a convenience. Check the container too, including
/// when a previously imported path is reopened. Reject playlists and links.
Future<bool> isLocalVideo(File file) async {
  if (LibraryVideo.local(file.path) == null) return false;
  try {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }
    final bytes = await file.openRead(0, 12).expand((chunk) => chunk).toList();
    if (bytes.length < 12) return false;
    String tag(int offset) => String.fromCharCodes(bytes, offset, offset + 4);
    return switch (p.extension(file.path).toLowerCase()) {
      '.mp4' ||
      '.m4v' ||
      '.mov' => const {'ftyp', 'moov', 'mdat', 'wide', 'free'}.contains(tag(4)),
      '.mkv' || '.webm' => tag(0) == '\x1aE\xdf\xa3',
      '.ogv' => tag(0) == 'OggS',
      '.avi' => tag(0) == 'RIFF' && tag(8) == 'AVI ',
      _ => false,
    };
  } on FileSystemException {
    return false;
  }
}

/// Write only a complete, bounded stream. A failed retry never replaces an
/// existing copy. All temporary files live next to the target for rename.
Future<void> saveVerifiedMovie(
  Stream<List<int>> chunks,
  File target, {
  required int bytes,
  required String digest,
  required void Function(int received) onProgress,
  required bool Function() cancelled,
}) async {
  await target.parent.create(recursive: true);
  final partial = File('${target.path}.part');
  void check() {
    if (cancelled()) throw const HttpException('Cancelled');
  }

  try {
    check();
    if (await FileSystemEntity.type(partial.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      await partial.delete();
    }
    await partial.create(exclusive: true);
    final writer = await partial.open(mode: FileMode.writeOnly);
    var received = 0;
    try {
      await for (final chunk in chunks.timeout(const Duration(seconds: 25))) {
        check();
        received += chunk.length;
        if (received > bytes) {
          throw const FormatException('Unexpected video size');
        }
        await writer.writeFrom(chunk);
        onProgress(received);
      }
      await writer.flush();
    } finally {
      await writer.close();
    }
    check();
    if (received != bytes ||
        (await sha256.bind(partial.openRead()).first).toString() != digest) {
      throw const FormatException('Video integrity check failed');
    }
    check();
    partial.renameSync(target.path);
  } finally {
    if (await partial.exists()) await partial.delete();
  }
}

/// There is deliberately no download(String url) interface. The external
/// identifier only selects a compiled, individually licensed original.
class StoreFiles {
  StoreFiles(this._directory);
  final Directory _directory;
  HttpClient? _client;
  Future<File>? _active;

  File _cached(OpenAnimation film) =>
      File(p.join(_directory.path, film.filename));

  Future<File?> playable(LibraryVideo item) async {
    final film = item.film;
    final file = film == null ? File(item.path!) : _cached(film);
    if (!await isLocalVideo(file)) return null;
    if (film != null &&
        (await file.length() != film.bytes ||
            (await sha256.bind(file.openRead()).first).toString() !=
                film.sha256)) {
      return null;
    }
    return file;
  }

  Future<File> download(OpenAnimation film, void Function(int) onProgress) {
    if (_active != null) throw StateError('Download in progress');
    final client = _client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent =
          'Sameeri/1.0 (https://github.com/SkContreras/eri; Open animation)';
    return _active = _download(client, film, onProgress).whenComplete(() {
      client.close(force: true);
      _client = null;
      _active = null;
    });
  }

  Future<File> _download(
    HttpClient client,
    OpenAnimation film,
    void Function(int) progress,
  ) async {
    final request = await client
        .getUrl(film.media)
        .timeout(const Duration(seconds: 25));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 25));
    if (response.statusCode != HttpStatus.ok ||
        response.contentLength != -1 && response.contentLength != film.bytes) {
      throw const HttpException('Unexpected video response');
    }
    final target = _cached(film);
    await saveVerifiedMovie(
      response,
      target,
      bytes: film.bytes,
      digest: film.sha256,
      onProgress: progress,
      cancelled: () => _client != client,
    );
    return target;
  }

  Future<void> cancel() async {
    _client?.close(force: true);
    _client = null;
    try {
      await _active;
    } catch (_) {
      // The initiating UI handles transfer errors.
    }
  }

  /// A user-owned path never participates in deletion, even for a corrupt
  /// profile. Only the three private copies and their partials are managed.
  Future<void> removeCopy(OpenAnimation film) async {
    final target = _cached(film);
    for (final file in [target, File('${target.path}.part')]) {
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> clearCopies() async {
    await cancel();
    for (final film in OpenAnimation.values) {
      await removeCopy(film);
    }
  }
}
