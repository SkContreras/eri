import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/cover.dart';

class _Source extends ExtensionService {
  _Source(String package, {bool adult = false}) {
    extension = Extension(package: package, name: package, author: '',
      version: '1', lang: 'es', license: '', type: ExtensionType.bangumi,
      webSite: 'https://source.example', nsfw: adult);
  }

  final requests = <Completer<List<ExtensionListItem>>>[];
  @override
  Future<List<ExtensionListItem>> latest(int page) {
    final request = Completer<List<ExtensionListItem>>();
    requests.add(request);
    return request.future;
  }
}

void main() {
  final item = ExtensionListItem(title: 'Fixture', url: '/detail', releaseDate: '2024');

  test('source permission is fail closed for absent sources and disabled adult sources', () {
    final safe = _Source('safe');
    final adult = _Source('adult', adult: true);
    expect(SearchSourceAccess.allows(null, adultAllowed: true), isFalse);
    expect(SearchSourceAccess.allows(safe.extension, adultAllowed: false), isTrue);
    expect(SearchSourceAccess.allows(adult.extension, adultAllowed: false), isFalse);
    expect(SearchSourceAccess.allows(adult.extension, adultAllowed: true), isTrue);
  });

  test('revocation removes adult sources immediately and rejects late responses', () async {
    final safe = _Source('safe');
    final adult = _Source('adult', adult: true);
    var allowed = true;
    final changes = StreamController<void>.broadcast(sync: true);
    final c = SearchPageController(adultPermission: () => allowed,
      permissionChanges: changes.stream, runtimes: () => [safe, adult],
      scheduler: DiscoverRequestScheduler());
    c.onInit();
    c.isPageOpen = true;
    c.getRuntime();
    expect(adult.requests, hasLength(1));
    expect(c.canOpenSource('adult'), isTrue);
    final stale = c.searchResultList.last;
    allowed = false;
    // Even before the storage event arrives, navigation reads the actual setting.
    expect(c.canOpenSource('adult'), isFalse);
    changes.add(null);
    expect(c.searchResultList.map((s) => s.runitme.extension.package), ['safe']);
    adult.requests.single.complete([item]);
    safe.requests.first.complete([]);
    await Future<void>.delayed(Duration.zero);
    expect(safe.requests, hasLength(2));
    safe.requests.last.complete([item]);
    await Future<void>.delayed(Duration.zero);
    expect(stale.result, isNull);
    expect(c.searchResultList.single.result, [item]);
    expect(c.canOpenSource('missing'), isFalse);
    allowed = true;
    changes.add(null);
    expect(c.searchResultList, hasLength(2));
    expect(adult.requests, hasLength(2));
    safe.requests.last.complete([]);
    adult.requests.last.complete([item]);
    await Future<void>.delayed(Duration.zero);
    c.onClose();
    await changes.close();
  });

  test('revocation while hidden purges adult results and reloads on return', () async {
    var allowed = true;
    final changes = StreamController<void>.broadcast(sync: true);
    final adult = _Source('adult', adult: true);
    final c = SearchPageController(adultPermission: () => allowed,
      permissionChanges: changes.stream, runtimes: () => [adult],
      scheduler: DiscoverRequestScheduler());
    c.onInit();
    c.getRuntime();
    adult.requests.single.complete([item]);
    await Future<void>.delayed(Duration.zero);
    expect(c.searchResultList.single.result, [item]);
    allowed = false;
    changes.add(null);
    expect(c.searchResultList, isEmpty);
    expect(c.needRefresh, isTrue);
    await c.loadMore();
    expect(adult.requests, hasLength(1));
    c.getRuntime();
    expect(c.searchResultList, isEmpty);
    c.onClose();
    await changes.close();
  });

  test('public covers remove all credential and arbitrary headers including mixed case', () {
    final raw = {
      'Cookie': 'session=secret', 'cOoKiE2': 'secret',
      'Authorization': 'Bearer secret', 'proxy-authorization': 'secret',
      'X-Api-Key': 'secret', 'X-Custom-Token': 'secret',
      'User-Agent': 'Fixture Browser', 'Accept': 'image/*',
      'Accept-Language': 'es-MX', 'Referer': 'https://source.example/private?token=secret#secret',
      'Origin': 'https://source.example/private?token=secret',
      'Host': 'other.example',
    };
    final headers = PublicCoverRequest.headers('https://cdn.example/poster.jpg', raw);
    expect(headers, {
      'User-Agent': 'Fixture Browser', 'Accept': 'image/*', 'Accept-Language': 'es-MX',
      'Referer': 'https://source.example', 'Origin': 'https://source.example',
    });
    // Same-origin covers are public too, so redirects cannot leak credentials.
    expect(PublicCoverRequest.headers('https://source.example/poster.jpg', raw), headers);
    expect(raw['Cookie'], 'session=secret');
    expect(PublicCoverRequest.headers('https://cdn.example/poster.jpg', headers), headers);
  });

  test('invalid destinations, credential URLs, header injection and downgrades are rejected', () {
    for (final url in [null, '', '/poster.jpg', 'file:///tmp/image.png',
      'data:image/png;base64,AAAA', 'https://user:pass@cdn.example/p.jpg']) {
      expect(PublicCoverRequest.url(url), isNull);
      expect(PublicCoverRequest.headers(url, {'Cookie': 'secret'}), isNull);
    }
    expect(PublicCoverRequest.headers('http://cdn.example/p.jpg', {
      'Referer': 'https://source.example/private', 'User-Agent': 'bad\r\nCookie: secret',
      'Origin': 'https://source.example', 'Cookie': 'secret',
    }), isNull);
    expect(PublicCoverRequest.headers('https://cdn.example/p.jpg', {
      'Referer': 'https://user:pass@source.example',
      'Origin': 'javascript:invalid',
    }), isNull);
  });

  testWidgets('Cover sanitizes legacy headers at the actual image widget boundary', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Cover(
      alt: 'Fixture', url: 'https://cdn.example/poster.jpg',
      headers: {'Authorization': 'secret', 'cookie': 'secret',
        'Referer': 'https://source.example/private?token=secret'},
    ))));
    final image = tester.widget<CacheNetWorkImagePic>(find.byType(CacheNetWorkImagePic));
    expect(image.headers, {'Referer': 'https://source.example'});
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Cover(
      alt: 'Fixture', url: 'file:///tmp/private.jpg', headers: null,
    ))));
    expect(find.byType(CacheNetWorkImagePic), findsNothing);
  });

  testWidgets('permission changes hide catalog cards and block stale source actions', (tester) async {
    final adult = _Source('adult', adult: true);
    final safe = _Source('safe');
    var allowed = true;
    final changes = ValueNotifier<int>(0);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    addTearDown(changes.dispose);
    final sources = [
      SearchResult(runitme: adult, result: [ExtensionListItem(title: 'Adult fixture', url: '/adult')], completed: true),
      SearchResult(runitme: safe, result: [item], completed: true),
    ];
    final opened = <String>[];
    Widget screen() => MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources: sources, query: '', type: null, controller: controller,
      onSearch: (_) {}, onType: (_) {}, onMore: () {}, onSource: opened.add,
      canOpenSource: (package) => package == 'safe' || allowed,
      accessChanges: changes,
    )));
    await tester.pumpWidget(screen());
    expect(find.byType(DiscoverPoster), findsNWidgets(2));
    final stale = tester.widget<DiscoverPoster>(find.widgetWithText(DiscoverPoster, 'Adult fixture'));
    allowed = false;
    changes.value++;
    stale.onTap();
    await tester.pumpAndSettle();
    expect(find.text('Adult fixture'), findsNothing);
    expect(find.byType(DiscoverPoster), findsOneWidget);
    expect(opened, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('automatic catalog opening honors revoked access for groups', (tester) async {
    final first = _Source('adult one', adult: true);
    final second = _Source('adult two', adult: true);
    final safe = _Source('safe');
    var allowed = true;
    final changes = ValueNotifier<int>(0);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    addTearDown(changes.dispose);
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources: [
        SearchResult(runitme: first, result: [item], completed: true),
        SearchResult(runitme: second, result: [item], completed: true),
        SearchResult(runitme: safe, result: [
          ExtensionListItem(title: 'Safe fixture', url: '/safe'),
        ], completed: true),
      ], query: '', type: null, controller: controller,
      onSearch: (_) {}, onType: (_) {}, onMore: () {}, onSource: (_) {},
      canOpenSource: (package) => package == 'safe' || allowed,
      accessChanges: changes,
      onOpenDetail: (match) async => opened.add(match.source.package),
    ))));
    final poster = tester.widget<DiscoverPoster>(
      find.widgetWithText(DiscoverPoster, 'Fixture'),
    );
    poster.onTap();
    await tester.pumpAndSettle();
    expect(opened, ['adult one']);
    expect(find.byType(SimpleDialog), findsNothing);
    allowed = false;
    changes.value++;
    await tester.pumpAndSettle();
    poster.onTap();
    await tester.pumpAndSettle();
    expect(opened, ['adult one']);
    expect(find.byType(DiscoverPoster), findsOneWidget);
    expect(find.text('Safe fixture'), findsOneWidget);
    expect(find.byType(SimpleDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
