// Temporary profile-build hooks. See instrument.py for the insertion points.
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'package:jiruhub/views/widgets/grid_item_tile.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:window_manager/window_manager.dart';

final root = Platform.environment['ERI_PROBE_ROOT']!;
final _counts = <String, int>{};
final _frames = <ui.FrameTiming>[];
final _images = <String, int>{};
final _samples = <Map<String, Object>>[];
final _clock = Stopwatch()..start();
final _control = File('$root/go');
final _done = File('$root/done');
bool _running = false;

void hit(String name) {
  _counts[name] = (_counts[name] ?? 0) + 1;
}

class _LocalSource extends ExtensionService {
  _LocalSource(String id) {
    extension = Extension(package: id, name: id, author: 'fixture',
        version: '1', lang: 'es', license: '', type: ExtensionType.bangumi,
        webSite: 'https://example.invalid');
  }

  String get server => "http://127.0.0.1:${Platform.environment['ERI_POSTER_PORT']}";
  @override
  Future<ExtensionDetail> detail(String url) async {
    hit('detail.request');
    final related = url == '/next?x=1&y=2#chapter';
    return ExtensionDetail(
      title: related ? 'El último viaje' : 'El tren del atardecer',
      cover:'$server/scene.webp', backdrop:'$server/scene.webp',
      desc:'Un tren cruza la costa cada tarde. Cuando una carta olvidada llega a sus manos, dos amigos deciden seguir las vías hasta la última estación.',
      episodes:[ExtensionEpisodeGroup(title:'Temporada 1', audioLabel:'Subtitulado',urls:[
        for(int i=1;i<=12;i++) ExtensionEpisode(name:'Episodio $i',url:'$url/ep/$i',
          title:['La estación','Carta sin remitente','Luz de verano','Otro destino'][(i-1)%4],
          episodeNumber:i,durationSeconds:1440,thumbnail:'$server/scene.webp'),
      ])],
      related: [ExtensionListItem(title:'El último viaje', url:'/next?x=1&y=2#chapter',
        cover:'$server/scene.webp')]);
  }

  @override
  Future<List<ExtensionListItem>> latest(int page) async {
    hit('latest.$page');
    return List.generate(8, (i) => ExtensionListItem(
      title: 'Serie ${extension.package} $i', url: '/s/$page/$i',
      cover: Platform.environment['ERI_LANGUAGE']=='es' ?
        '$server/${['fixtureone','fixturetwo','fixturethree'].indexOf(extension.package)*8+i}.jpg' : null,
    ));
  }
}

Future<void> seed() async {
  if (!kProfileMode || !Platform.isLinux || !File('$root/fixture').existsSync()) {
    throw StateError('Expected a temporary Linux profile fixture');
  }
  final db = DatabaseService.db;
  if (await db.favorites.count() != 0) throw StateError('Nonempty library');
  await JiruHubStorage.settings.putAll({
    if (Platform.environment['ERI_LANGUAGE'] == 'es') SettingKey.language: 'es',
    SettingKey.autoCheckUpdate: false,
    SettingKey.homeConsentAnswered: true,
  });
  for (final name in ['fixtureone', 'fixturetwo', 'fixturethree']) {
    ExtensionUtils.runtimes[name] = _LocalSource(name);
  }
  final port = int.parse(Platform.environment['ERI_POSTER_PORT']!);
  final rows = List.generate(24, (i) => Favorite()
    ..title = 'Favorito $i'
    ..package = 'fixtureone'
    ..url = '/f/$i'
    ..type = ExtensionType.bangumi
    ..date = DateTime.utc(2025, 1, 1, 0, i)
    ..cover = 'http://127.0.0.1:$port/$i.jpg');
  await db.writeTxn(() => db.favorites.putAll(rows));
  final prior = ui.Image.onCreate;
  ui.Image.onCreate = (image) {
    prior?.call(image);
    final size = '${image.width}x${image.height}';
    _images[size] = (_images[size] ?? 0) + 1;
  };
  final binding = WidgetsBinding.instance;
  binding.addTimingsCallback(_frames.addAll);
  JiruHubStorage.settings.watch().listen((e) {
    if (e.key == SettingKey.windowSize) hit('hive.size');
    if (e.key == SettingKey.windowPosition) hit('hive.move');
  });
}

Future<void> _delay(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Map<String, Object> _snapshot() {
  final cache = PaintingBinding.instance.imageCache;
  final view = WidgetsBinding.instance.platformDispatcher.views.first;
  return {
    'clock': dev.Timeline.now,
    'counts': Map.of(_counts),
    'cacheBytes': cache.currentSizeBytes,
    'cacheEntries': cache.currentSize,
    'pending': cache.pendingImageCount,
    'live': cache.liveImageCount,
    'imageHandles': Map.of(_images),
    'rss': ProcessInfo.currentRss,
    'width': view.physicalSize.width,
    'height': view.physicalSize.height,
    'dpr': view.devicePixelRatio,
  };
}

List<T> visible<T extends Widget>() {
  final items=<T>[];
  void visit(Element e) {
    final w=e.widget;
    if(w is Offstage && w.offstage) return;
    if(w is T) items.add(w);
    e.visitChildren(visit);
  }
  visit(WidgetsBinding.instance.rootElement!);
  return items;
}

Future<void> shot(String name) async {
  final result = await Process.run('scrot', ['-o', '$root/$name.png']);
  if (result.exitCode != 0) throw StateError('Capture failed ${result.stderr}');
}

final gridBuilds=<int>[];
void gridBuilt() => gridBuilds.add(dev.Timeline.now);

Future<void> start(void Function(int) go) async {
  if (_running) return;
  _running = true;
  try {
    _clock.start();
    while (!await _control.exists()) {
      if (_clock.elapsed.inSeconds > 120) throw StateError('No VM connection');
      await _delay(100);
    }
    await _delay(2200);
    _samples.add({'target': 'initial', 'after': _snapshot()});
    for (var cycle = 1; cycle <= 4; cycle++) {
      for (final tab in [7, 1, 0]) {
        final target = {7: 'library', 1: 'search', 0: 'home'}[tab]!;
        final before = _snapshot();
        dev.Timeline.instantSync('ERI.$target.$cycle.start');
        final start = dev.Timeline.now;
        go(tab);
        await WidgetsBinding.instance.endOfFrame;
        final first = dev.Timeline.now;
        await _delay(1400);
        final after = _snapshot();
        dev.Timeline.instantSync('ERI.$target.$cycle.end');
        _samples.add({'cycle':cycle, 'target':target, 'before':before,
          'start':start, 'after':after, 'firstPostFrameUs':first-start});
        await _delay(250);
      }
    }
    // Drive real window-manager requests in a separate interval.
    final before = _snapshot();
    dev.Timeline.instantSync('ERI.resize.start');
    final size = await windowManager.getSize();
    for (var i = 1; i <= 20; i++) {
      await windowManager.setSize(Size(size.width - 4*i, size.height - 2*i));
      await _delay(40);
    }
    await _delay(1100);
    _samples.add({'target':'resize','before':before,'after':_snapshot()});
    dev.Timeline.instantSync('ERI.resize.end');
    await _delay(1500);
    await File('$root/metrics.json').writeAsString(jsonEncode({
      'profile': kProfileMode,
      'samples': _samples, 'gridBuilds':gridBuilds,
      'frames': [for (final f in _frames) {
        'number': f.frameNumber,
        'buildStart':f.timestampInMicroseconds(ui.FramePhase.buildStart),
        'rasterFinish':f.timestampInMicroseconds(ui.FramePhase.rasterFinish),
        'ui':f.buildDuration.inMicroseconds,
        'raster':f.rasterDuration.inMicroseconds,
        'total':f.totalSpan.inMicroseconds,
      }]
    }));
    await _done.writeAsString('ok');
    if (Platform.environment['ERI_CAPTURE'] == '1') {
      while (!await File('$root/capture').exists()) {
        await _delay(100);
      }
      final checks=<String,Object>{};
      Future<void> detail(String name,String url) async {
        await _delay(1800);
        await shot(name);
        final page=visible<DetailPage>().last;
        if(page.url!=url||visible<AnimeDetailView>().isEmpty) throw StateError('Incorrect target $name');
        checks[name]=[page.package,page.url,Get.find<MainController>().actions.length,
          page.searchCatalogHint!=null];
      }
      Future<void> back() async {
        router.pop();
        await _delay(900);
      }
      await windowManager.setSize(const Size(1280,720));
      await _delay(1000);
      go(1);
      await _delay(1000);
      await shot('descubrir');
      final card=visible<MediaPoster>().firstWhere((w)=>w.title.startsWith('Serie '));
      card.onTap();
      await detail('ficha','/s/1/0');
      visible<InkWell>().firstWhere((w)=>w.key==const ValueKey('detail-tab-related')).onTap!();
      await _delay(1200);
      await shot('relaciones');
      final deep = visible<MediaPoster>().firstWhere((w)=>w.title=='El último viaje');
      deep.onTap();
      deep.onTap();
      await detail('segunda','/next?x=1&y=2#chapter');
      await back();
      await detail('regreso','/s/1/0');
      await back();
      go(7);
      await _delay(1100);
      visible<GridItemTile>().firstWhere((w)=>w.title=='Favorito 23').onTap!();
      await detail('biblioteca','/f/23');
      await windowManager.setSize(const Size(760,560));
      await _delay(1100);
      await shot('compacta');
      await windowManager.setSize(const Size(1280,720));
      await _delay(900);
      await back();
      go(0);
      await _delay(1200);
      visible<MediaPoster>().firstWhere((w)=>w.title=='Favorito 23').onTap();
      await detail('inicio','/f/23');
      await back();
      await shot('vuelta');
      checks['calls']=_counts['detail.request']??0;
      checks['remaining']=Get.find<MainController>().actions.length;
      if (checks['calls'] != 4 || checks['remaining'] != 0 ||
          (checks['segunda'] as List).last != true ||
          (checks['regreso'] as List)[2] != 2) {
        throw StateError('Navigation regression: $checks');
      }
      await File('$root/check.json').writeAsString(jsonEncode(checks));
      await File('$root/captured').writeAsString('ok');
    }
  } catch (e, st) {
    stderr.writeln('ERI probe exception: $e\n$st');
    await _done.writeAsString('error');
  }
}
