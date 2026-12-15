import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/news_extension.dart';

void main() {
  final sources = (jsonDecode(File('extensions/news.json').readAsStringSync()) as List)
      .cast<Map<String, dynamic>>().map(NewsExtension.fromJson).toList();
  final first = sources.first, second = sources.last;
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
