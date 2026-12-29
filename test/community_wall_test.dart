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
