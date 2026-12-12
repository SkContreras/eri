// Copied to lib/ only inside the detached release builds in linux.py.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';
import 'package:jiruhub/router/router.dart';

final enabled = Platform.environment['ERI_WORKLOAD'] == '1';
late final void Function(int) _go;
final _grid = Completer<void>();
final _sources = <String>{};
int _images = 0;
int _frames = 0;

void attach(void Function(int) go) {
  if (enabled) _go = go;
}

void grid(int count) {
  if (!enabled || _grid.isCompleted || count == 0) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!_grid.isCompleted) _grid.complete();
  });
}

Future<void> seed() async {
  if (!enabled) return;
  final root = Platform.environment['ERI_FIXTURE']!;
  final db = JiruHubStorage.database;
  if (!Platform.isLinux || !File('$root/fixture').existsSync() ||
      await db.favorites.count() != 0) {
    throw StateError('The workload needs a fresh temporary profile');
  }
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final origin = 'http://127.0.0.1:${server.port}';
  final bytes = await File(Platform.environment['ERI_IMAGE']!).readAsBytes();
  final page = '<html><title>Serie</title><!--${"x" * 98000}--></html>';
  server.listen((request) {
    if (request.uri.path.endsWith('.webp')) {
      _images++;
      request.response.headers.contentType = ContentType('image', 'webp');
      request.response.add(bytes);
    } else {
      _sources.add(request.uri.path);
      request.response.headers.contentType = ContentType.html;
      request.response.write(page);
    }
    unawaited(request.response.close());
  });
  for (final name in ['fixtureone', 'fixturetwo', 'fixturethree']) {
    ExtensionUtils.runtimes[name] = ExtensionService.deferred(
      Extension(package: name, name: name, author: 'fixture', version: '1',
          lang: 'es', license: '', type: ExtensionType.bangumi, webSite: origin),
      script: '''
export default class extends Extension {
  async latest(page) {
    const body = await this.request("/$name");
    const title = await this.querySelector(body, "title").text;
    if (title !== "Serie") throw new Error("Fixture parsing failed");
    return Array.from({length: 8}, (_, i) => ({
      title: title + " $name " + i,
      url: "/series/" + page + "/" + i,
      cover: "$origin/$name/" + i + ".webp"
    }));
  }
}
''',
    );
  }
  final rows = List.generate(120, (i) => Favorite()
    ..title = 'Favorito $i'
    ..package = 'fixtureone'
    ..url = '/f/$i'
    ..type = ExtensionType.bangumi
    ..date = DateTime.utc(2025, 1, 1, 0, i)
    ..cover = '$origin/saved/$i.webp');
  await db.writeTxn(() => db.favorites.putAll(rows));
}

int _ticks() {
  final raw = File('/proc/self/stat').readAsStringSync();
  final fields = raw.substring(raw.lastIndexOf(')') + 2).split(' ');
  return int.parse(fields[11]) + int.parse(fields[12]);
}

Map<String, int> _sample() {
  final cache = PaintingBinding.instance.imageCache;
  return {
    'rss': ProcessInfo.currentRss,
    'cache': cache.currentSizeBytes,
    'live': cache.liveImageCount,
    'limit': cache.maximumSizeBytes,
    'httpImages': _images,
    'sources': _sources.length,
    'ticks': _ticks(),
    'frames': _frames,
  };
}

Future<void> run() async {
  final binding = WidgetsBinding.instance;
  binding.addPersistentFrameCallback((_) => _frames++);
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  final timings = <ui.FrameTiming>[];
  void record(List<ui.FrameTiming> batch) => timings.addAll(batch);
  binding.addTimingsCallback(record);
  final before = _sample();
  final cycles = <Map<String, int>>[];
  final stress = Platform.environment['ERI_STRESS'] == '1';
  final count = stress ? 12 : 4;
  for (var i = 0; i < count; i++) {
    final times = <String, int>{};
    for (final index in [7, 1, 0]) {
      final watch = Stopwatch()..start();
      _go(index);
      await binding.endOfFrame;
      times['tab$index'] = watch.elapsedMicroseconds;
      if (i == 0 && index == 1) {
        await _grid.future.timeout(const Duration(seconds: 12));
        times['grid'] = watch.elapsedMicroseconds;
      }
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (router.routeInformationProvider.value.uri.path != desktopTabs[index]) {
        throw StateError('Wrong tab $index');
      }
    }
    cycles.add({...times, ..._sample()});
  }
  if (_sources.length != 3 || _images == 0) throw StateError('Missing fixture requests');
  // An explicit Flutter lifecycle event exercises both revisions identically
  // even on Xvfb, which has no desktop window manager.
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  await Future<void>.delayed(const Duration(seconds: 11));
  binding.removeTimingsCallback(record);
  final builds = timings.map((f) => f.buildDuration.inMicroseconds).toList()..sort();
  final raster = timings.map((f) => f.rasterDuration.inMicroseconds).toList()..sort();
  // Callback batches can include the last frame before tab navigation.
  // Keep separate distributions. Raster times here are software-rendered.
  int p95(List<int> values) =>
      values.isEmpty ? 0 : values[(values.length * .95).ceil() - 1];
  final hidden = _sample();
  await Future<void>.delayed(const Duration(seconds: 3));
  final idle = _sample();
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await binding.endOfFrame;
  await Future<void>.delayed(const Duration(milliseconds: 650));
  final resumed = _sample();
  final recovery = <String, Map<String, int>>{};
  if (stress) {
    binding.handleMemoryPressure();
    recovery['pressure'] = _sample();
    await Future<void>.delayed(const Duration(seconds: 46));
    recovery['recovered'] = _sample();
  }
  stderr.writeln('ERI_LOAD ${jsonEncode({
    'before': before, 'cycles': cycles, 'hidden': hidden, 'idle': idle,
    'resumed': resumed, 'timings': timings.length, ...recovery,
    'uiP95Us': p95(builds), 'rasterP95Us': p95(raster),
  })}');
  await binding.exitApplication(ui.AppExitType.required);
}
