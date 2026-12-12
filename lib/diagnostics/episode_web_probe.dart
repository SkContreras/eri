import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:ui' show AppExitType;
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/episode_web_session.dart';

/// Headed desktop CI. Only serves the locally generated, small WebM fixture.
/// No extension, user profile, login or internet access is involved.
Future<void> runEpisodeWebProbe() async {
  runApp(const MaterialApp(home: Scaffold(body: SizedBox.expand())));
  await WidgetsBinding.instance.endOfFrame;
  final report = File('sameeri-web-report.json');
  final stats = <String, Object>{'ok': false};
  final session = EpisodeWebSession();
  final temp = await Directory.systemTemp.createTemp('sameeri-web-probe-');
  HttpServer? server;
  try {
    final fixture = File('episode.webm');
    if (await fixture.length() > 1048576) throw StateError('Unexpected fixture size');
    final bytes = await fixture.readAsBytes();
    if (bytes.length < 4 || bytes.buffer.asByteData().getUint32(0) != 0x1a45dfa3) {
      throw StateError('Expected local WebM');
    }
    final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server = local;
    final base = Uri.parse('http://127.0.0.1:${local.port}/');
    final cookies = <String, bool>{};
    final pages = <String>{'one', 'two', 'three'};
    var downloads = 0;
    final resumed = Completer<void>();
    local.listen((request) async {
      final response = request.response;
      final name = request.uri.pathSegments.singleOrNull;
      try {
        if (request.headers.host != '127.0.0.1') {
          response.statusCode = 403;
        } else if (pages.contains(name)) {
          cookies[name!] = request.cookies.any((c) => c.name == 'fixture' && c.value == 'one');
          if (name == 'one') response.cookies.add(Cookie('fixture', 'one')..path = '/'..maxAge = 600);
          response.headers.contentType = ContentType.html;
          response.write('''
            <video src="/clip" muted autoplay playsinline controls loop></video>
            <script>
              const video = document.querySelector("video");
              let paused = false;
              video.onpause = () => { paused = true; };
              video.onplaying = () => { if (paused) fetch("/resumed"); };
            </script>
          ''');
        } else if (name == 'resumed') {
          if (!resumed.isCompleted) resumed.complete();
          response.statusCode = 204;
        } else if (name == 'clip') {
          downloads++;
          response.headers.set('Content-Type', 'video/webm');
          response.headers.set('Accept-Ranges', 'bytes');
          final range = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(
              request.headers.value('range') ?? '');
          int start = 0, end = bytes.length - 1;
          if (range != null) {
            start = int.parse(range[1]!);
            if (start > end) {
              response.statusCode = 416;
              await response.close();
              return;
            }
            end = (int.tryParse(range[2]!) ?? end).clamp(start, end).toInt();
            response.statusCode = 206;
            response.headers.set('Content-Range', 'bytes $start-$end/${bytes.length}');
          }
          response.contentLength = end - start + 1;
          response.add(bytes.sublist(start, end + 1));
        } else {
          response.statusCode = 404;
        }
        await response.close();
      } on IOException { /* A closing player may cancel reads. */ }
    });
    session.layout(0, 0, 640, 360);
    stats['rssBefore'] = ProcessInfo.currentRss;
    for (final page in pages) {
      final watch = Stopwatch()..start();
      stats['stage'] = page;
      final other = page == 'two';
      await session.open(base.resolve(page), '${temp.path}/${other ? "b" : "a"}',
          other ? EpisodeSessionMode.temporary : EpisodeSessionMode.persistent);
      while (watch.elapsed < const Duration(seconds: 22)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (session.state == EpisodeWebState.failed || session.state == EpisodeWebState.blocked) break;
        session.refresh();
        final s = session.sample;
        if (s != null && s.width == 160 && s.height == 90 && s.playing && s.positionMs > 100) break;
      }
      final sample = session.sample;
      stats['$page-ms'] = watch.elapsedMilliseconds;
      stats['$page-state'] = session.state.name;
      stats['$page-size'] = sample?.resolution ?? 'unknown';
      stats['$page-position'] = sample?.positionMs ?? 0;
      stats['videoRequests'] = downloads;
      stats['cookies'] = cookies;
      if (sample == null || sample.resolution != '160×90' || !sample.playing || sample.positionMs <= 100) {
        throw StateError('Video did not advance');
      }
      if (page == 'one') {
        session.visible(false);
        await Future<void>.delayed(const Duration(milliseconds: 700));
        session.visible(true);
        await resumed.future.timeout(const Duration(seconds: 5));
        stats['resumedAfterHide'] = true;
      }
      session.visible(false);
      await session.stop();
      session.visible(true);
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    stats['rssAfter'] = ProcessInfo.currentRss;
    stats['ok'] = cookies['one'] == false && cookies['two'] == false && cookies['three'] == true;
  } catch (error) {
    stats['error'] = error.runtimeType.toString();
  } finally {
    await session.stop();
    session.dispose();
    await server?.close(force: true);
    try { await temp.delete(recursive: true); } on FileSystemException { /* OS temp cleanup. */ }
    await report.writeAsString(jsonEncode(stats), flush: true);
    await ServicesBinding.instance.exitApplication(AppExitType.required);
  }
}
