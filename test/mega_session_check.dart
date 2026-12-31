import 'dart:convert';
import 'dart:io';
import 'package:jiruhub/services/media/mega_playback.dart';

void check(bool ok) {
  if (!ok) throw StateError('MEGA session check failed');
}

Future<void> main(List<String> args) async {
  if (args.isNotEmpty) {
    final lines = stdin.transform(utf8.decoder).transform(const LineSplitter());
    await for (final file in lines) {
      check(file.startsWith('https://mega.nz/file/'));
      stdout.writeln('ERI_MEGA ${args.first}');
    }
    return;
  }
  final key = 'a' * 43;
  final file = 'https://mega.nz/file/abcdefgh#$key';
  for (final part in ['#!abcdefgh!', 'embed/!abcdefgh!', 'embed/abcdefgh#']) {
    check(MegaPlayback.canonical('https://mega.co.nz/$part$key') == file);
  }
  for (final invalid in [
    file.substring(1),
    '$file?',
    file.replaceFirst('file', 'folder'),
    file.replaceFirst('mega.nz', 'mega.nz.invalid'),
    file.replaceFirst('https', 'http'),
  ]) {
    check(MegaPlayback.canonical(invalid) == null);
  }
  HttpServer? bound;
  for (var port = 57100; port < 57200; port++) {
    try {
      bound = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      break;
    } on SocketException {
      continue;
    }
  }
  final local = bound!;
  var hits = 0;
  local.listen((r) async {
    hits++;
    check(
      r.headers.value('cookie') == null && r.headers.value('referer') == null,
    );
    check(r.headers.value('range') == 'bytes=2-4');
    r.response.statusCode = 206;
    r.response.headers.set('content-range', 'bytes 2-4/6');
    r.response.contentLength = 3;
    r.response.write('cde');
    await r.response.close();
  });
  var starts = 0;
  var target = 'https://example.org:55555/bad';
  final player = MegaPlayback(
    launch: (cwd) {
      starts++;
      return Process.start(Platform.resolvedExecutable, [
        Platform.script.toFilePath(),
        target,
      ], workingDirectory: cwd);
    },
  );
  final client = HttpClient();
  try {
    check(await player.open(file) == null);
    target = 'http://127.0.0.1:${local.port}/private';
    final urls = await Future.wait([player.open(file), player.open(file)]);
    check(starts == 2 && urls.first == urls.last);
    final url = Uri.parse(urls.first!);
    check(!url.path.contains('private') && !url.path.contains(key));
    final invalid = await (await client.getUrl(
      url.replace(path: '/bad'),
    )).close();
    check(invalid.statusCode == 404 && hits == 0);
    await invalid.drain<void>();
    final request = await client.getUrl(url);
    request.headers.set('Range', 'bytes=2-4');
    request.headers.set('Cookie', 'do-not-forward');
    request.headers.set('Referer', 'https://example.org');
    final response = await request.close();
    check(
      response.statusCode == 206 &&
          response.headers.value('content-range') == 'bytes 2-4/6',
    );
    check(await response.transform(utf8.decoder).join() == 'cde' && hits == 1);
    player.reset();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      await (await client.getUrl(url)).close();
      check(false);
    } on IOException {
      /* closed */
    }
    stdout.writeln('MEGA session OK');
  } finally {
    player.reset();
    client.close(force: true);
    await local.close(force: true);
  }
}
