import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/buffered_log_writer.dart';

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sameeri-log-');
    file = File('${directory.path}/jiruhub.log');
  });

  tearDown(() async => directory.delete(recursive: true));

  test(
    'batches records in order and flush includes writes queued during I/O',
    () async {
      final writer = BufferedLogWriter(file);
      writer.add('first');
      final pending = writer.flush();
      writer.add('second');
      writer.add('日本語');
      expect(identical(pending, writer.flush()), isTrue);
      await pending;
      expect(await file.readAsString(), 'first\nsecond\n日本語\n');
      await writer.close();
    },
  );

  test(
    'keeps the previous per-record rotation boundary across a batch',
    () async {
      await file.writeAsString('old\n');
      final writer = BufferedLogWriter(file, maxFileBytes: 10);
      writer.add('12345'); // Exactly 10 bytes, including the existing file.
      writer.add(
        'x',
      ); // Crossing the limit discards this record and the old file.
      writer.add('new');
      await writer.close();
      expect(await file.readAsString(), 'new\n');
    },
  );

  test(
    'removes the file when the last record crosses the rotation limit',
    () async {
      final writer = BufferedLogWriter(file, maxFileBytes: 4);
      writer.add('over');
      await writer.close();
      expect(await file.exists(), isFalse);
    },
  );

  test('bounds pending RAM and reports discarded backlog', () async {
    final writer = BufferedLogWriter(file, maxPendingBytes: 8);
    writer.add('one');
    writer.add('two');
    writer.add('three');
    await writer.close();
    final output = await file.readAsString();
    expect(output, contains('2 log records omitted'));
    expect(output, endsWith('three\n'));
    expect(output, isNot(contains('one\n')));
    expect(output, isNot(contains('two\n')));
  });

  test('a failed write does not poison later flushes', () async {
    final errors = <Object>[];
    final target = File('${directory.path}/missing/log');
    final writer = BufferedLogWriter(
      target,
      onError: (error, stack) => errors.add(error),
    );
    writer.add('unavailable');
    await writer.flush();
    expect(errors, hasLength(1));
    await target.parent.create();
    writer.add('available');
    await writer.close();
    expect(await target.readAsString(), 'available\n');
  });

  test('close flushes pending data and rejects subsequent records', () async {
    final writer = BufferedLogWriter(
      file,
      flushInterval: const Duration(days: 1),
    );
    writer.add('before close');
    await writer.close();
    writer.add('after close');
    await writer.flush();
    expect(await file.readAsString(), 'before close\n');
  });
}
