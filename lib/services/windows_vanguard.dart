import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:win32/win32.dart' as win;

enum VanguardState { inactive, active, unknown }

/// Read only the public service status. Never open a game process, change a
/// service, or require elevation. The driver can outlive the user service.
VanguardState windowsVanguardState() {
  if (!Platform.isWindows) return VanguardState.inactive;
  final manager = win.OpenSCManager(nullptr, nullptr, win.SC_MANAGER_CONNECT);
  if (manager == 0) return VanguardState.unknown;
  try {
    return using((arena) {
      final status = arena<win.SERVICE_STATUS>();
      var result = VanguardState.inactive;
      for (final name in const ['vgc', 'vgk']) {
        final service = win.OpenService(
          manager,
          name.toNativeUtf16(allocator: arena),
          win.SERVICE_QUERY_STATUS,
        );
        if (service == 0) {
          if (win.GetLastError() != win.ERROR_SERVICE_DOES_NOT_EXIST) {
            result = VanguardState.unknown;
          }
          continue;
        }
        try {
          if (win.QueryServiceStatus(service, status) == 0) {
            result = VanguardState.unknown;
          } else if (status.ref.dwCurrentState != win.SERVICE_STOPPED) {
            // This includes pending transitions. Wait for a confirmed stop.
            return VanguardState.active;
          }
        } finally {
          win.CloseServiceHandle(service);
        }
      }
      return result;
    });
  } finally {
    win.CloseServiceHandle(manager);
  }
}

/// Temporary Windows policy. No profile, cloud or registry settings are edited.
class VanguardGuard extends ChangeNotifier {
  VanguardGuard(this._probe);

  static final shared = VanguardGuard(windowsVanguardState);
  final VanguardState Function() _probe;
  Timer? _timer;
  VanguardState _state = VanguardState.inactive;
  VanguardState get state => _state;
  bool get protected => _state != VanguardState.inactive;

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => refresh());
    refresh();
  }

  VanguardState _read() {
    try {
      return _probe();
    } catch (_) {
      return VanguardState.unknown;
    }
  }

  void refresh() {
    if (_timer == null) return;
    final next = _read();
    if (_state == next) return;
    _state = next;
    notifyListeners();
  }

  /// Recheck at admission, including after downloads and other awaits.
  /// Defer notification so a widget construction never invalidates its parent.
  bool get blockNow {
    if (protected) return true;
    if (_timer == null || _read() == VanguardState.inactive) return false;
    scheduleMicrotask(refresh);
    return true;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
