import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as hashes;

/// Only the publishable app key belongs here. Never use a server credential.
const _project = String.fromEnvironment(
  'ERI_SYNC_PROJECT',
  defaultValue: 'dowlhrdalbgfyjymtbmn',
);
const _anon = String.fromEnvironment(
  'ERI_SYNC_PUBLIC_KEY',
  defaultValue: 'sb_publishable_NwGy-AvRCXQPomXd6j3yrw_5oAo5Owb',
);
const _maxText = 2097152;
const _maxClear = 24 * 1024 * 1024;
typedef Json = Map<String, dynamic>;

class SyncFailure implements Exception {
  const SyncFailure(this.reason);
  final String reason;
}

class _LimitedSink implements Sink<List<int>> {
  final data = BytesBuilder(copy: false);
  @override
  void add(List<int> chunk) {
    if (data.length + chunk.length > _maxClear) throw const SyncFailure('size');
    data.add(chunk);
  }

  @override
  void close() {}
}

class ProfileKey {
  ProfileKey._(this.code, this.access, this._key);
  final String code, access;
  final List<int> _key;
  String get id => hashes.sha256.convert(utf8.encode(access)).toString();
  static String generate() {
    final random = Random.secure();
    return 'ERI-P1.${base64UrlEncode(List<int>.generate(32, (_) => random.nextInt(256))).replaceAll('=', '')}';
  }

  static Future<ProfileKey> parse(String input) async {
    final code = input.trim();
    if (!RegExp(r'^ERI-P1\.[A-Za-z0-9_-]{43}$').hasMatch(code)) {
      throw const SyncFailure('invalid');
    }
    final seed = base64Url.decode('${code.substring(7)}=');
    if (base64UrlEncode(seed) != '${code.substring(7)}=') {
      throw const SyncFailure('invalid');
    }
    final parts = await Hkdf(hmac: Hmac.sha256(), outputLength: 64).deriveKey(
      secretKey: SecretKey(seed),
      info: utf8.encode('eri/profile-sync/v1'),
    );
    final raw = await parts.extractBytes();
    return ProfileKey._(
      code,
      base64UrlEncode(raw.sublist(0, 32)).replaceAll('=', ''),
      raw.sublist(32),
    );
  }

  Future<String> seal(Json rows, int revision) {
    final key = _key;
    return Isolate.run(() async {
      final bytes = utf8.encode(jsonEncode({'v': 1, 'rows': rows}));
      if (bytes.length > _maxClear) throw const SyncFailure('size');
      final algorithm = AesGcm.with256bits();
      final box = await algorithm.encrypt(
        gzip.encode(bytes),
        secretKey: SecretKey(key),
        nonce: algorithm.newNonce(),
        aad: utf8.encode('eri-v1/$revision'),
      );
      final value = base64Encode(box.concatenation());
      if (value.length > _maxText) throw const SyncFailure('size');
      return value;
    });
  }

  Future<Json> open(String sealed, int revision) async {
    if (sealed.length > _maxText) throw const SyncFailure('size');
    final key = _key;
    try {
      return await Isolate.run(() async {
        final cipher = AesGcm.with256bits();
        final box = SecretBox.fromConcatenation(
          base64Decode(sealed),
          nonceLength: cipher.nonceLength,
          macLength: cipher.macAlgorithm.macLength,
        );
        final plain = await cipher.decrypt(
          box,
          secretKey: SecretKey(key),
          aad: utf8.encode('eri-v1/$revision'),
        );
        final sink = _LimitedSink();
        gzip.decoder.startChunkedConversion(sink)
          ..add(plain)
          ..close();
        final root = jsonDecode(utf8.decode(sink.data.takeBytes())) as Json;
        if (root['v'] != 1) throw const FormatException();
        return root['rows'] as Json;
      });
    } catch (_) {
      throw const SyncFailure('corrupt');
    }
  }
}

class VaultVersion {
  const VaultVersion(this.revision, this.sealed);
  final int revision;
  final String? sealed;
}

abstract interface class VaultRemote {
  Future<VaultVersion> exchange(
    String action,
    String access,
    int revision, [
    String? sealed,
  ]);
}

class SupabaseVault implements VaultRemote {
  const SupabaseVault();
  @override
  Future<VaultVersion> exchange(
    String action,
    String access,
    int revision, [
    String? sealed,
  ]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      return await _post(
        client,
        action,
        access,
        revision,
        sealed,
      ).timeout(const Duration(seconds: 18));
    } on SyncFailure {
      rethrow;
    } catch (_) {
      throw const SyncFailure('offline');
    } finally {
      client.close(force: true);
    }
  }

  Future<VaultVersion> _post(
    HttpClient client,
    String action,
    String access,
    int revision,
    String? sealed,
  ) async {
    final url = Uri.https('$_project.supabase.co', '/functions/v1/profiles');
    final req = await client.postUrl(url);
    req.followRedirects = false;
    req.headers.set('apikey', _anon);
    req.headers.contentType = ContentType.json;
    final data = utf8.encode(
      jsonEncode({
        'action': action,
        'revision': revision,
        'token': access,
        if (sealed != null) 'sealed': sealed,
      }),
    );
    req.contentLength = data.length;
    req.add(data);
    final response = await req.close();
    if (response.statusCode == 413) throw const SyncFailure('size');
    if (response.statusCode != 200) throw const SyncFailure('offline');
    final buffer = BytesBuilder(copy: false);
    await for (final block in response) {
      if (buffer.length + block.length > _maxText + 1024) {
        throw const SyncFailure('size');
      }
      buffer.add(block);
    }
    final reply = jsonDecode(utf8.decode(buffer.takeBytes())) as Json;
    if (reply['status'] != 'ok') throw SyncFailure(reply['status'] as String);
    return VaultVersion(reply['revision'] as int, reply['sealed'] as String?);
  }
}
