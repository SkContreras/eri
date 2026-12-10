import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Serial, batched file output. Producers never wait for disk on the UI isolate.
class BufferedLogWriter {
  BufferedLogWriter(
    this.file, {
    this.flushInterval = const Duration(milliseconds: 100),
    this.maxFileBytes = 10 * 1024 * 1024,
    this.maxPendingBytes = 1024 * 1024,
    this.onError,
  }) : assert(maxFileBytes > 0 && maxPendingBytes > 0);

  final File file;
  final Duration flushInterval;
  final int maxFileBytes;
  final int maxPendingBytes;
  final void Function(Object error, StackTrace stack)? onError;
  final _pending = Queue<List<int>>();
  int _pendingBytes = 0;
  int _dropped = 0;
  int? _fileBytes;
  Timer? _timer;
  Future<void>? _writing;
  bool _closed = false;

  void add(String message) {
    if (_closed) return;
    final bytes = utf8.encode('$message\n');
    // A stalled or failing disk must not turn diagnostic output into a RAM leak.
    // Keep the newest complete records and report any discarded backlog.
    if (bytes.length > maxPendingBytes) {
      _dropped++;
    } else {
      while (_pendingBytes + bytes.length > maxPendingBytes) {
        _pendingBytes -= _pending.removeFirst().length;
        _dropped++;
      }
      _pending.add(bytes);
      _pendingBytes += bytes.length;
    }
    if (_writing == null) _timer ??= Timer(flushInterval, flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    if (_writing != null) return _writing!;
    if (_pending.isEmpty && _dropped == 0) return Future<void>.value();
    final completion = Completer<void>();
    _writing = completion.future;
    unawaited(
      _drain().whenComplete(() {
        _writing = null;
        completion.complete();
      }),
    );
    return completion.future;
  }

  Future<void> _drain() async {
    while (_pending.isNotEmpty || _dropped > 0) {
      final records = <List<int>>[];
      if (_dropped > 0) {
        records.add(
          utf8.encode(
            'Miru WARNING: $_dropped log records omitted '
            'because the pending log buffer was full.\n',
          ),
        );
        _dropped = 0;
      }
      var batchBytes = 0;
      while (_pending.isNotEmpty && batchBytes < 64 * 1024) {
        final record = _pending.removeFirst();
        _pendingBytes -= record.length;
        batchBytes += record.length;
        records.add(record);
      }
      try {
        await _write(records);
      } catch (error, stack) {
        _fileBytes = null;
        // Reporting must not recursively enqueue another failed file write.
        try {
          onError?.call(error, stack);
        } catch (_) {}
      }
    }
  }

  Future<void> _write(List<List<int>> records) async {
    var size = _fileBytes ?? (await file.exists() ? await file.length() : 0);
    var replace = false;
    final bytes = BytesBuilder(copy: false);
    for (final record in records) {
      size += record.length;
      if (size > maxFileBytes) {
        // Preserve the previous rotation rule: the record crossing the limit
        // belongs to the discarded file; subsequent records start a new one.
        replace = true;
        bytes.clear();
        size = 0;
      } else {
        bytes.add(record);
      }
    }
    if (replace && bytes.isEmpty) {
      if (await file.exists()) await file.delete();
    } else if (bytes.isNotEmpty) {
      await file.writeAsBytes(
        bytes.takeBytes(),
        mode: replace ? FileMode.write : FileMode.append,
        flush: true,
      );
    }
    _fileBytes = size;
  }

  Future<void> close() async {
    _closed = true;
    await flush();
  }
}
