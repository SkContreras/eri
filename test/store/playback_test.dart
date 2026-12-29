import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/store/library.dart';
import 'package:jiruhub/store/media_files.dart';
import 'package:jiruhub/store/player.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Store asks its own engine before requesting Windows D3D11', () async {
    const channel = MethodChannel('com.alexmercerind/media_kit_video');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var probes = 0;
    Future<({bool hardware, String? hwdec})> windows() =>
        storeRenderConfiguration(isWindows: true, isLinux: false);
    const software = (hardware: false, hwdec: 'no');
    const gpu = (hardware: true, hwdec: 'auto-copy');
    for (final available in [true, false, null]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'Sameeri.HasHardwareAdapter');
        probes++;
        return available;
      });
      expect(await windows(), available == true ? gpu : software);
    }
    expect(
      await storeRenderConfiguration(isWindows: false, isLinux: true),
      gpu,
    );
    expect(probes, 3);
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'DXGI'),
    );
    expect(await windows(), software);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await windows(), software);
  });

  test('Un intento fallido de audio no descarta un vídeo válido', () {
    expect(localFileFailure('Failed to open audio device'), isFalse);
    expect(
      localFileFailure('Could not open/initialize audio device -> no sound.'),
      isFalse,
    );
    expect(
      localFileFailure('Hardware decoder failed, falling back to software'),
      isFalse,
    );
    expect(localFileFailure('Failed to open file'), isTrue);
    expect(localFileFailure('Unrecognized file format.'), isTrue);
  });

  final nativeLibrary = Platform.environment['SAMEERI_STORE_LIBMPV'];
  test(
    'Decodifica la muestra, pausa y reanuda en una ruta local con espacios',
    () async {
      MediaKit.ensureInitialized(libmpv: nativeLibrary);
      final temp = await Directory.systemTemp.createTemp('Sameeri ');
      final sample = File('assets/sample.mp4');
      final source = sample.existsSync() ? sample : File('store/atardecer.mp4');
      final file = await source.copy(p.join(temp.path, 'Vídeo 24 #1.mp4'));
      final item = LibraryVideo.local(file.path)!;
      final verified = await StoreFiles(temp).playable(item);
      expect(verified, isNotNull);
      expect(localConfiguration.protocolWhitelist, equals(['file']));
      final player = Player(configuration: localConfiguration);
      final errors = <String>[];
      final subscription = player.stream.error.listen(errors.add);
      try {
        final native = player.platform as NativePlayer;
        await native.setProperty('vid', 'auto');
        await native.setProperty('vo', 'null');
        await native.setProperty('ao', 'null');
        await configureLocalPlayer(player);
        expect(await native.getProperty('load-scripts'), 'no');
        expect(await native.getProperty('config'), 'no');
        expect(await native.getProperty('cache-on-disk'), 'no');
        expect(await native.getProperty('sub-auto'), 'no');
        expect(await native.getProperty('access-references'), 'no');
        expect(await native.getProperty('ordered-chapters'), 'no');
        await player.open(Media(verified!.uri.toString()), play: false);
        await player.play();
        await player.stream.position
            .firstWhere((t) => t.inMilliseconds >= 250)
            .timeout(
              const Duration(seconds: 15),
              onTimeout: () => fail(errors.join(', ')),
            );
        expect(player.state.duration.inSeconds, 19);
        expect(player.state.width, 960);
        expect(player.state.height, 540);
        expect(player.state.tracks.audio.map((t) => t.codec), contains('aac'));
        expect(player.state.tracks.video.map((t) => t.codec), contains('h264'));
        await player.pause();
        await player.seek(const Duration(seconds: 6));
        await player.play();
        await player.stream.position
            .firstWhere((t) => t.inMilliseconds >= 6300)
            .timeout(
              const Duration(seconds: 15),
              onTimeout: () => fail(errors.join(', ')),
            );
        expect(errors, isEmpty);
      } finally {
        await subscription.cancel();
        await player.dispose();
        await MediaKit.waitForPendingDisposals();
        await temp.delete(recursive: true);
      }
    },
    skip: nativeLibrary == null,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
