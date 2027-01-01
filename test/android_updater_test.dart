import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/android_updater.dart';

class _Client extends Fake implements HttpClient {
  _Client(this.data);
  final List<int> data;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request(data);
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.data);
  final List<int> data;
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, isFalse);
    return _Response(data);
  }
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.data);
  final List<int> data;
  @override
  bool get isRedirect => false;
  @override
  int get statusCode => 200;
  @override
  int get contentLength => -1;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(data).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const app = 'com.skcontreras.eri';
  const trial = '$app.trial';
  final data = [1, 2, 3, 4];
  final asset = {
    'name': 'Eri-0.1.31-Android.apk',
    'digest': 'sha256:${sha256.convert(data)}',
    'size': data.length,
    'browser_download_url': 'https://example.net/not-eri.apk',
  };
  final beta = {...asset, 'name': 'Eri-0.1.31-Android-Prueba.apk'};
  test('package and release channel must agree, URLs come from Eri', () {
    final list = [asset, beta];
    final update = AndroidRelease.select('v0.1.31', list, app)!;
    expect(
      update.url.toString(),
      'https://github.com/SkContreras/eri/releases/download/v0.1.31/Eri-0.1.31-Android.apk',
    );
    expect(
      AndroidRelease.select('v0.1.31', list, trial)!.version,
      '0.1.31-prueba',
    );
    expect(AndroidRelease.select('v0.1.31', [asset], trial), isNull);
    expect(AndroidRelease.select('v0.1.31', [beta], app), isNull);
    expect(AndroidRelease.select('v0.1.31', list, '$app.tv'), isNull);
    expect(AndroidRelease.select('v0.1.31', [asset, asset], app), isNull);
    expect(AndroidRelease.select('../v0.1.31', list, app), isNull);
    for (final bad in [
      {'size': 0},
      {'size': 1 << 30},
      {'digest': null},
      {'digest': 'abc'},
    ]) {
      expect(
        AndroidRelease.select('v0.1.31', [
          {...asset, ...bad},
        ], app),
        isNull,
      );
    }
  });
  test('only HTTPS release hosts are accepted', () {
    expect(
      AndroidRelease.allowedRedirect(
        Uri.parse('https://release-assets.githubusercontent.com/asset'),
      ),
      isTrue,
    );
    for (final u in [
      'https://github.com.example.org',
      'http://github.com',
      'https://user@github.com',
      'https://github.com:8443',
    ]) {
      expect(AndroidRelease.allowedRedirect(Uri.parse(u)), isFalse);
    }
  });
  test(
    'reuse only the exact cached APK and reject corruption or truncation',
    () async {
      final folder = await Directory.systemTemp.createTemp('eri-test-apk');
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/update.apk');
      final release = AndroidRelease.select('v0.1.31', [asset], app)!;
      expect(await release.matches(file), isFalse);
      await file.writeAsBytes([1, 2, 3]);
      expect(await release.matches(file), isFalse);
      await file.writeAsBytes([1, 2, 3, 5]);
      expect(await release.matches(file), isFalse);
      await file.writeAsBytes(data);
      expect(await release.matches(file), isTrue);
      final closed = HttpClient()..close(force: true);
      await release.download(
        closed,
        file,
        (_) => fail('cached file should not be downloaded again'),
      );
    },
  );
  test('partial and changed downloads never reach the installer', () async {
    final folder = await Directory.systemTemp.createTemp('eri-stream-test');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/update.apk');
    final release = AndroidRelease.select('v0.1.31', [asset], app)!;
    for (final invalid in [
      [1],
      [1, 2, 3, 5],
      [1, 2, 3, 4, 5],
    ]) {
      await expectLater(
        release.download(_Client(invalid), file, (_) {}),
        throwsFormatException,
      );
      expect(folder.listSync(), isEmpty);
    }
    final progress = <double?>[];
    await release.download(_Client(data), file, progress.add);
    expect(progress, [1.0, null]);
    expect(file.readAsBytesSync(), data);
  });
}
