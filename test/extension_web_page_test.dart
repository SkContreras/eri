import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/webview_page.dart';

const _site = 'https://www.example.invalid/';
final _page = Uri.parse('${_site}title/1');

class _Source extends ExtensionService {
  _Source() {
    extension = Extension(
      package: 'example.source',
      author: 'test',
      version: '1',
      lang: 'es',
      license: 'MIT',
      type: ExtensionType.bangumi,
      webSite: _site,
      name: 'Test',
    );
    isinit = true;
  }

  final writes = <List<Cookie>>[];
  @override
  Future<void> setCookies(List<Cookie> cookies) async {
    writes.add(cookies);
  }
}

void main() {
  test(
    'resolves detail paths and absolute web URLs without concatenating hosts',
    () {
      expect(extensionWebPage(_site, 'title/1'), _page);
      expect(extensionWebPage(_site, '/title/1'), _page);
      expect(extensionWebPage(_site, _page.toString()), _page);
      expect(
        extensionWebPage('http://example.invalid', 'a b')?.toString(),
        'http://example.invalid/a%20b',
      );
      for (final link in [
        'file:///tmp/page',
        'javascript:alert(1)',
        'https://user@example.invalid',
        'http://[',
        'http:title',
      ]) {
        expect(extensionWebPage(_site, link), isNull);
      }
    },
  );

  test('rejects cross-origin redirects before asking for cookies', () async {
    final source = _Source();
    var reads = 0;
    for (final page in [
      null,
      _page.replace(scheme: 'http'),
      _page.replace(port: 8443),
      _page.replace(host: 'cdn.example.invalid'),
      _page.replace(userInfo: 'user'),
      Uri.parse('about:blank'),
    ]) {
      await syncExtensionCookies(source, page, (_) async {
        reads++;
        return [Cookie('id', '1')];
      });
    }
    expect(reads, 0);
    expect(source.writes, isEmpty);
  });

  test(
    'keeps one write for a cookie batch and limits it to the source host',
    () async {
      final source = _Source();
      await syncExtensionCookies(source, _page, (url) async {
        expect(url, _page.toString());
        return [
          Cookie('a', 'x=y'),
          Cookie('b', '2')
            ..domain = '.example.invalid'
            ..path = '/title',
          Cookie('unrelated', '3')..domain = 'notexample.invalid',
        ];
      });
      final cookies = source.writes.single;
      expect(cookies.map((c) => c.name), ['a', 'b']);
      expect(cookies.first.value, 'x=y');
      expect(cookies.last.domain, isNull);
      expect(cookies.last.path, '/title');
    },
  );

  test('a late platform callback cannot write for a retired source', () async {
    final source = _Source();
    final pending = Completer<List<Cookie>>();
    var reads = 0;
    final save = syncExtensionCookies(source, _page, (_) {
      reads++;
      return pending.future;
    });
    source.isinit = false;
    pending.complete([Cookie('id', '1')]);
    await save;
    await syncExtensionCookies(source, _page, (_) async {
      reads++;
      return [];
    });
    expect(reads, 1);
    expect(source.writes, isEmpty);
  });

  test(
    'empty responses and platform failures leave the cookie store alone',
    () async {
      final source = _Source();
      await syncExtensionCookies(source, _page, (_) async => []);
      await syncExtensionCookies(
        source,
        _page,
        (_) async => throw StateError('closed'),
      );
      expect(source.writes, isEmpty);
    },
  );
}
