import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:path/path.dart' as p;

typedef CharacterModelFile = ({
  String name,
  String remote,
  int bytes,
  String digest,
});

/// Optional, user-initiated download. This client has no access to the account,
/// playback cookies or input PNG. Pin both files to the same model revision.
class CharacterModelStore {
  CharacterModelStore(this.directory, {this.files = camie, this.adapter});

  static const _base =
      'https://huggingface.co/Smashinfries/camie-tagger-v2-onnx-mobile/'
      'resolve/1142d36ad29ad856fac9de7d1ebe2463eb6cabdc/';
  static const camie = <CharacterModelFile>[
    (
      name: 'camie.onnx',
      remote: 'camie-tagger-v2-quint8-mobile.onnx',
      bytes: 205830558,
      digest:
          'd3975e62f8995a629fde213988b188bffed0c5adb89897a5c1c35fcd72143b66',
    ),
    (
      name: 'tags.json',
      remote: 'tags.json',
      bytes: 3919438,
      digest:
          'e945dbdd287f55d8f3320b727bcb1ccbef928d964eeb004f0a6f53b2da164d57',
    ),
  ];

  final Directory directory;
  final List<CharacterModelFile> files;
  final HttpClientAdapter? adapter;
  bool _writing = false;
  File _file(String name) => File(p.join(directory.path, name));
  File get model => _file(files.first.name);
  File get labels => _file(files.last.name);
  int get size => files.fold(0, (n, file) => n + file.bytes);

  /// Fast presence check for opening the page. Both files are authenticated
  /// again before inference, even when copied into place manually.
  bool get installed {
    try {
      return files.every((spec) {
        final file = _file(spec.name);
        return FileSystemEntity.typeSync(file.path, followLinks: false) ==
                FileSystemEntityType.file &&
            file.lengthSync() == spec.bytes;
      });
    } on FileSystemException {
      return false;
    }
  }

  static Future<bool> _verified(String path, String expected) => Isolate.run(
    () async =>
        (await sha256.bind(File(path).openRead()).first).toString() == expected,
  );

  static bool _allowed(Uri uri) =>
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      uri.port == 443 &&
      (uri.host == 'huggingface.co' || uri.host.endsWith('.hf.co'));

  Future<Stream<List<int>>> _stream(
    Dio client,
    CharacterModelFile spec,
    CancelToken token,
  ) async {
    var uri = Uri.parse('$_base${spec.remote}');
    for (var i = 0; i < 5 && _allowed(uri); i++) {
      checkSceneCancellation(token);
      final response = await client.getUri<ResponseBody>(
        uri,
        cancelToken: token,
      );
      final stream = response.data?.stream;
      if (stream == null) break;
      if (response.statusCode == 200) return stream;
      await stream.listen((_) {}).cancel();
      final location = response.headers['location']?.firstOrNull;
      if (location == null ||
          !const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        break;
      }
      uri = uri.resolve(location);
    }
    throw const SceneLookupFailure('modelDownload');
  }

  Future<void> install(
    CancelToken token,
    void Function(int received, int total) progress,
  ) async {
    checkSceneCancellation(token);
    if (_writing) throw const SceneLookupFailure('busy');
    _writing = true;
    final client = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 45),
        followRedirects: false,
        maxRedirects: 0,
        responseType: ResponseType.stream,
        validateStatus: (code) => code != null,
      ),
    );
    if (adapter != null) client.httpClientAdapter = adapter!;
    Directory? staging;
    try {
      await directory.create(recursive: true);
      staging = await directory.createTemp('.download-');
      var received = 0;
      final total = size;
      progress(0, total);
      final replacements = <CharacterModelFile>[];
      for (final spec in files) {
        checkSceneCancellation(token);
        // If only the label file needs repair, don't download 196 MiB again.
        final current = _file(spec.name);
        if (await FileSystemEntity.type(current.path, followLinks: false) ==
                FileSystemEntityType.file &&
            await current.length() == spec.bytes &&
            await _verified(current.path, spec.digest)) {
          received += spec.bytes;
          progress(received, total);
          continue;
        }
        checkSceneCancellation(token);
        final file = File(p.join(staging.path, spec.name));
        final stream = await _stream(client, spec, token);
        var length = 0;
        // Await each write for backpressure and close even on a bad chunk.
        final sink = await file.open(mode: FileMode.write);
        try {
          await for (final chunk in stream.timeout(
            const Duration(seconds: 45),
          )) {
            checkSceneCancellation(token);
            length += chunk.length;
            if (length > spec.bytes) {
              throw const SceneLookupFailure('modelIntegrity');
            }
            await sink.writeFrom(chunk);
            progress(received + length, total);
          }
        } finally {
          await sink.close();
        }
        checkSceneCancellation(token);
        if (length != spec.bytes || !await _verified(file.path, spec.digest)) {
          throw const SceneLookupFailure('modelIntegrity');
        }
        received += length;
        replacements.add(spec);
      }
      checkSceneCancellation(token);
      // Only publish complete files after both digests passed. The model is
      // replaced last so a fresh installation can never load partial weights.
      for (final spec in replacements.reversed) {
        await File(
          p.join(staging.path, spec.name),
        ).rename(_file(spec.name).path);
      }
    } catch (error) {
      checkSceneCancellation(token);
      if (error is SceneLookupFailure) rethrow;
      if (error is FileSystemException) {
        throw const SceneLookupFailure('modelStorage');
      }
      throw const SceneLookupFailure('modelDownload');
    } finally {
      _writing = false;
      client.close(force: true);
      if (staging != null) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException {
          // A cleanup failure must not change a successful install into a retry.
        }
      }
    }
  }

  Future<void> remove() async {
    if (_writing) throw const SceneLookupFailure('busy');
    try {
      for (final spec in files) {
        final file = _file(spec.name);
        if (await FileSystemEntity.type(file.path, followLinks: false) ==
            FileSystemEntityType.file) {
          await file.delete();
        }
      }
    } on FileSystemException {
      throw const SceneLookupFailure('modelStorage');
    }
  }
}
