import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:jiruhub/store/library.dart';
import 'package:jiruhub/store/media_files.dart';
import 'package:jiruhub/store/player.dart';
import 'package:media_kit/media_kit.dart';

/// Explicit live check only. It transfers about 160 MB from Wikimedia.
void main() {
  final lib = Platform.environment['SAMEERI_STORE_LIBMPV'];
  final live = Platform.environment['SAMEERI_STORE_CHECK_CATALOG'] == '1';
  test(
    'Integridad y reproducción de los tres cortos públicos',
    () async {
      final dir = await Directory.systemTemp.createTemp('sameeri-verificar-');
      MediaKit.ensureInitialized(libmpv: lib);
      final files = StoreFiles(dir);
      try {
        for (final film in OpenAnimation.values) {
          final file = await files.download(film, (_) {});
          final verified = await files.playable(LibraryVideo.open(film));
          expect(verified?.path, file.path);
          final player = Player(configuration: localConfiguration);
          final errors = <String>[];
          final subscription = player.stream.error.listen(errors.add);
          try {
            final native = player.platform as NativePlayer;
            await native.setProperty('vid', 'auto');
            await native.setProperty('vo', 'null');
            await native.setProperty('ao', 'null');
            await configureLocalPlayer(player);
            await player.open(Media(file.uri.toString()));
            await player.stream.position
                .firstWhere((p) => p.inMilliseconds > 250)
                .timeout(
                  const Duration(seconds: 15),
                  onTimeout: () => fail(errors.toString()),
                );
            expect(player.state.width, greaterThan(0));
            expect(
              (player.state.duration.inMilliseconds - film.seconds * 1000)
                  .abs(),
              lessThan(2000),
            );
            stdout.writeln(
              'Obra: ${film.title}, ${file.lengthSync()} bytes, ${player.state.width}x${player.state.height}, duración ${player.state.duration}.',
            );
            expect(errors.where(localFileFailure), isEmpty);
          } finally {
            await subscription.cancel();
            await player.dispose();
            await MediaKit.waitForPendingDisposals();
          }
        }
        await files.clearCopies();
        expect(dir.listSync(), isEmpty);
      } finally {
        await files.cancel();
        await dir.delete(recursive: true);
      }
    },
    skip: !live || lib == null,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
