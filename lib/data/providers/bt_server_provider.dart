import 'dart:typed_data';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:jiruhub/services/media/torrent_lease.dart';

class BTServerApi {
  static const baseApi = "http://localhost:3000";
  static final dio = Dio(BaseOptions(
    baseUrl: baseApi,
    connectTimeout: const Duration(seconds: 3),
  ));
  static final _torrentLeases = TorrentLeaseRegistry(
    existing: _registeredTorrents,
    add: addTorrent,
    remove: (hash) async { await removeTorrent(hash); },
  );

  static Future<TorrentLease> acquireTorrent(Uint8List torrent,
      {required bool Function() isActive}) =>
      _torrentLeases.acquire(torrent, isActive: isActive);

  // GET /torrent is the server's documented inventory. If an older server
  // cannot list it, playback still works but automatic deletion is conservative.
  static Future<Set<String>?> _registeredTorrents() async {
    try {
      final data = (await dio.get<Object?>('/torrent', options: Options(
        sendTimeout: const Duration(seconds: 3),
        receiveTimeout: const Duration(seconds: 3),
      ))).data;
      if (data == null) return <String>{};
      if (data is! List) return null;
      final hashes = <String>{};
      for (final row in data) {
        if (row is! Map || row['infoHash'] is! String) return null;
        hashes.add(row['infoHash'] as String);
      }
      return hashes;
    } catch (_) {
      return null;
    }
  }
  static Future<String> getVersion() async {
    final token = CancelToken();
    final timeout = Timer(const Duration(seconds: 4), () => token.cancel());
    try {
      return (await dio.get<String>("/version", options: Options(
      sendTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
    ), cancelToken: token)).data!;
    } finally {
      timeout.cancel();
    }
  }

  static Future<String> addTorrent(Uint8List torrent) async {
    final token = CancelToken();
    // Cancel the actual HTTP operation so a stalled registration cannot hold
    // the shared lease queue forever. With no returned hash, ownership remains
    // unknown and cleanup must not guess which server entry to remove.
    final deadline = Timer(const Duration(seconds: 10),
      () => token.cancel('Torrent registration timed out'));
    try {
      return (await dio.post<Map<String, dynamic>>("/torrent",
              data: torrent,
              cancelToken: token,
              options: Options(
                sendTimeout: const Duration(seconds: 5),
                receiveTimeout: const Duration(seconds: 10),
                headers: {
                  "Content-Type": "application/x-bittorrent",
                  "Content-Length": torrent.length,
                },
              )))
          .data!["infoHash"] as String;
    } finally {
      deadline.cancel();
    }
  }

  static Future<String> removeTorrent(String infoHash) async {
    return (await dio.delete<String>("/torrent/$infoHash", options: Options(
      sendTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    ))).data ?? '';
  }

  static Future<List<String>> getFileList(String infoHash, {CancelToken? cancelToken}) async {
    final fileList = (await dio.get<Map<String, dynamic>>("/torrent/$infoHash", cancelToken: cancelToken))
        .data!['files'];
    return List<String>.from(fileList as Iterable<Object?>);
  }
}
