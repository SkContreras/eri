import 'package:jiruhub/edition.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';
import 'protocol.dart';

/// The application resolves only catalogue entries from locally installed
/// sources. A room can never open a stream, browser URL, extension or file.
class PartyDestination {
  const PartyDestination.home()
    : package = '',
      detail = '',
      group = null,
      sourceKey = null,
      episode = null;
  const PartyDestination._(
    this.package,
    this.detail,
    this.group,
    this.sourceKey,
    this.episode,
  );
  final String package, detail;
  final int? group;
  final String? sourceKey, episode;
  bool get home => package.isEmpty;
  bool get watching => episode != null;
  // A URL-derived package never authorizes a remote party to open arbitrary links.
  static final _paths = isStoreEdition ? const <String, RegExp>{} : <String, RegExp>{
    'animeav1.com': RegExp(r'^https://animeav1\.com/media/[\w-]+/?$'),
    'animefenix.vip': RegExp(
      r'^https://(?:ww[0-9]{1,2}\.|www\.)?animefenix\.vip/[\w-]+/?$',
    ),
    'animex.one': RegExp(r'^https://animex\.one/anime/[\w-]+/?$'),
    'jkanime.net': RegExp(r'^https://jkanime\.net/[\w-]+/?$'),
    'katanime.net': RegExp(r'^https://katanime\.net/anime/[\w-]+/?$'),
    'tioanime': RegExp(r'^https://(?:www\.)?tioanime\.com/anime/[\w-]+/?$'),
    'animeyt.cc': RegExp(r'^https://animeyt\.cc/(?:tv|anime|movies)/[\w-]+/?$'),
    'eriopenanimation': RegExp(r'^caminandes$'),
    'jiruhublatino': RegExp(r'^[a-zA-Z0-9_-]{1,160}$'),
  };

  static PartyDestination? catalog(
    String package,
    String detail, {
    int? group,
    String? sourceKey,
    String? episode,
  }) {
    if (detail.length > 320 || _paths[package]?.hasMatch(detail) != true) {
      return null;
    }
    if (group != null || episode != null || sourceKey != null) {
      if (group == null ||
          group < 0 ||
          group > 2048 ||
          !validKey(sourceKey) ||
          !validKey(episode)) {
        return null;
      }
    }
    return PartyDestination._(package, detail, group, sourceKey, episode);
  }

  bool samePage(PartyDestination? other) =>
      other?.package == package && other?.detail == detail;
  bool sameEpisode(PartyDestination? other) =>
      samePage(other) &&
      group == other?.group &&
      sourceKey == other?.sourceKey &&
      episode == other?.episode;

  // The server stores an opaque, short-lived destination, not browsing URLs.
  // A fresh nonce/revision also distinguishes two visits to the same episode.
  static SecretKey _key(String room) => SecretKey(
    hashes.sha256.convert(ascii.encode('eri-navigation-v2/$room')).bytes,
  );
  static final _cipher = AesGcm.with256bits();
  Future<Map<String, String>> seal(String room, String id) async {
    final data = utf8.encode(
      jsonEncode([package, detail, group, sourceKey, episode]),
    );
    final box = await _cipher.encrypt(
      data,
      secretKey: _key(room),
      aad: ascii.encode(id),
    );
    return {
      'id': id,
      'box': base64UrlEncode(box.concatenation()).replaceAll('=', ''),
    };
  }

  static bool validEnvelope(Object? raw) =>
      raw is Map &&
      raw.length == 2 &&
      validKey(raw['id']) &&
      raw['box'] is String &&
      RegExp(r'^[a-zA-Z0-9_-]{40,1024}$').hasMatch(raw['box'] as String);

  static Future<PartyDestination?> open(
    String room,
    Map<dynamic, dynamic> raw,
  ) async {
    if (!validEnvelope(raw)) return null;
    try {
      final bytes = base64Url.decode(base64Url.normalize(raw['box'] as String));
      final data = await _cipher.decrypt(
        SecretBox.fromConcatenation(bytes, nonceLength: 12, macLength: 16),
        secretKey: _key(room),
        aad: ascii.encode(raw['id'] as String),
      );
      final row = jsonDecode(utf8.decode(data)) as List<dynamic>;
      if (row.length != 5) return null;
      if (row[0] == '' && row[1] == '' && row.skip(2).every((v) => v == null)) {
        return const PartyDestination.home();
      }
      return catalog(
        row[0] as String,
        row[1] as String,
        group: row[2] as int?,
        sourceKey: row[3] as String?,
        episode: row[4] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}
