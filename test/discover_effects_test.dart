import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/pages/search/discover_effects.dart';
import 'package:jiruhub/views/pages/search/discover_glass_theme.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'package:jiruhub/views/pages/search/discover_motion.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

import 'discover_catalog_test.dart' show result;
import 'discover_lighting_test.dart' show fixture, warm, cool, tick;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('persisted profiles select distinct resource budgets without exceeding F', () {
    const expected = {
      HomePerformanceProfile.economy: (w:256,h:384,colors:0,pending:0,extent:100.0),
      HomePerformanceProfile.balanced: (w:320,h:512,colors:64,pending:12,extent:220.0),
      HomePerformanceProfile.cinematic: (w:384,h:576,colors:96,pending:32,extent:220.0),
    };
    for (final entry in expected.entries) {
      final effects = DiscoverEffects.fromProfile(entry.key);
      final budget = entry.value;
      expect(DiscoverThumbnail.decodeSize(const Size(4096,4096),3,effects:effects),
        (width:budget.w,height:budget.h));
      expect(effects.paletteCapacity,budget.colors);
      expect(effects.maxPendingPalettes,budget.pending);
      expect(effects.cacheExtent,budget.extent);
      expect(budget.w,lessThanOrEqualTo(DiscoverThumbnail.maxWidth));
      expect(budget.h,lessThanOrEqualTo(DiscoverThumbnail.maxHeight));
    }
    expect(DiscoverEffects.economy.zoom,1);
    expect(DiscoverEffects.balanced.zoom,1.028);
    expect(DiscoverEffects.cinematic.zoom,1.04);
    expect(DiscoverEffects.economy.ambientDuration,Duration.zero);
    expect(DiscoverEffects.economy.shadows,isFalse);
    expect(DiscoverEffects.balanced.fullLighting,isFalse);
    expect(DiscoverEffects.cinematic.fullLighting,isTrue);
    expect(HomePerformanceProfile.parse('unknown'),HomePerformanceProfile.balanced);
    expect(DiscoverGlassTheme.posterFrame(Colors.cyan,active:true,shadows:false).boxShadow,isEmpty);
    expect(DiscoverGlassTheme.pillHalo(true,shadows:false).boxShadow,isEmpty);
  });

  test('downgrade cancels queued artwork and keeps one native extraction slot', () async {
    final image = await fixture();
    final calls = <Completer<DiscoverLight?>>[];
    final cache = DiscoverPaletteCache(capacity:4,maxPending:4,extractor: (_) {
      final next = Completer<DiscoverLight?>();
      calls.add(next);
      return next.future;
    });
    try {
      final original = cache.request('old',image);
      final queued = cache.request('queued',image);
      await tick();
      expect(calls,hasLength(1));
      cache.configure(capacity:0,maxPending:0);
      expect(await original,isNull);
      expect(await queued,isNull);
      expect(cache.pendingCount,1);
      expect(cache.cachedCount,0);
      expect(await cache.request('economy',image),isNull);
      cache.configure(capacity:2,maxPending:2);
      final resumed = cache.request('resumed',image);
      await tick();
      expect(calls,hasLength(1));
      expect(cache.pendingCount,2);
      calls.first.complete(warm);
      await tick();
      expect(cache.lookup('old'),isNull);
      expect(calls,hasLength(2));
      calls.last.complete(cool);
      expect(await resumed,cool);
      expect(cache.lookup('resumed'),cool);
      cache.configure(capacity:0,maxPending:0);
      expect(cache.cachedCount,0);
      expect(cache.pendingCount,0);
    } finally { cache.dispose(); image.dispose(); }
  });

  testWidgets('actual thumbnail providers use scoped caps while the legacy default stays unchanged', (tester) async {
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1800,2100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final effects in DiscoverEffects.values) {
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:Center(
        child:DiscoverEffectsScope(effects:effects,active:true,animations:true,
          child:const SizedBox(width:300,height:500,
            child:DiscoverThumbnail(url:'https://example.invalid/profile.png'))),
      ))));
      final image = tester.widget<Image>(find.byType(Image));
      final provider = image.image as ResizeImage;
      expect(provider.width,effects.thumbnailWidth);
      expect(provider.height,effects.thumbnailHeight);
      expect(provider.allowUpscaling,isFalse);
      expect(image.filterQuality,effects == DiscoverEffects.economy ? FilterQuality.low : FilterQuality.medium);
      expect(tester.takeException(),isNull);
    }
    expect(DiscoverThumbnail.decodeSize(const Size(4096,4096),3),(width:384,height:576));
  });

  testWidgets('profile changes keep catalog state, scroll position and bounds while replacing effects', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1648,850);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final sources = [result('A',List.generate(120,(i) =>
      ExtensionListItem(title:'Title $i',url:'/$i')))];
    Widget app(HomePerformanceProfile profile,{bool active = true,bool animations = true}) =>
      MaterialApp(home:Scaffold(body:TickerMode(enabled:active,child:UnifiedCatalog(
        sources:sources,query:'',type:null,controller:controller,
        onSearch:(_) {},onType:(_) {},onMore:() {},onSource:(_) {},
        performanceProfile:profile,animationsEnabled:animations,
      ))));
    final poster = find.byType(DiscoverPoster).first;
    final panel = find.byType(DiscoverGlassPanel);
    Iterable<DiscoverAmbientPainter> painters() =>
        tester.widgetList<CustomPaint>(find.descendant(of:panel,matching:find.byType(CustomPaint)))
          .map((paint) => paint.painter).whereType<DiscoverAmbientPainter>();
    DiscoverGlassRim rim() => tester.widgetList<CustomPaint>(
      find.descendant(of:poster,matching:find.byType(CustomPaint)))
        .map((paint) => paint.foregroundPainter).whereType<DiscoverGlassRim>().single;
    await tester.pumpWidget(app(HomePerformanceProfile.cinematic));
    await tester.pumpAndSettle();
    expect(painters().single.full,isTrue);
    expect(rim().highlights,2);
    final catalogState = tester.state(find.byType(UnifiedCatalog));
    final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    final cache = tester.widget<DiscoverPoster>(poster).paletteCache!;
    expect(cache.capacity,96);
    expect(cache.maxPending,32);
    final cell = tester.getSize(poster);
    scroll.jumpTo(280);
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(HomePerformanceProfile.balanced));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(UnifiedCatalog)),same(catalogState));
    expect(scroll.offset,280);
    expect(tester.getSize(poster),cell);
    expect(painters().single.full,isFalse);
    expect(rim().highlights,1);
    expect(tester.widget<DiscoverPoster>(poster).paletteCache,same(cache));
    expect(cache.capacity,64);
    expect(cache.maxPending,12);
    await tester.pumpWidget(app(HomePerformanceProfile.economy));
    await tester.pumpAndSettle();
    expect(scroll.offset,280);
    expect(tester.getSize(poster),cell);
    expect(painters(),isEmpty);
    expect(rim().highlights,0);
    expect(tester.widget<DiscoverPoster>(poster).paletteCache,isNull);
    expect(tester.widget<DiscoverPoster>(poster).ambient,isNull);
    expect(cache.capacity,0);
    expect(
      tester.widget<CustomScrollView>(find.byType(CustomScrollView)).scrollCacheExtent,
      const ScrollCacheExtent.pixels(100),
    );
    expect(tester.widget<TweenAnimationBuilder<DiscoverPosterVisual>>(
      find.byType(TweenAnimationBuilder<DiscoverPosterVisual>).first).duration,Duration.zero);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(app(HomePerformanceProfile.cinematic,active:false));
    await tester.pump();
    expect(painters(),isEmpty);
    expect(tester.widget<DiscoverPoster>(poster).paletteCache,isNull);
    expect(cache.capacity,0);
    await tester.pumpWidget(app(HomePerformanceProfile.cinematic,animations:false));
    await tester.pumpAndSettle();
    expect(painters().single.full,isTrue);
    expect(tester.widget<DiscoverPoster>(poster).paletteCache,same(cache));
    expect(cache.capacity,96);
    expect(tester.widget<TweenAnimationBuilder<DiscoverPosterVisual>>(
      find.byType(TweenAnimationBuilder<DiscoverPosterVisual>).first).duration,Duration.zero);
    expect(scroll.offset,280);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Discover preferences update the shared profile without touching metadata consent', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1648,850);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final changes = <HomePerformanceProfile>[];
    final consent = <bool>[];
    final rows = [result('A',[ExtensionListItem(title:'Fixture',url:'/a')])];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:StatefulBuilder(
      builder:(context,setState)=>UnifiedCatalog(
        sources:rows,query:'',type:null,controller:controller,
        onSearch:(_) {},onType:(_) {},onMore:() {},onSource:(_) {},
        performanceProfile:changes.lastOrNull ?? HomePerformanceProfile.balanced,
        onPerformanceProfileChanged:(value)=>setState(()=>changes.add(value)),
        onMetadataChanged:consent.add,
      ),
    ))));
    await tester.tap(find.byTooltip('search.preferences'));
    await tester.pumpAndSettle();
    final dropdown = find.byKey(const ValueKey('discover-performance-profile'));
    expect(tester.widget<DropdownButton<HomePerformanceProfile>>(dropdown).value,HomePerformanceProfile.balanced);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('search.performance-economy').last);
    await tester.pumpAndSettle();
    expect(changes,[HomePerformanceProfile.economy]);
    expect(consent,isEmpty);
    expect(tester.widget<DropdownButton<HomePerformanceProfile>>(dropdown).value,HomePerformanceProfile.economy);
    expect(tester.widget<Switch>(find.byType(Switch)).value,isFalse);
    expect(find.text('search.performance-shared'),findsOneWidget);
    expect(tester.widget<DiscoverPoster>(find.byType(DiscoverPoster).first).paletteCache,isNull);
    expect(tester.takeException(),isNull);
  });
}
