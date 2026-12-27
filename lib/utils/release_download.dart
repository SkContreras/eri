import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

bool hasVerifiedReleaseAsset(Object? assets, String name) {
  if (assets is! List) return false;
  final names =
      assets.whereType<Map<Object?, Object?>>().map((asset) => asset['name']).toSet();
  return names.contains(name) && names.contains('$name.sha256');
}

Future<File> downloadReleaseAsset({
  required String tag,
  required String name,
  required Directory directory,
  required void Function(int, int) progress,
  CancelToken? cancelToken,
}) async {
  String url(String asset) => Uri(
    scheme: 'https',
    host: 'github.com',
    pathSegments: ['SkContreras', 'eri', 'releases', 'download', tag, asset],
  ).toString();
  final asset = File(p.join(directory.path, name));
  final manifest = File('${asset.path}.sha256');
  final http = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
    ),
  );
  try {
    await http.download(url('$name.sha256'), manifest.path, cancelToken: cancelToken);
    if (await manifest.length() > 1024) {
      throw const FormatException('Checksum inválido');
    }
    final line = (await manifest.readAsString()).trim();
    final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(\S+)$').firstMatch(line);
    if (match == null || match.group(2) != name) {
      throw const FormatException('Checksum inválido');
    }
    await http.download(url(name), asset.path,
        onReceiveProgress: progress, cancelToken: cancelToken);
    final digest = await sha256.bind(asset.openRead()).first;
    if (digest.toString() != match.group(1)!.toLowerCase()) {
      throw StateError('La descarga no coincide con SHA-256');
    }
    return asset;
  } finally {
    http.close();
  }
}
