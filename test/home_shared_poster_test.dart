import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/pages/search/discover_effects.dart';
import 'package:jiruhub/views/pages/search/discover_glass_theme.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/discover_poster_caption.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:jiruhub/views/widgets/home/my_library.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';

import 'discover_catalog_test.dart' show result;

const feature = Featured(title:'Fixture anime',overview:'',meta:['TV · 2026'],
  backdrop:'',reason:'',match:null);

Widget app(Widget child,{HomePerformanceProfile profile=HomePerformanceProfile.balanced}) =>
  MaterialApp(home:Scaffold(body:HomePosterScope(profile:profile,animations:true,
    child:SingleChildScrollView(child:child))));

void main() {
  setUp(() { Get.testMode=true; Get.put(PaletteController()); });
  tearDown(() { Get.reset(); Get.testMode=false; });

  test('the old DiscoverPoster name and shared MediaPoster are the same widget type', () {
    expect(DiscoverPoster,MediaPoster);
    expect(storedArtworkFile('https://example.invalid/a.png'),isNull);
    expect(storedArtworkFile('ftp://example.invalid/a.png'),isNull);
    expect(storedArtworkFile('/tmp/history.png')?.path,'/tmp/history.png');
    expect(storedArtworkFile('file:///tmp/history.png')?.path,'/tmp/history.png');
  });

  testWidgets('recommendations and favorites use the shared renderer and preserve content', (tester) async {
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1400,1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final opened=<Featured>[];
    final favorite=Favorite()..package='source'..url='/favorite'
      ..type=ExtensionType.bangumi..title='Saved anime';
    await tester.pumpWidget(app(Column(children:[
      AnimeCatalogRail(title:'Para ti',subtitle:'Recomendaciones',items:[feature],onOpen:opened.add),
      MyLibrary(favorites:[favorite]),
    ])));
    final posters=tester.widgetList<MediaPoster>(find.byType(MediaPoster)).toList();
    expect(posters.map((p)=>p.title),['Fixture anime','Saved anime']);
    expect(posters.first.subtitle,'TV · 2026');
    expect(posters.first.paletteCache,isNotNull);
    expect(posters.last.paletteCache,same(posters.first.paletteCache));
    expect(find.byType(DiscoverPosterCaption),findsNWidgets(2));
    expect(find.byType(ShaderMask),findsNothing);
    await tester.tap(find.byType(MediaPoster).first);
    await tester.pumpAndSettle();
    expect(opened,[feature]);
    expect(tester.takeException(),isNull);
  });

  testWidgets('history retains episode, progress, remaining time and independent rating action', (tester) async {
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1100,800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final h=History()..package='source'..url='/episode'..title='History anime'
      ..type=ExtensionType.bangumi..episodeTitle='Episodio 3'
      ..progress='600'..totalProgress='1200'..episodeId=2..episodeGroupId=0;
    final rated=<History>[];
    await tester.pumpWidget(app(ContinueWatching(histories:[h],onRate:rated.add)));
    final poster=tester.widget<MediaPoster>(find.byType(MediaPoster));
    expect(poster.title,h.title);
    expect(poster.subtitle,h.episodeTitle);
    expect(poster.progress,.5);
    expect(poster.progressLabel,'50% · 10 min restantes');
    expect(tester.widget<LinearProgressIndicator>(
      find.byKey(const ValueKey('media-poster-progress'))).value,.5);
    await tester.tap(find.byTooltip('Valorar anime'));
    await tester.pumpAndSettle();
    expect(rated,[h]);
    expect(tester.takeException(),isNull);
  });

  testWidgets('home and Discover use identical card frame; profile changes keep rail state', (tester) async {
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1400,800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final rail=AnimeCatalogRail(title:'En tendencia',subtitle:'Hoy',
      items:List.generate(50,(i)=>Featured(title:'Anime $i',overview:'',meta:[],
        backdrop:'',reason:'',match:null)),onOpen:(_){});
    await tester.pumpWidget(app(rail,profile:HomePerformanceProfile.cinematic));
    await tester.pumpAndSettle();
    final first=find.byType(MediaPoster).first;
    final state=tester.state(find.byType(AnimeCatalogRail));
    final scroll=tester.widget<ListView>(find.byType(ListView)).controller!;
    final cache=tester.widget<MediaPoster>(first).paletteCache!;
    expect(cache.capacity,96);
    expect(find.byType(MediaPoster).evaluate().length,lessThan(50));
    scroll.jumpTo(250);
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(rail,profile:HomePerformanceProfile.economy));
    await tester.pumpAndSettle();
    expect(scroll.offset,250);
    expect(tester.state(find.byType(AnimeCatalogRail)),same(state));
    expect(tester.widget<MediaPoster>(first).paletteCache,isNull);
    expect(cache.capacity,0);
    expect(tester.widget<DiscoverEffectsScope>(find.byType(DiscoverEffectsScope)).effects,
      DiscoverEffects.economy);
    DiscoverGlassRim readRim(Finder poster)=>tester.widgetList<CustomPaint>(
      find.descendant(of:poster,matching:find.byType(CustomPaint)))
      .map((p)=>p.foregroundPainter).whereType<DiscoverGlassRim>().single;
    final home=readRim(first);
    expect(home.highlights,0);
    final query=TextEditingController();
    addTearDown(query.dispose);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
      sources:[result('Source',[ExtensionListItem(title:'Anime 0',url:'/0')])],
      query:'',type:null,controller:query,onSearch:(_){},onType:(_){},
      onMore:(){},onSource:(_){},performanceProfile:HomePerformanceProfile.economy,
    ))));
    await tester.pumpAndSettle();
    final search=readRim(find.byType(MediaPoster));
    expect(search.radius,home.radius);
    expect(search.highlights,home.highlights);
    expect(find.byType(DiscoverPosterCaption),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('individual source tile reuses poster and fires its original action', (tester) async {
    var opens=0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(
      child:SizedBox(width:156,height:240,child:GridItemTile(
        title:'Source result',subtitle:'Update',thumbnail:true,onTap:()=>opens++)),
    ))));
    expect(find.byType(MediaPoster),findsOneWidget);
    await tester.tap(find.byType(MediaPoster));
    await tester.pumpAndSettle();
    expect(opens,1);
    expect(tester.takeException(),isNull);
  });
}
