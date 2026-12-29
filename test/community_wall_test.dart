import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/news_extension.dart';
import 'package:jiruhub/services/community/wall.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/pages/news_page.dart';

const key = 'e553c931-3a0b-4d11-8d3d-0123456789ab';
final stranger = WallPost({'topic':'feed','id':4,'name':'Ana','text':'Público'});
final author = WallPost({'topic':'feed','id':3,'name':'Ana','text':'Estreno #Anime','authorKey':key});
final friend = WallPost({'topic':'feed','id':2,'name':'Mar','text':'Nuevo #Anime','isFriend':true});

class _Community extends Community {
  _Community(){ code = 'ABCDEF123456'; name = 'Sol'; }
  @override
  Future<Json> forum(String action, Json args) async => {
    'entries':[stranger.row, author.row, friend.row], 'feedVersion':2,
  };
}

class _Contacts extends Community {
  _Contacts() { code='ABCDEF123456'; }
  int reads = 0;
  void changed(bool accepted) {
    contacts = accepted ? [{'kind':'friend','code':'000000000001'}] : [];
    notifyListeners();
  }
  @override
  Future<Json> forum(String action,Json args) async {
    reads++;
    return {'feedVersion':2,'entries':[{...friend.row,'isFriend':friends.isNotEmpty}]};
  }
}

void main() {
  NewsExtension outlet(String name) => NewsExtension.fromJson({
    'name': name, 'home': 'https://$name.test/', 'article': 'article',
    'headline': 'a', 'icon': '', 'imageHosts': <String>[], 'batch': 12,
  });

  test('merge by date, deduplicate before unread priority and respect the selected outlet', () async {
    final a = outlet('one'), b = outlet('two');
    final recent = NewsStory(a, '¡Tráiler de la temporada 2!', a.home.resolve('n/?utm_source=x'),
        null, DateTime(2026, 12, 29, 10));
    final sameLink = NewsStory(a, 'Otro titular', a.home.resolve('n'), null, null);
    final sameTitle = NewsStory(b, 'Trailer de la temporada 2', b.home.resolve('copia'),
        null, DateTime(2026, 12, 29, 9));
    final earlier = NewsStory(b, 'Tráiler de la temporada 1', b.home.resolve('otra'),
        null, DateTime(2026, 12, 29, 8));
    final old = NewsStory(a, 'Antigua', a.home.resolve('old'), null, DateTime(2026, 12, 28, 23));
    final undated = NewsStory(b, 'Sin fecha', b.home.resolve('unknown'), null, null);
    final feeds = [NewsFeed(a), NewsFeed(b)];
    await feeds.first.advance((_) async => NewsBatch([old, sameLink, recent], false));
    await feeds.last.advance((_) async => NewsBatch([undated, earlier, sameTitle], false));
    final prefs = WallPrefs('profile');
    List<Object> mix([NewsExtension? only]) => prefs.mix([], feeds, WallFilter.news, '', only);
    expect(mix(), [recent, earlier, old, undated]);
    expect(mix(b), [sameTitle, earlier, undated]);
    prefs.holdOrder();
    prefs.markRead(recent);
    expect(prefs.hasRead(sameLink), isTrue);
    expect(mix().first, recent);
    prefs.resumeOrder();
    expect(mix(), [earlier, recent, old, undated]);
    prefs.unreadFirst = false;
    expect(mix().first, recent);
    final restored = WallPrefs('profile')..restore(prefs.toJson(), [a, b]);
    expect(restored.hasRead(recent), isTrue);
    expect(restored.unreadFirst, isFalse);
    restored.markRead(recent, read: false);
    expect(restored.hasRead(recent), isFalse);
  });

  test('use the freshest loaded cards across page boundaries and bound the read history', () async {
    final s = outlet('anime');
    final feed = NewsFeed(s);
    final stories = List.generate(501, (i) => NewsStory(s, 'Nota $i', s.home.resolve('$i'),
        null, DateTime(2026, 12, 29, 0, i)));
    await feed.advance((_) async => NewsBatch(stories, false));
    final prefs = WallPrefs('a');
    final items = prefs.mix([], [feed], WallFilter.news, '', null);
    expect(items, hasLength(s.batch));
    expect(items.first, stories.last);
    for (final story in stories) { prefs.markRead(story); }
    expect(prefs.hasRead(stories.first), isFalse);
    expect(prefs.hasRead(stories.last), isTrue);
    expect(prefs.toJson()['read'], hasLength(500));
    expect(prefs.toJson().toString(), isNot(contains('anime.test')));
  });

  testWidgets('refresh visible news every 15 minutes and on returning after 5', (tester) async {
    final source = outlet('anime');
    var now = DateTime(2026, 12, 29, 12);
    var calls = 0;
    final page = NewsPage(community: Community(), sources: [source], clock: () => now,
        fetch: (s, page) async {
          calls++;
          return NewsBatch([NewsStory(s, 'Nota $calls', s.home.resolve('$calls'), null, now)], false);
        });
    Future<void> show(bool visible) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: TickerMode(enabled: visible, child: page))));
      await tester.pumpAndSettle();
    }
    Future<void> minutes(int n) async {
      final duration = Duration(minutes: n);
      now = now.add(duration);
      await tester.pump(duration);
      await tester.pumpAndSettle();
    }
    await show(false);
    expect(calls, 0);
    await show(true);
    expect(calls, 1);
    await show(false);
    await minutes(4);
    await show(true);
    expect(calls, 1);
    await show(false);
    await minutes(1);
    await show(true);
    expect(calls, 2);
    await minutes(14);
    expect(calls, 2);
    await minutes(1);
    expect(calls, 3);
    expect(find.text('Updated · 12:20'), findsOneWidget);
    await show(false);
    await minutes(30);
    expect(calls, 3);
    await show(true);
    expect(calls, 4);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('new headlines wait while scrolled down until explicitly accepted', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var now = DateTime(2026, 12, 29, 12);
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NewsPage(
      community: Community(), sources: [outlet('anime')], clock: () => now,
      fetch: (s, _) async {
        calls++;
        return NewsBatch(List.generate(10, (i) => NewsStory(s, 'Nota $calls-$i',
            s.home.resolve('$calls-$i'), null, now.subtract(Duration(minutes: i)))), false);
      },
    ))));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Nota 1-0'), const Offset(0, -340));
    await tester.pumpAndSettle();
    final controller = tester.widget<ListView>(find.byType(ListView).first).controller!;
    final before = controller.offset;
    expect(before, greaterThan(0));
    now = now.add(const Duration(minutes: 15));
    await tester.pump(const Duration(minutes: 15));
    await tester.pumpAndSettle();
    expect(controller.offset, before);
    expect(find.text('Nota 2-0'), findsNothing);
    await tester.tap(find.text('Show new stories'));
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    expect(find.text('Nota 2-0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('friends update while the wall stays open without polling on unrelated changes', (tester) async {
    final community = _Contacts();
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:NewsPage(
      community:community,sources:const [],
    ))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Friends'));
    await tester.pumpAndSettle();
    expect(find.text('Nuevo #Anime'),findsNothing);
    community.changed(true);
    await tester.pumpAndSettle();
    expect(find.text('Nuevo #Anime'),findsOneWidget);
    community.changed(true);
    await tester.pumpAndSettle();
    expect(community.reads,2);
    community.changed(false);
    await tester.pumpAndSettle();
    expect(find.text('Nuevo #Anime'),findsNothing);
    expect(community.reads,3);
  });
  test('friends and follows do not depend on display names or network order', () {
    final source = NewsExtension.fromJson({
      'name':'Kudasai', 'home':'https://somoskudasai.com/', 'article':'article',
      'headline':'a', 'icon':'/icon.png', 'imageHosts':<String>[], 'batch': 10,
    });
    final story = NewsStory(source, 'Estreno', source.home.resolve('/estreno/'), null, null, category:'Cine');
    final f = NewsFeed(source)..visible = 1;
    f.articles[story.url] = story;
    final prefs = WallPrefs('a');
    prefs.following[key] = 'Nombre anterior';
    prefs.savedPosts.add(3);
    prefs.savedNews[story.url] = story;
    final restored = WallPrefs('a')..restore(prefs.toJson(), [source]);
    expect(restored.key, isNot(WallPrefs('b').key));
    expect(prefs.toJson().toString(), isNot(contains('Estreno #Anime')));
    List<Object> mix(WallFilter filter, [String q='']) =>
        restored.mix([stranger,author,friend],[f],filter,q,null);
    expect(mix(WallFilter.all),[author,story,friend,stranger]);
    expect(mix(WallFilter.following),[author]);
    expect(mix(WallFilter.friends),[friend]);
    expect(mix(WallFilter.news,'cine'),[story]);
    expect(mix(WallFilter.saved),hasLength(2));
    expect(restored.topics(mix(WallFilter.all)).first,'#Anime');
    expect(restored.topics([story,WallPost({'text':'#cine'})]),['Cine']);
    restored.disabled.add(source.home.host);
    expect(mix(WallFilter.news),isEmpty);
    final unsafe = WallPrefs(null)..restore({'links':[
      {'url':'https://bad.example/','host':source.home.host,'title':'Other'}
    ]},[source]);
    expect(unsafe.savedNews,isEmpty);
  });
  test('reader omits scripts, ads, comments and navigation', () {
    expect(NewsExtension.paragraphs('<nav>Other</nav><article><h2>Cine</h2><p>A &amp; B</p>'
        '<script>bad()</script><aside><p>Ads</p></aside><div class="comments"><p>Spam</p></div></article>'),
        ['Cine','A & B']);
  });
  testWidgets('source switches and article actions render together', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280,950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final source = NewsExtension.fromJson({
      'name':'Kudasai', 'home':'https://somoskudasai.com/', 'article':'article',
      'headline':'a', 'icon':'', 'imageHosts':<String>[], 'batch':10,
    });
    final story = NewsStory(source, 'Estreno', source.home.resolve('/estreno/'), null, null);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NewsPage(
      community:Community(),sources:[source],
      fetch:(_,_) async => NewsBatch([story],false),
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Estreno'),findsOneWidget);
    expect(find.byType(SwitchListTile),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  for (final size in [const Size(1100,760),const Size(360,650)]) {
    testWidgets('wall can be filtered on $size',(tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: NewsPage(
          community:_Community(),sources:const []))));
      await tester.pumpAndSettle();
      expect(find.text('Community and news'),findsOneWidget);
      await tester.tap(find.text('Friends'));
      await tester.pumpAndSettle();
      expect(find.text('Nuevo #Anime'),findsOneWidget);
      expect(find.text('Público'),findsNothing);
      expect(tester.takeException(),isNull);
    });
  }
}
