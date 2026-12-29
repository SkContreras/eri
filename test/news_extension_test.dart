import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/news_extension.dart';

void main() {
  final sources = (jsonDecode(File('extensions/news.json').readAsStringSync()) as List)
      .cast<Map<String, dynamic>>().map(NewsExtension.fromJson).toList();
  NewsExtension site(String host) => sources.singleWhere((s) => s.home.host == host);
  final first = site('somoskudasai.com'), second = site('okamisamatv.com');
  test('Spanish anime sections parse linked headings, lazy images and local timestamps', () {
    final ramen = site('ramenparados.com').parse('''
      <div class="td-module-container"><span data-img-url="/wp-content/cover.jpg"></span>
      <h3 class="entry-title"><a href="/estreno/">Estreno</a></h3>
      <time datetime="2026-12-28T11:45:20+01:00"></time></div>
    ''', 1).items.single;
    expect(ramen.image?.path, '/wp-content/cover.jpg');
    expect(ramen.date, DateTime.utc(2026, 12, 28, 10, 45, 20));
    final anmo = site('anmosugoi.com').parse('''
      <div class="grid-box"><h2 class="entry-title"><a href="/cine/">Cine</a></h2></div>
      <div class="list-holder"><h2 class="entry-title"><a href="/cine/">Cine</a></h2>
      <img data-src="https://img.anmosugoi.com/cine.webp">
      <time datetime="2026-12-28T23:09:53-06:00"></time></div>
    ''', 1).items.single;
    expect(anmo.image?.host, 'img.anmosugoi.com');
    expect(anmo.date, DateTime.utc(2026, 12, 29, 5, 9, 53));
    final area = site('areajugones.sport.es').parse('''
      <div class="relacionada"><a href="/cine/otro/"><h2>Otro</h2></a></div>
      <div class="relacionada"><a href="https://otro.test/anime/"><h2>Otro</h2></a></div>
      <div class="listado2-3"><div class="row">
      <a href="/anime/serie/"><h2>Serie</h2></a>
      <img data-lazy-src="/cover.jpg" src="data:image/gif;base64,">
      <time datetime="2026-12-28T10:00:00Z"></time></div></div>
    ''', 1).items.single;
    expect(area.title, 'Serie');
    expect(area.image?.path, '/cover.jpg');
    expect(area.date, DateTime.utc(2026, 12, 28, 10));
  });
  test('Kudasai keeps article links and drops unsafe destinations and duplicate cards', () {
    final batch = first.parse('''
      <article><a href="/wrong">Tag</a><h2><a href="/anime/a/">A &amp; B</a></h2>
      <img src="https://cdn.somoskudasai.com/cover.jpg"></article>
      <article><h3><a href="/anime/a/#also">A</a></h3></article>
      <article><h3><a href="https://elsewhere.test/x">Wrong</a></h3></article>
      <article><h3><a href="javascript:alert(1)">Wrong</a></h3></article>
    ''', 1);
    expect(batch.items.single.title, 'A & B');
    expect(batch.items.single.image?.host, 'cdn.somoskudasai.com');
    expect(batch.more, isFalse);
    expect(first.resolve('https://user@somoskudasai.com/test'), isNull);
    expect(first.resolve('http://somoskudasai.com/test'), isNull);
    expect(first.resolve('https://127.0.0.1/a', image: true), isNull);
  });
  test('Okami accepts only its own next page and retains cards on failure', () async {
    final batch = second.parse('''
      <article class="latest-posts-list"><h3><a href="/2026/12/15/nota/">Nota</a></h3></article>
      <a class="next" href="/category/noticias-anime/page/2/">Next</a>
    ''', 1);
    expect(batch.more, isTrue);
    expect(batch.items.single.dayOnly, isTrue);
    expect(batch.items.single.date?.isUtc, isFalse);
    expect(batch.items.single.date, DateTime(2026, 12, 15));
    final feed = NewsFeed(second);
    await feed.advance((page) async => batch);
    await feed.advance((page) async => throw const SocketException('offline'));
    expect(feed.items.length, 1);
    expect(feed.failed, isTrue);
    expect(feed.page, 1);
    await feed.advance((page) async => batch);
    expect(feed.hasNext, isFalse);
    expect(feed.items.length, 1);
  });
  test('front page pagination does not redownload Kudasai or advance Okami', () async {
    final feed = NewsFeed(first);
    final many = first.parse(List.generate(24, (i) =>
      '<article><h3><a href="/anime/$i">Story $i</a></h3></article>').join(),1);
    await feed.advance((_) async => many);
    expect(feed.items.length, 12);
    await feed.advance((_) => throw StateError('unexpected network'));
    expect(feed.items.length, 24);
    expect(feed.page, 1);
    expect(feed.hasNext, isFalse);
    await feed.advance((_) async => throw const SocketException('offline'), refresh: true);
    expect(feed.failed, isTrue);
    expect(feed.items.length, 24);
    await feed.advance((page) async {
      expect(page, 1);
      return many;
    });
    expect(feed.failed, isFalse);
    expect(feed.items.length, 12);
  });
  test('defer only new URLs and keep the last successful refresh on failure', () async {
    final feed = NewsFeed(first);
    var now = DateTime(2026, 12, 28, 9);
    NewsBatch batch(String path) => first.parse(
        '<article><h2><a href="/anime/$path">Nota</a></h2></article>', 1);
    await feed.advance((_) async => batch('a/'), clock: () => now);
    await feed.advance((_) async => batch('a?utm_source=test'), refresh: true,
        clock: () => now, defer: () => true);
    expect(feed.hasUpdates, isFalse);
    now = DateTime(2026, 12, 28, 10);
    await feed.advance((_) async => batch('b/'), refresh: true,
        clock: () => now, defer: () => true);
    expect(feed.hasUpdates, isTrue);
    expect(feed.items.single.url.path, '/anime/a/');
    final good = now;
    now = DateTime(2026, 12, 28, 11);
    await feed.advance((_) async => throw const SocketException('offline'),
        refresh: true, clock: () => now);
    expect(feed.lastAttempt, now);
    expect(feed.lastSuccess, good);
    expect(feed.failed, isTrue);
    feed.acceptUpdates();
    expect(feed.items.single.url.path, '/anime/b/');
    expect(feed.hasUpdates, isFalse);
  });
  if (Platform.environment['ERI_CHECK_NEWS'] == '1') {
    for (final source in sources) {
      test('live public headlines from ' + source.name, () async {
        final client = Dio(BaseOptions(connectTimeout: const Duration(seconds: 9),
          receiveTimeout: const Duration(seconds: 12)));
        addTearDown(() => client.close(force: true));
        final page = await source.fetch(client, 1, CancelToken());
        expect(page.items, isNotEmpty);
        expect(page.items.any((a) => a.image != null), isTrue);
        print(source.name + ' headlines=' + page.items.length.toString());
        if (source.next != null) {
          expect(page.more, isTrue);
          final next = await source.fetch(client, 2, CancelToken());
          final seen = page.items.map((a) => a.url).toSet();
          expect(next.items.any((a) => !seen.contains(a.url)), isTrue);
        }
      }, timeout: const Timeout(Duration(minutes: 1)));
    }
  }
}
