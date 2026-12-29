import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;

/// Only disposable caches and idle workers respond to this signal.
/// ullAvailPageFile is remaining commit capacity for this process.
bool? lowWindowsMemory(bool restricted) {
  if (!Platform.isWindows) return null;
  final memory = calloc<win.MEMORYSTATUSEX>();
  try {
    memory.ref.dwLength = sizeOf<win.MEMORYSTATUSEX>();
    if (win.GlobalMemoryStatusEx(memory) == 0) return null;
    return lowMemorySample(
      total: memory.ref.ullTotalPhys,
      available: memory.ref.ullAvailPhys,
      remainingCommit: memory.ref.ullAvailPageFile,
      restricted: restricted,
    );
  } finally {
    calloc.free(memory);
  }
}

bool? lowMemorySample({
  required int total,
  required int available,
  required int remainingCommit,
  required bool restricted,
}) {
  if (total <= 0 || available < 0 || remainingCommit < 0) return null;
  // Enter at 5% free RAM (capped at 1 GiB) or 512 MiB remaining commit.
  // Require twice the headroom before rebuilding caches.
  final factor = restricted ? 2 : 1;
  return available < math.min(total ~/ 20, 1024 << 20) * factor ||
      remainingCommit < (512 << 20) * factor;
}
