import 'package:jiruhub/edition.dart';
import 'package:jiruhub/data/services/open_animation.dart';

/// One decision for both the live hint and the generated extension. The
/// website supplies data, never the executable code for these templates.
enum UrlSourceTemplate {
  tioAnime('TioAnime', 'tioanime', ['tioanime.com']),
  animeAv1('AnimeAV1', 'animeav1.com', ['animeav1.com']),
  jkAnime('JKAnime', 'jkanime.net', ['jkanime.net']),
  animeYt('AnimeYT', 'animeyt.cc', ['animeyt.cc']),
  animeX('AnimeX', 'animex.one', ['animex.one']),
  animeFenix('AnimeFenix', 'animefenix.vip', [
    'animefenix.vip',
    'ww1.animefenix.vip',
  ]),
  katanime('Katanime', 'katanime.net', ['katanime.net']),
  mangaDex('MangaDex', 'mangadex.org', ['mangadex.org', 'api.mangadex.org']),
  openAnimation('Caminandes', 'eriopenanimation', []),
  tioHentai('TioHentai', 'tiohentai', ['tiohentai.com']),
  mp4('MP4', null, []),
  hls('HLS', null, []),
  web('HTML · JSON-LD', null, []);

  const UrlSourceTemplate(this.label, this.id, this.hosts);
  final String label;
  final String? id;
  final List<String> hosts;

  bool get direct => this == mp4 || this == hls;
  String? get asset => isStoreEdition || id == null ? null : 'extensions/$id.js';

  /// Pasting a link to a bundled adapter also selects the local copy. A
  /// repository fork, unknown filename or arbitrary JS file is not trusted.
  static UrlSourceTemplate detect(Uri uri) {
    final path = uri.path.toLowerCase();
    if (path.endsWith('.mp4')) return mp4;
    if (path.endsWith('.m3u8')) return hls;
    if (isStoreEdition) return web;
    if (uri.hasPort ||
        !const {'https', 'http'}.contains(uri.scheme) ||
        uri.authority.contains('@')) {
      return web;
    }
    if (OpenAnimation.recognize(uri) != null) return openAnimation;
    final host = uri.host;
    for (final template in values) {
      if (template.hosts.contains(host) ||
          template.hosts.isNotEmpty && host == 'www.${template.hosts.first}') {
        return template;
      }
      if (uri.scheme != 'https' || template.asset == null) continue;
      if (host == 'raw.githubusercontent.com' &&
              uri.path == '/SkContreras/eri/main/${template.asset}' ||
          host == 'github.com' &&
              uri.path == '/SkContreras/eri/blob/main/${template.asset}') {
        return template;
      }
    }
    return web;
  }

  bool acceptsItem(String value) {
    if (!isStoreEdition && this == mangaDex) {
      return RegExp(
        r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$',
        caseSensitive: false,
      ).hasMatch(value);
    }
    if (this == openAnimation) return value == 'caminandes';
    final uri = Uri.tryParse(value);
    return uri != null &&
        const {'http', 'https'}.contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        !uri.authority.contains('@');
  }
}
