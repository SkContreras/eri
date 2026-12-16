import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/volume_space.dart';

void main() {
  late Directory profile;
  setUp(() async {
    profile = await Directory.systemTemp.createTemp('eri space-');
    await File('${profile.path}/sentinel').writeAsString('untouched');
  });
  tearDown(() async {
    expect(await File('${profile.path}/sentinel').readAsString(), 'untouched');
    await profile.delete(recursive: true);
  });

  test('zero and near-zero free bytes do not reach the native open', () async {
    for (final free in [-1024, 0, 4096, 1024 * 1024 - 1]) {
      var opened = false;
      final future = checkProfileSpace(
        profile,
        probe: (folder) async {
          expect(folder.path, profile.path);
          return free;
        },
      ).then((_) => opened = true);
      await expectLater(future, throwsA(isA<InsufficientProfileSpace>()));
      expect(opened, isFalse);
    }
    await checkProfileSpace(profile, probe: (_) async => 29847552);
    expect(profile.listSync(), hasLength(1));
  });

  test(
    'a missing df uses a temporary write and leaves no check files',
    () async {
      await checkProfileSpace(profile, probe: (_) async => null);
      expect(profile.listSync(), hasLength(1));
    },
  );

  test('reports low capacity separately from unrelated filesystem errors', () {
    expect(diskIsFull(const InsufficientProfileSpace()), isTrue);
    expect(
      diskIsFull(
        FileSystemException(
          'full',
          '',
          OSError('full', Platform.isWindows ? 112 : 28),
        ),
      ),
      isTrue,
    );
    expect(
      diskIsFull(
        const FileSystemException('denied', '', OSError('denied', 13)),
      ),
      isFalse,
    );
    expect(diskIsFull(const FormatException()), isFalse);
  });

  test('Linux probes the actual volume of a path with spaces', () async {
    expect(await volumeFreeBytes(profile), greaterThan(0));
  }, skip: !Platform.isLinux);

  // Optional native integration case. Only a harness-provided, already full
  // test mount is used, never the user's profile or the host filesystem.
  test(
    'a full test mount prevents all profile stores and native startup',
    () async {
      final volume = Directory(Platform.environment['ERI_TEST_FULL_VOLUME']!);
      expect(await volumeFreeBytes(volume), 0);
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: volume,
        cacheDirectory: profile,
      );
      var opening = false;
      await expectLater(
        JiruHubStorage.ensureInitialized(
          beforeDatabase: () async {
            opening = true;
          },
        ),
        throwsA(isA<InsufficientProfileSpace>()),
      );
      expect(opening, isFalse);
      expect(Directory(JiruHubDirectory.getDirectory).listSync(), isEmpty);
    },
    skip:
        !Platform.isLinux ||
        Platform.environment['ERI_TEST_FULL_VOLUME'] == null,
  );
}
