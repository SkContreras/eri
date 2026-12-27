import 'dart:io';

/// One byte per installation, outside the synced preferences. A clean shutdown
/// clears it only after playback owners and native disposals have settled.
class PreviewRecovery {
  static final shared = PreviewRecovery();

  RandomAccessFile? _marker;
  bool _safe = false;
  bool get safeMode => _safe;

  Future<void> begin(File file, {bool force = false}) async {
    if (_marker != null) throw StateError('Recovery marker already opened');
    RandomAccessFile? handle;
    try {
      handle = await file.open(mode: FileMode.append);
      // Never clear another process's marker. Use a fixed lock length even
      // on Windows, where unlocking must use the exact original range.
      await handle.lock(FileLock.exclusive, 0, 1);
      final dirty = await handle.length() != 0;
      _safe = force || dirty;
      if (!dirty) {
        await handle.writeByte(1);
        await handle.flush();
      }
      _marker = handle;
    } on FileSystemException {
      _safe = true;
      try { await handle?.close(); } on FileSystemException { /* best effort */ }
    }
  }

  Future<void> cleanExit() async {
    final handle = _marker;
    if (handle == null) return;
    _marker = null;
    try {
      await handle.truncate(0);
      await handle.flush();
    } finally {
      await handle.close(); // also releases the file lock
    }
  }
}
