import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

const _animeYtHome = 'https://animeyt.cc/';

String _packageFor(String address) =>
    'urlsource.${sha256.convert(utf8.encode(address))}';

Future<String> resolveUrlSourceScript(String url, String fallback) async {
  final uri = Uri.parse(url.trim());
  if (uri.host != 'animeyt.cc' ||
      !const {'https', 'http'}.contains(uri.scheme) ||
      uri.hasPort ||
      uri.hasQuery ||
      !const {'', '/', '/tv', '/tv/'}.contains(uri.path)) {
    return fallback;
  }
  final adapter = await rootBundle.loadString('extensions/animeyt.cc.js');
  return adapter.replaceFirst(
    RegExp(r'^// @package\s+animeyt\.cc$', multiLine: true),
    '// @package ${_packageFor(_animeYtHome)}',
  );
}

/// Generates a single-link extension using only the URL and name entered in ERI.
String buildUrlSourceScript(String url, {String name = ''}) {
  final input = url.trim();
  final uri = Uri.tryParse(input);
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      RegExp(r'[\s\\\x00-\x1F\x7F]').hasMatch(input)) {
    throw const FormatException('Expected an HTTP or HTTPS URL.');
  }

  final origin = Uri(scheme: uri.scheme, host: uri.host, port: uri.port);
  final segment = uri.pathSegments.lastWhere(
    (part) => part.isNotEmpty,
    orElse: () => '',
  );
  final suggestedName = segment
      .replaceFirst(RegExp(r'\.(mp4|m3u8|html?)$', caseSensitive: false), '')
      .replaceAll(RegExp(r'[-_]+'), ' ');
  // Metadata is parsed as text, independently of the JavaScript runtime.
  final cleanedName = (name.trim().isEmpty ? suggestedName : name)
      .replaceAll('@', '＠')
      .replaceAll(RegExp(r'[\x00-\x1F\x7F-\x9F\u2028\u2029]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final title = cleanedName.isEmpty
      ? uri.host
      : String.fromCharCodes(cleanedName.runes.take(100));

  final address = uri.toString();
  final package = _packageFor(address);
  final extension = uri.path.toLowerCase().split('.').last;
  final type = switch (extension) {
    'mp4' => 'mp4',
    'm3u8' => 'hls',
    _ => 'browser',
  };
  String jsString(String value) => jsonEncode(value).replaceAll('@', r'\u0040');

  return '''
// ==JiruHubExtension==
// @name $title
// @package $package
// @version v0.1.0
// @author ERI
// @lang all
// @type bangumi
// @license MIT
// @webSite $origin
// ==/JiruHubExtension==

const title = ${jsString(title)};
const url = ${jsString(address)};

export default class extends Extension {
  async latest(page) {
    return Number(page) > 1 ? [] : [{ title, url, episodeCount: 1 }];
  }

  async search(query, page) {
    const words = query.trim().toLowerCase().split(/\\s+/);
    const text = (title + " " + url).toLowerCase();
    return words.every(word => text.includes(word)) ? this.latest(page) : [];
  }

  async detail() {
    return { title, episodes: [{ title: "URL", urls: [{ name: "1", url }] }] };
  }

  async watch() {
    return { type: "$type", url, headers: {} };
  }
}
''';
}
