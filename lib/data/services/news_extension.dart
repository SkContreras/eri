import 'package:jiruhub/edition.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:html/parser.dart' as html;

/// News sources are bundled HTML selectors. They have no player, JavaScript
/// runtime or access to a streaming extension's credentials or cookies.
class NewsExtension {
  NewsExtension.fromJson(Map<String, dynamic> row)
      : name = row['name'] as String,
        home = Uri.parse(row['home'] as String),
        selector = row['article'] as String,
        headline = row['headline'] as String,
        next = row['next'] as String?,
        icon = row['icon'] as String,
        imageHosts = (row['imageHosts'] as List).cast<String>().toSet(),
        batch = row['batch'] as int {
    if (home.scheme != 'https' || home.host.isEmpty || home.userInfo.isNotEmpty ||
        !home.path.endsWith('/') || home.port != 443 || batch < 1 || batch > 50) {
      throw const FormatException('Invalid news extension');
    }
  }

  final String name, selector, headline, icon;
  final String? next;
  final Uri home;
  final Set<String> imageHosts;
  final int batch;

  static Future<List<NewsExtension>> installed() async {
    final raw = await rootBundle.loadString(
      isStoreEdition ? 'assets/news.json' : 'extensions/news.json',
    );
    return (jsonDecode(raw) as List).cast<Map<String, dynamic>>()
        .map(NewsExtension.fromJson).toList();
  }

  Uri? resolve(String? text, {bool image = false}) {
    if (text == null || text.isEmpty || text.length > 2048 ||
        RegExp(r'[\x00-\x20\\]').hasMatch(text)) return null;
    try {
      final uri = home.resolve(text);
      if (uri.scheme != 'https' || uri.port != 443 ||
          uri.authority.contains('@') || uri.userInfo.isNotEmpty ||
          (uri.host != home.host && !(image && imageHosts.contains(uri.host)))) {
        return null;
      }
      return uri.removeFragment();
    } on FormatException {
      return null;
    }
  }

  Uri page(int number) {
    if (number < 1 || number > 100 || (number > 1 && next == null)) {
      throw const FormatException('Invalid provider page');
    }
    return number == 1 ? home : home.resolve('page/$number/');
  }

  NewsBatch parse(String body, int number) {
    final document = html.parse(body);
    final stories = <Uri, NewsStory>{};
    for (final card in document.querySelectorAll(selector).take(100)) {
      final title = card.querySelector(headline);
      final label = title?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
      final url = resolve(title?.attributes['href']);
      if (url == null || url.path == '/' || url.path == home.path ||
          label.isEmpty || label.length > 400) continue;
      final pic = card.querySelector('img')?.attributes;
      final image = resolve(pic?['data-src'], image: true) ??
          resolve(pic?['data-lazy-src'], image: true) ??
          resolve(pic?['src'], image: true);
      final date = DateTime.tryParse(
          card.querySelector('time')?.attributes['datetime'] ?? '');
      String snippet(String selector, int limit) {
        final value = card.querySelector(selector)?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
        return value.runes.length > limit ? String.fromCharCodes(value.runes.take(limit)) + '…' : value;
      }
      final excerpt = snippet('p, .excerpt, .entry-summary', 260);
      final category = snippet('a[rel~=category], .cat-links a, .category a, a[href*="/category/"]', 42);
      stories.putIfAbsent(url, () => NewsStory(this, label, url, image, date,
          summary: excerpt == label ? '' : excerpt, category: category));
    }
    if (stories.isEmpty) throw const FormatException('No news cards');
    final more = next != null && number < 100 &&
        document.querySelectorAll(next!).any((a) =>
          resolve(a.attributes['href']) == page(number + 1));
    return NewsBatch(stories.values.toList(), more);
  }

  Future<NewsBatch> fetch(Dio client, int number, CancelToken token) async {
    return parse(await _html(client, page(number), token), number);
  }

  Future<List<String>> read(Dio client, Uri url, CancelToken token) async {
    if (resolve(url.toString()) != url || url.path == home.path) {
      throw const FormatException('Invalid article');
    }
    return paragraphs(await _html(client, url, token));
  }

  static List<String> paragraphs(String markup) {
    final doc = html.parse(markup);
    final body = doc.querySelector('[itemprop="articleBody"], .entry-content, .post-content, .article-content, .content-post')
        ?? doc.querySelector('article');
    if (body == null) return const [];
    for (final element in body.querySelectorAll('script, style, iframe, form, nav, aside, footer, .related, .comments, .advertisement')) {
      element.remove();
    }
    return body.querySelectorAll('p, h2, h3, blockquote > p, li')
        .map((e) => e.text.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((s) => s.isNotEmpty && s.length <= 5000).take(150).toList();
  }

  Future<String> _html(Dio client, Uri url, CancelToken token) async {
    final response = await client.getUri<ResponseBody>(url,
      cancelToken: token, options: Options(
        responseType: ResponseType.stream,
        followRedirects: false,
        validateStatus: (code) => code == 200,
        headers: const {'Accept': 'text/html', 'User-Agent': 'Sameeri/1.0 (+https://github.com/SkContreras/eri)'},
      ));
    final bytes = BytesBuilder(copy: false);
    await for (final part in response.data!.stream) {
      if (bytes.length + part.length > 2500000) {
        throw const FormatException('News response too large');
      }
      bytes.add(part);
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }
}

class NewsStory {
  const NewsStory(this.source, this.title, this.url, this.image, this.date, {this.summary = '', this.category = ''});
  final String summary, category;
  final NewsExtension source;
  final String title;
  final Uri url;
  final Uri? image;
  final DateTime? date;
}

class NewsBatch {
  const NewsBatch(this.items, this.more);
  final List<NewsStory> items;
  final bool more;
}

/// Independent cursors. Do not redownload a whole front page to reveal more
/// of it, or advance a remote cursor on an error or on a repeated page.
class NewsFeed {
  NewsFeed(this.source);
  final NewsExtension source;
  final articles = <Uri, NewsStory>{};
  int page = 0, visible = 0;
  bool more = true, loading = false, failed = false;
  bool _retryRefresh = false;
  bool get hasNext => visible < articles.length || more;
  Iterable<NewsStory> get items => articles.values.take(visible);

  Future<void> advance(Future<NewsBatch> Function(int page) read,
      {bool refresh = false}) async {
    refresh = refresh || _retryRefresh;
    if (loading || (!refresh && !hasNext)) return;
    if (!refresh && visible < articles.length) {
      visible = (visible + source.batch).clamp(0, articles.length);
      return;
    }
    loading = true;
    failed = false;
    _retryRefresh = false;
    try {
      final number = refresh ? 1 : page + 1;
      final result = await read(number);
      if (refresh) {
        articles.clear();
        visible = 0;
      }
      final previous = articles.length;
      for (final item in result.items) {
        articles[item.url] = item;
      }
      more = result.more && articles.length > previous;
      page = number;
      visible = (visible + source.batch).clamp(0, articles.length);
    } catch (_) {
      failed = true;
      _retryRefresh = refresh;
    } finally {
      loading = false;
    }
  }
}
