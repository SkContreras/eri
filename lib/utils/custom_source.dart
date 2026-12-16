import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The editor shows only the part the author is expected to customize.
/// The installed .js also includes its own copy of the generic reader.
const customSourceTemplate = r'''export default class extends Extension {
  reader = new GenericReader();

  // [{ title, url, cover }]
  async latest(page) {
    return this.reader.latest(page);
  }

  async search(query, page) {
    return this.reader.search(query, page);
  }

  // { title, cover, desc, episodes: [{ title, urls: [{ name, url }] }] }
  async detail(url) {
    return this.reader.detail(url);
  }

  // { type: "browser" | "mp4" | "hls", url, headers }
  async watch(url) {
    return this.reader.watch(url);
  }

  async createFilter() { return {}; }
}
''';

const _declaration = 'export default class extends Extension {';

String customSourcePackage(String url, String name) =>
    'urlsource.custom.${sha256.convert(utf8.encode(jsonEncode([url, name])))}';

String composeCustomSource(String header, String reader, String code) {
  // The runtime replaces the whole export line. Keep the editable class first
  // so authors can locate their code when opening the installed file.
  final declaration = RegExp(
    r'^export default class extends Extension \{[ \t]*\r?$',
    multiLine: true,
  );
  if (declaration.allMatches(code).length != 1 ||
      !reader.contains(_declaration)) {
    throw const FormatException('Missing extension class');
  }
  final generic = reader.replaceFirst(
    _declaration,
    'class GenericReader extends Extension {',
  );
  return '$header\n\n$code\n\n$generic';
}
