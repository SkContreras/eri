import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'watch_party_native.dart';

/// A local PCM fixture keeps this test independent of servers, codecs, audio
/// devices and ffmpeg executables. Thirty seconds leaves playback active when
/// the test requests disposal; the test waits for a position event, not a delay.
Future<File> _writeSilentWav(Directory directory) async {
  const sampleRate = 8000;
  const bytesPerSample = 2;
  const dataSize = sampleRate * bytesPerSample * 30;
  final bytes = Uint8List(44 + dataSize);
  final header = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  header.setUint32(4, 36 + dataSize, Endian.little);
  bytes.setRange(8, 12, 'WAVE'.codeUnits);
  bytes.setRange(12, 16, 'fmt '.codeUnits);
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM.
  header.setUint16(22, 1, Endian.little); // Mono.
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * bytesPerSample, Endian.little);
  header.setUint16(32, bytesPerSample, Endian.little);
  header.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  header.setUint32(40, dataSize, Endian.little);
  return File('${directory.path}/silence.wav').writeAsBytes(bytes, flush: true);
}

/// Only inspect this process; task entries may disappear while /proc is read.
Map<int, String> _threads() {
  final threads = <int, String>{};
  for (final entry in Directory('/proc/$pid/task').listSync()) {
    final tid = int.tryParse(entry.path.split('/').last);
    if (tid == null) continue;
    try {
      final name = File('${entry.path}/comm').readAsStringSync().trim();
      threads[tid] = name;
    } on FileSystemException {
      if (Directory(entry.path).existsSync()) rethrow;
    }
  }
  return threads;
}

// mpv versions use either prefixed names or these unprefixed worker names.
// Do not treat every new Dart/Flutter/FFmpeg thread as an mpv-owned worker.
bool _isMpvThread(String name) =>
    name.startsWith('mpv/') ||
    name.startsWith('lua/') ||
    const {'core', 'demux', 'ao', 'libmpv_render'}.contains(name);

void main() {
  test(
    'native disposal drain completes and retires observed mpv workers',
    () async {
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['ERI_TEST_LIBMPV'],
      );
      final baseline = _threads();
      final directory = await Directory.systemTemp.createTemp('eri-shutdown-');
      Player? player;
      Future<void>? disposal;
      StreamSubscription<Duration>? positionSubscription;
      StreamSubscription<String>? errorSubscription;
      final errors = <String>[];
      try {
        final file = await _writeSilentWav(directory);
        final current = player = Player(
          configuration: const PlayerConfiguration(
            vo: 'null',
            muted: true,
            protocolWhitelist: ['file', 'data'],
          ),
        );
        errorSubscription = current.stream.error.listen(errors.add);
        final native = current.platform as NativePlayer;
        await native.setProperty('ao', 'null');
        await current
            .open(Media(file.uri.toString()), play: false)
            .timeout(const Duration(seconds: 15));
        final advanced = Completer<void>();
        positionSubscription = current.stream.position.listen((position) {
          if (position > Duration.zero && !advanced.isCompleted) {
            advanced.complete();
          }
        });
        await current.play();
        await advanced.future.timeout(
          const Duration(seconds: 15),
          onTimeout: () => fail('Local mpv playback did not advance: $errors'),
        );
        expect(current.state.duration, greaterThan(Duration.zero));
        final activeThreads = _threads()
          ..removeWhere(
            (tid, name) => baseline.containsKey(tid) || !_isMpvThread(name),
          );

        // Player.dispose still uses upstream's delayed native destruction.
        // Only the new public drain is the native completion barrier.
        await (disposal = current.dispose());
        await MediaKit.waitForPendingDisposals().timeout(
          const Duration(seconds: 20),
        );
        final remaining = _threads()
          ..removeWhere((tid, _) => !activeThreads.containsKey(tid));
        expect(
          remaining,
          isEmpty,
          reason: 'The native drain returned with mpv workers still alive.',
        );
        if (activeThreads.isEmpty) {
          print(
            'Native disposal completed; this mpv build exposed no '
            'recognized worker names for the additional /proc check.',
          );
        } else {
          print(
            'Native disposal completed; ${activeThreads.length} observed '
            'mpv workers exited.',
          );
        }
      } finally {
        await positionSubscription?.cancel();
        await errorSubscription?.cancel();
        try {
          if (player != null) await (disposal ??= player.dispose());
          await MediaKit.waitForPendingDisposals().timeout(
            const Duration(seconds: 20),
          );
        } finally {
          await directory.delete(recursive: true);
        }
      }
    },
    skip:
        !Platform.isLinux ||
        Platform.environment['ERI_NATIVE_SHUTDOWN_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 1)),
  );
  registerNativePartyTest();
}
