// Temporary profile-build hooks. See instrument.py for the insertion points.
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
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

  @override
  Future<List<ExtensionListItem>> latest(int page) async {
    hit('latest.$page');
    return List.generate(8, (i) => ExtensionListItem(
      title: 'Serie ${extension.package} $i', url: '/s/$page/$i',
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
      'samples': _samples,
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
      final destinations = {0:'inicio',7:'biblioteca',1:'descubrir',5:'descargas',
          4:'ajustes',6:'identificar',2:'extensiones',8:'musica'};
      for (final width in [1280, 760]) {
        await windowManager.setSize(Size(width.toDouble(),width==1280?720:560));
        await _delay(900);
        for (final entry in destinations.entries) {
          if (entry.key!=0 || width!=1280) go(entry.key);
          await _delay(2000);
          final result = await Process.run('scrot', ['-o', '$root/$width-${entry.value}.png']);
          if (result.exitCode != 0) throw StateError('Capture failed ${result.stderr}');
        }
      }
      await File('$root/captured').writeAsString('ok');
    }
  } catch (e, st) {
    stderr.writeln('ERI probe exception: $e\n$st');
    await _done.writeAsString('error');
  }
}
